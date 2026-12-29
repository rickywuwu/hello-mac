use base64::{engine::general_purpose::STANDARD, Engine as _};
use std::fs;
use std::path::Path;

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
        .invoke_handler(tauri::generate_handler![ensure_directory, write_file])
        .run(tauri::generate_context!())
        .expect("error while running Hello macOS application");
}
