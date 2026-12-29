use base64::{engine::general_purpose::STANDARD, Engine as _};
use rusqlite::{params, Connection, OptionalExtension};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use tauri::{AppHandle, Manager, State};

const DATA_STORES: [&str; 7] = [
    "logs",
    "notes",
    "noteIndex",
    "noteImages",
    "todos",
    "deferred",
    "settings",
];

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
struct DbPrepareResult {
    legacy_migration_done: bool,
    has_records: bool,
}

#[derive(Debug, Deserialize)]
struct DbEntry {
    store: String,
    value: Value,
}

#[derive(Debug, Deserialize)]
struct DbDeleteEntry {
    store: String,
    key: String,
}

struct DbState(Mutex<Connection>);

fn database_path(app: &AppHandle) -> Result<PathBuf, String> {
    let directory = app
        .path()
        .app_data_dir()
        .map_err(|error| format!("无法获取应用数据目录：{error}"))?;
    fs::create_dir_all(&directory).map_err(|error| format!("创建应用数据目录失败：{error}"))?;
    Ok(directory.join("hello.sqlite3"))
}

fn open_database(app: &AppHandle) -> Result<Connection, String> {
    let path = database_path(app)?;
    let connection =
        Connection::open(path).map_err(|error| format!("打开 SQLite 数据库失败：{error}"))?;
    connection
        .execute_batch(
            "PRAGMA journal_mode = WAL;
             -- 笔记数据优先保证落盘可靠性，牺牲极少量写入性能换取更强的断电保护。
             PRAGMA synchronous = FULL;
             PRAGMA foreign_keys = ON;
             CREATE TABLE IF NOT EXISTS hello_records (
               store TEXT NOT NULL,
               record_key TEXT NOT NULL,
               value_json TEXT NOT NULL,
               PRIMARY KEY (store, record_key)
             );
             CREATE TABLE IF NOT EXISTS hello_note_images (
               id TEXT PRIMARY KEY,
               note_id TEXT NOT NULL,
               name TEXT NOT NULL DEFAULT '',
               mime TEXT NOT NULL DEFAULT 'application/octet-stream',
               size INTEGER NOT NULL DEFAULT 0,
               created_at TEXT NOT NULL DEFAULT '',
               blob BLOB NOT NULL
             );
             CREATE INDEX IF NOT EXISTS idx_hello_note_images_note_id
               ON hello_note_images(note_id);
             CREATE TABLE IF NOT EXISTS hello_meta (
               key TEXT PRIMARY KEY,
               value TEXT NOT NULL
             );",
        )
        .map_err(|error| format!("初始化 SQLite 数据库失败：{error}"))?;
    Ok(connection)
}

fn validate_store(store: &str) -> Result<(), String> {
    if DATA_STORES.contains(&store) {
        Ok(())
    } else {
        Err(format!("不支持的数据仓库：{store}"))
    }
}

fn record_key(store: &str, value: &Value) -> Result<String, String> {
    let field = if store == "logs" {
        "date"
    } else if store == "settings" {
        "key"
    } else {
        "id"
    };
    value
        .get(field)
        .and_then(Value::as_str)
        .map(ToOwned::to_owned)
        .ok_or_else(|| format!("{store} 记录缺少字符串主键：{field}"))
}

fn json_from_text(text: String) -> Result<Value, String> {
    serde_json::from_str(&text).map_err(|error| format!("读取 SQLite JSON 失败：{error}"))
}

