/**
 * Hello macOS SQLite 数据访问层。
 *
 * 页面仍使用原有 repository 接口，实际数据由 Tauri Rust 层写入
 * ~/Library/Application Support/com.rickywuwu.hello/hello.sqlite3。
 * 这样 UI 不关心数据库实现，备份/恢复和未来迁移仍集中在 repository 层。
 */

import { invoke } from '@tauri-apps/api/core';

const LEGACY_DB_NAME = 'hello-workbench';
const DATA_STORES = ['logs', 'notes', 'noteIndex', 'noteImages', 'todos', 'deferred', 'settings'];

let readyPromise = null;

export function isSqliteRuntime() {
  return typeof window !== 'undefined' && Boolean(window.__TAURI_INTERNALS__);
}

function assertSqliteRuntime() {
  if (!isSqliteRuntime()) {
    throw new Error('Hello macOS 必须通过 Tauri 应用运行，SQLite 数据库不可在普通网页中使用');
  }
}

async function call(command, args = {}) {
  assertSqliteRuntime();
  return invoke(command, args);
}

function requestToPromise(request) {
  return new Promise((resolve, reject) => {
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error || new Error('读取旧版 IndexedDB 失败'));
  });
}

async function blobToBase64(blob) {
  if (!(blob instanceof Blob)) return '';
  const bytes = new Uint8Array(await blob.arrayBuffer());
  let binary = '';
  const chunkSize = 0x8000;
  for (let index = 0; index < bytes.length; index += chunkSize) {
    binary += String.fromCharCode(...bytes.subarray(index, Math.min(index + chunkSize, bytes.length)));
  }
  return btoa(binary);
}

function base64ToBlob(value, mime = 'application/octet-stream') {
  const binary = atob(value || '');
  const bytes = new Uint8Array(binary.length);
  for (let index = 0; index < binary.length; index += 1) bytes[index] = binary.charCodeAt(index);
  return new Blob([bytes], { type: mime });
}

async function serializeRecord(store, value) {
  if (store !== 'noteImages') return value;
  const { blob, ...rest } = value || {};
  const blobBase64 = rest.blobBase64 || (blob instanceof Blob ? await blobToBase64(blob) : '');
  return { ...rest, blobBase64 };
}

function deserializeRecord(store, value) {
  if (store !== 'noteImages' || !value) return value;
  const { blobBase64, ...rest } = value;
  return { ...rest, blob: base64ToBlob(blobBase64, value.mime) };
}

async function serializeStoreMap(storeMap) {
  const result = {};
  for (const [store, values] of Object.entries(storeMap || {})) {
    result[store] = await Promise.all((values || []).map((value) => serializeRecord(store, value)));
  }
  return result;
}

async function readLegacyIndexedDb() {
  if (typeof indexedDB === 'undefined') return {};

  return new Promise((resolve) => {
    const request = indexedDB.open(LEGACY_DB_NAME);
    request.onerror = () => resolve({});
    request.onblocked = () => resolve({});
    request.onsuccess = async () => {
      const database = request.result;
      const stores = DATA_STORES.filter((store) => database.objectStoreNames.contains(store));
      try {
        const records = {};
        for (const store of stores) {
          const values = await requestToPromise(database.transaction(store, 'readonly').objectStore(store).getAll());
          records[store] = Array.isArray(values) ? values : [];
        }
        database.close();
        resolve(records);
      } catch {
        database.close();
        resolve({});
      }
    };
  });
}

function hasLegacyData(records) {
  return Object.values(records || {}).some((values) => Array.isArray(values) && values.length > 0);
}

async function ensureReady() {
  if (!readyPromise) {
    readyPromise = (async () => {
      const state = await call('db_prepare');
      if (state.legacyMigrationDone) return;

      const legacy = await readLegacyIndexedDb();
      if (!state.hasRecords && hasLegacyData(legacy)) {
        await call('db_replace_stores', { stores: await serializeStoreMap(legacy) });
      }
      await call('db_set_meta', { key: 'legacy-idb-migrated', value: 'true' });
    })().catch((error) => {
      readyPromise = null;
      throw error;
    });
  }
  return readyPromise;
}

/** 读取单条记录。 */
export async function getItem(store, key) {
  await ensureReady();
  const value = await call('db_get', { store, key });
  return deserializeRecord(store, value);
}

/** 读取整个数据仓库。 */
export async function getAll(store) {
  await ensureReady();
  const values = await call('db_get_all', { store });
  return Array.isArray(values) ? values.map((value) => deserializeRecord(store, value)) : [];
}

/** 写入单条记录。 */
export async function putItem(store, value) {
  await ensureReady();
  await call('db_put', { store, value: await serializeRecord(store, value) });
  return value;
}

/** 删除单条记录。 */
export async function deleteItem(store, key) {
  await ensureReady();
  await call('db_delete', { store, key });
}

/** 批量写入同一仓库。 */
export async function putMany(store, items) {
  if (!items || items.length === 0) return;
  await ensureReady();
  await call('db_put_many', {
    store,
    values: await Promise.all(items.map((item) => serializeRecord(store, item))),
  });
}

/** 读取索引匹配的记录；目前用于按 noteId 查询图片。 */
export async function getAllByIndex(store, indexName, key) {
  await ensureReady();
  const values = await call('db_get_all_by_index', { store, indexName, key });
  return Array.isArray(values) ? values.map((value) => deserializeRecord(store, value)) : [];
}

/** 在单事务中写入多个仓库的多条记录。 */
export async function putEntries(entries) {
  if (!entries || entries.length === 0) return;
  await ensureReady();
  await call('db_put_entries', {
    entries: await Promise.all(
      entries.map(async (entry) => ({
        ...entry,
        value: await serializeRecord(entry.store, entry.value),
      })),
    ),
  });
}

/** 在单事务中删除多个仓库的多条记录。 */
export async function deleteEntries(entries) {
  if (!entries || entries.length === 0) return;
  await ensureReady();
  await call('db_delete_entries', { entries });
}

/** 在单事务中清空并重写多个仓库，用于备份恢复和旧数据迁移。 */
export async function replaceStores(storeMap) {
  await ensureReady();
  await call('db_replace_stores', { stores: await serializeStoreMap(storeMap) });
}

/** 在单事务中清空多个仓库。 */
export async function clearStores(storeNames) {
  if (!storeNames || storeNames.length === 0) return;
  await ensureReady();
  await call('db_clear_stores', { stores: storeNames });
}