fn put_note_image(connection: &Connection, value: &Value) -> Result<(), String> {
    let id = record_key("noteImages", value)?;
    let note_id = value
        .get("noteId")
        .and_then(Value::as_str)
        .unwrap_or_default();
    let name = value
        .get("name")
        .and_then(Value::as_str)
        .unwrap_or_default();
    let mime = value
        .get("mime")
        .and_then(Value::as_str)
        .unwrap_or("application/octet-stream");
    let created_at = value
        .get("createdAt")
        .and_then(Value::as_str)
        .unwrap_or_default();
    let blob_base64 = value
        .get("blobBase64")
        .and_then(Value::as_str)
        .ok_or_else(|| format!("图片 {id} 缺少 blobBase64"))?;
    let blob = STANDARD
        .decode(blob_base64)
        .map_err(|error| format!("图片 {id} 解码失败：{error}"))?;
    let size = value
        .get("size")
        .and_then(Value::as_i64)
        .unwrap_or(blob.len() as i64);

    connection
        .execute(
            "INSERT INTO hello_note_images (id, note_id, name, mime, size, created_at, blob)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)
             ON CONFLICT(id) DO UPDATE SET
               note_id = excluded.note_id,
               name = excluded.name,
               mime = excluded.mime,
               size = excluded.size,
               created_at = excluded.created_at,
               blob = excluded.blob",
            params![id, note_id, name, mime, size, created_at, blob],
        )
        .map_err(|error| format!("写入图片失败：{error}"))?;
    Ok(())
}

fn put_value(connection: &Connection, store: &str, value: &Value) -> Result<(), String> {
    validate_store(store)?;
    if store == "noteImages" {
        return put_note_image(connection, value);
    }

    let key = record_key(store, value)?;
    let value_json =
        serde_json::to_string(value).map_err(|error| format!("序列化 {store} 失败：{error}"))?;
    connection
        .execute(
            "INSERT INTO hello_records (store, record_key, value_json)
             VALUES (?1, ?2, ?3)
             ON CONFLICT(store, record_key) DO UPDATE SET value_json = excluded.value_json",
            params![store, key, value_json],
        )
        .map_err(|error| format!("写入 {store} 失败：{error}"))?;
    Ok(())
}

fn note_image_from_row(
    id: String,
    note_id: String,
    name: String,
    mime: String,
    size: i64,
    created_at: String,
    blob: Vec<u8>,
) -> Value {
    json!({
        "id": id,
        "noteId": note_id,
        "name": name,
        "mime": mime,
        "size": size,
        "createdAt": created_at,
        "blobBase64": STANDARD.encode(blob),
    })
}

fn get_note_image(connection: &Connection, key: &str) -> Result<Option<Value>, String> {
    connection
        .query_row(
            "SELECT id, note_id, name, mime, size, created_at, blob
             FROM hello_note_images WHERE id = ?1",
            params![key],
            |row| {
                Ok(note_image_from_row(
                    row.get(0)?,
                    row.get(1)?,
                    row.get(2)?,
                    row.get(3)?,
                    row.get(4)?,
                    row.get(5)?,
                    row.get(6)?,
                ))
            },
        )
        .optional()
        .map_err(|error| format!("读取图片失败：{error}"))
}

fn get_all_note_images(
    connection: &Connection,
    note_id: Option<&str>,
) -> Result<Vec<Value>, String> {
    let mut result = Vec::new();
    if let Some(note_id) = note_id {
        let mut statement = connection
            .prepare(
                "SELECT id, note_id, name, mime, size, created_at, blob
                 FROM hello_note_images WHERE note_id = ?1 ORDER BY created_at ASC",
            )
            .map_err(|error| format!("查询图片失败：{error}"))?;
        let rows = statement
            .query_map(params![note_id], |row| {
                Ok(note_image_from_row(
                    row.get(0)?,
                    row.get(1)?,
                    row.get(2)?,
                    row.get(3)?,
                    row.get(4)?,
                    row.get(5)?,
                    row.get(6)?,
                ))
            })
            .map_err(|error| format!("查询图片失败：{error}"))?;
        for row in rows {
            result.push(row.map_err(|error| format!("读取图片失败：{error}"))?);
        }
    } else {
        let mut statement = connection
            .prepare(
                "SELECT id, note_id, name, mime, size, created_at, blob
                 FROM hello_note_images ORDER BY created_at ASC",
            )
            .map_err(|error| format!("查询图片失败：{error}"))?;
        let rows = statement
            .query_map([], |row| {
                Ok(note_image_from_row(
                    row.get(0)?,
                    row.get(1)?,
                    row.get(2)?,
                    row.get(3)?,
                    row.get(4)?,
                    row.get(5)?,
                    row.get(6)?,
                ))
            })
            .map_err(|error| format!("查询图片失败：{error}"))?;
        for row in rows {
            result.push(row.map_err(|error| format!("读取图片失败：{error}"))?);
        }
    }
    Ok(result)
}

#[tauri::command]
fn db_prepare(state: State<'_, DbState>) -> Result<DbPrepareResult, String> {
    let connection = state
        .0
        .lock()
        .map_err(|_| "SQLite 连接已损坏".to_string())?;
    let legacy_migration_done = connection
        .query_row(
            "SELECT value FROM hello_meta WHERE key = 'legacy-idb-migrated'",
            [],
            |row| row.get::<_, String>(0),
        )
        .optional()
        .map_err(|error| format!("读取数据库元信息失败：{error}"))?
        .is_some();
    let has_records = connection
        .query_row(
            "SELECT (SELECT COUNT(*) FROM hello_records) + (SELECT COUNT(*) FROM hello_note_images)",
            [],
            |row| row.get::<_, i64>(0),
        )
        .map_err(|error| format!("统计 SQLite 数据失败：{error}"))?
        > 0;
    Ok(DbPrepareResult {
        legacy_migration_done,
        has_records,
    })
}

#[tauri::command]
fn db_set_meta(state: State<'_, DbState>, key: String, value: String) -> Result<(), String> {
    let connection = state
        .0
        .lock()
        .map_err(|_| "SQLite 连接已损坏".to_string())?;
    connection
        .execute(
            "INSERT INTO hello_meta (key, value) VALUES (?1, ?2)
             ON CONFLICT(key) DO UPDATE SET value = excluded.value",
            params![key, value],
        )
        .map_err(|error| format!("写入数据库元信息失败：{error}"))?;
    Ok(())
}

#[tauri::command]
fn db_get(state: State<'_, DbState>, store: String, key: String) -> Result<Option<Value>, String> {
    validate_store(&store)?;
    let connection = state
        .0
        .lock()
        .map_err(|_| "SQLite 连接已损坏".to_string())?;
    if store == "noteImages" {
        return get_note_image(&connection, &key);
    }
    connection
        .query_row(
            "SELECT value_json FROM hello_records WHERE store = ?1 AND record_key = ?2",
            params![store, key],
            |row| row.get::<_, String>(0),
        )
        .optional()
        .map_err(|error| format!("读取 {store} 失败：{error}"))?
        .map(json_from_text)
        .transpose()
}

#[tauri::command]
fn db_get_all(state: State<'_, DbState>, store: String) -> Result<Vec<Value>, String> {
    validate_store(&store)?;
    let connection = state
        .0
        .lock()
        .map_err(|_| "SQLite 连接已损坏".to_string())?;
    if store == "noteImages" {
        return get_all_note_images(&connection, None);
    }
    let mut statement = connection
        .prepare("SELECT value_json FROM hello_records WHERE store = ?1")
        .map_err(|error| format!("查询 {store} 失败：{error}"))?;
    let rows = statement
        .query_map(params![store], |row| row.get::<_, String>(0))
        .map_err(|error| format!("查询 {store} 失败：{error}"))?;
    rows.map(|row| {
        row.map_err(|error| format!("读取 {store} 失败：{error}"))
            .and_then(json_from_text)
    })
    .collect()
}

#[tauri::command]
fn db_get_all_by_index(
    state: State<'_, DbState>,
    store: String,
    index_name: String,
    key: String,
) -> Result<Vec<Value>, String> {
    validate_store(&store)?;
    if store != "noteImages" || index_name != "noteId" {
        return Err(format!("不支持的索引：{store}.{index_name}"));
    }
    let connection = state
        .0
        .lock()
        .map_err(|_| "SQLite 连接已损坏".to_string())?;
    get_all_note_images(&connection, Some(&key))
}

#[tauri::command]
fn db_put(state: State<'_, DbState>, store: String, value: Value) -> Result<(), String> {
    let connection = state
        .0
        .lock()
        .map_err(|_| "SQLite 连接已损坏".to_string())?;
    put_value(&connection, &store, &value)
}

#[tauri::command]
fn db_put_many(state: State<'_, DbState>, store: String, values: Vec<Value>) -> Result<(), String> {
    validate_store(&store)?;
    let mut connection = state
        .0
        .lock()
        .map_err(|_| "SQLite 连接已损坏".to_string())?;
    let transaction = connection
        .transaction()
        .map_err(|error| format!("开启写入事务失败：{error}"))?;
    for value in values {
        put_value(&transaction, &store, &value)?;
    }
    transaction
        .commit()
        .map_err(|error| format!("提交写入事务失败：{error}"))?;
    Ok(())
}

#[tauri::command]
fn db_put_entries(state: State<'_, DbState>, entries: Vec<DbEntry>) -> Result<(), String> {
    let mut connection = state
        .0
        .lock()
        .map_err(|_| "SQLite 连接已损坏".to_string())?;
    let transaction = connection
        .transaction()
        .map_err(|error| format!("开启写入事务失败：{error}"))?;
    for entry in entries {
        put_value(&transaction, &entry.store, &entry.value)?;
    }
    transaction
        .commit()
        .map_err(|error| format!("提交写入事务失败：{error}"))?;
    Ok(())
}

#[tauri::command]
fn db_delete(state: State<'_, DbState>, store: String, key: String) -> Result<(), String> {
    validate_store(&store)?;
    let connection = state
        .0
        .lock()
        .map_err(|_| "SQLite 连接已损坏".to_string())?;
    if store == "noteImages" {
        connection
            .execute("DELETE FROM hello_note_images WHERE id = ?1", params![key])
            .map_err(|error| format!("删除图片失败：{error}"))?;
    } else {
        connection
            .execute(
                "DELETE FROM hello_records WHERE store = ?1 AND record_key = ?2",
                params![store, key],
            )
            .map_err(|error| format!("删除 {store} 失败：{error}"))?;
    }
    Ok(())
}

#[tauri::command]
fn db_delete_entries(state: State<'_, DbState>, entries: Vec<DbDeleteEntry>) -> Result<(), String> {
    let mut connection = state
        .0
        .lock()
        .map_err(|_| "SQLite 连接已损坏".to_string())?;
    let transaction = connection
        .transaction()
        .map_err(|error| format!("开启删除事务失败：{error}"))?;
    for entry in entries {
        validate_store(&entry.store)?;
        if entry.store == "noteImages" {
            transaction
                .execute(
                    "DELETE FROM hello_note_images WHERE id = ?1",
                    params![entry.key],
                )
                .map_err(|error| format!("删除图片失败：{error}"))?;
        } else {
            transaction
                .execute(
                    "DELETE FROM hello_records WHERE store = ?1 AND record_key = ?2",
                    params![entry.store, entry.key],
                )
                .map_err(|error| format!("删除 {} 失败：{error}", entry.store))?;
        }
    }
    transaction
        .commit()
        .map_err(|error| format!("提交删除事务失败：{error}"))?;
    Ok(())
}

#[tauri::command]
fn db_replace_stores(
    state: State<'_, DbState>,
    stores: HashMap<String, Vec<Value>>,
) -> Result<(), String> {
    let mut connection = state
        .0
        .lock()
        .map_err(|_| "SQLite 连接已损坏".to_string())?;
    let transaction = connection
        .transaction()
        .map_err(|error| format!("开启恢复事务失败：{error}"))?;

    for store in DATA_STORES {
        if stores.contains_key(store) {
            if store == "noteImages" {
                transaction
                    .execute("DELETE FROM hello_note_images", [])
                    .map_err(|error| format!("清空图片失败：{error}"))?;
            } else {
                transaction
                    .execute("DELETE FROM hello_records WHERE store = ?1", params![store])
                    .map_err(|error| format!("清空 {store} 失败：{error}"))?;
            }
        }
    }

    for (store, values) in stores {
        for value in values {
            put_value(&transaction, &store, &value)?;
        }
    }
    transaction
        .commit()
        .map_err(|error| format!("提交恢复事务失败：{error}"))?;
    Ok(())
}

#[tauri::command]
fn db_clear_stores(state: State<'_, DbState>, stores: Vec<String>) -> Result<(), String> {
    let mut connection = state
        .0
        .lock()
        .map_err(|_| "SQLite 连接已损坏".to_string())?;
    let transaction = connection
        .transaction()
        .map_err(|error| format!("开启清空事务失败：{error}"))?;
    for store in stores {
        validate_store(&store)?;
        if store == "noteImages" {
            transaction
                .execute("DELETE FROM hello_note_images", [])
                .map_err(|error| format!("清空图片失败：{error}"))?;
        } else {
            transaction
                .execute("DELETE FROM hello_records WHERE store = ?1", params![store])
                .map_err(|error| format!("清空 {store} 失败：{error}"))?;
        }
    }
    transaction
        .commit()
        .map_err(|error| format!("提交清空事务失败：{error}"))?;
    Ok(())
}

#[tauri::command]
fn ensure_directory(path: String) -> Result<(), String> {
    fs::create_dir_all(Path::new(&path)).map_err(|error| format!("创建目录失败：{error}"))
}

#[tauri::command]
fn write_file(path: String, data_base64: String) -> Result<(), String> {
    let target = Path::new(&path);
    if let Some(parent) = target.parent() {
        fs::create_dir_all(parent).map_err(|error| format!("创建父目录失败：{error}"))?;
    }
    let bytes = STANDARD
        .decode(data_base64)
        .map_err(|error| format!("文件数据解码失败：{error}"))?;
    fs::write(target, bytes).map_err(|error| format!("写入文件失败：{error}"))
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .plugin(tauri_plugin_dialog::init())
        .setup(|app| {
            let connection = open_database(app.handle()).map_err(std::io::Error::other)?;
            app.manage(DbState(Mutex::new(connection)));
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            db_prepare,
            db_set_meta,
            db_get,
            db_get_all,
            db_get_all_by_index,
            db_put,
            db_put_many,
            db_put_entries,
            db_delete,
            db_delete_entries,
            db_replace_stores,
            db_clear_stores,
            ensure_directory,
            write_file
        ])
        .run(tauri::generate_context!())
        .expect("error while running Hello macOS application");
}

#[cfg(test)]
mod tests {
    use super::*;

    fn test_connection() -> Connection {
        let connection = Connection::open_in_memory().expect("open in-memory sqlite");
        connection
            .execute_batch(
                "CREATE TABLE hello_records (
                   store TEXT NOT NULL,
                   record_key TEXT NOT NULL,
                   value_json TEXT NOT NULL,
                   PRIMARY KEY (store, record_key)
                 );
                 CREATE TABLE hello_note_images (
                   id TEXT PRIMARY KEY,
                   note_id TEXT NOT NULL,
                   name TEXT NOT NULL,
                   mime TEXT NOT NULL,
                   size INTEGER NOT NULL,
                   created_at TEXT NOT NULL,
                   blob BLOB NOT NULL
                 );",
            )
            .expect("create test schema");
        connection
    }

    #[test]
    fn stores_json_records_by_store_and_key() {
        let connection = test_connection();
        put_value(
            &connection,
            "logs",
            &json!({ "date": "2026-12-29", "content": "SQLite" }),
        )
        .expect("put log");
        let value: String = connection
            .query_row(
                "SELECT value_json FROM hello_records WHERE store = 'logs' AND record_key = '2026-12-29'",
                [],
                |row| row.get(0),
            )
            .expect("read log");
        assert_eq!(json_from_text(value).unwrap()["content"], "SQLite");
    }

    #[test]
    fn stores_note_images_as_blob_and_returns_base64() {
        let connection = test_connection();
        let encoded = STANDARD.encode([0_u8, 1, 2, 255]);
        put_value(
            &connection,
            "noteImages",
            &json!({
                "id": "image-1",
                "noteId": "note-1",
                "mime": "image/png",
                "blobBase64": encoded,
            }),
        )
        .expect("put image");
        let image = get_note_image(&connection, "image-1")
            .expect("read image")
            .expect("image exists");
        assert_eq!(image["noteId"], "note-1");
        assert_eq!(image["mime"], "image/png");
        assert_eq!(image["blobBase64"], encoded);
    }

    #[test]
    fn rejects_unknown_store() {
        let connection = test_connection();
        let error = put_value(&connection, "unknown", &json!({ "id": "1" })).unwrap_err();
        assert!(error.contains("不支持的数据仓库"));
    }
}
