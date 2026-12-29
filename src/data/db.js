/**
 * IndexedDB 底层驱动
 * 数据库：hello-workbench，version 2
 * 仅负责对象仓库的读写与事务，业务语义放在 repository.js
 */

const DB_NAME = 'hello-workbench';
const DB_VERSION = 2;

/** 所有对象仓库及其主键配置 */
export const STORE_SCHEMA = {
  logs: 'date',
  notes: 'id',
  noteIndex: 'id',
  noteImages: 'id',
  todos: 'id',
  deferred: 'id',
  settings: 'key',
};

export const STORE_NAMES = Object.keys(STORE_SCHEMA);

let connectionPromise = null;

/**
 * 打开数据库连接（单例）
 * @returns {Promise<IDBDatabase>}
 */
function openConnection() {
  if (connectionPromise) return connectionPromise;
  connectionPromise = new Promise((resolve, reject) => {
    const request = indexedDB.open(DB_NAME, DB_VERSION);

    request.onupgradeneeded = () => {
      const db = request.result;
      for (const [name, keyPath] of Object.entries(STORE_SCHEMA)) {
        if (!db.objectStoreNames.contains(name)) {
          const store = db.createObjectStore(name, { keyPath });
          // 按笔记 ID 查询/清理图片资源
          if (name === 'noteImages') {
            store.createIndex('noteId', 'noteId', { unique: false });
          }
        }
      }
    };

    request.onsuccess = () => {
      const db = request.result;
      db.onversionchange = () => {
        db.close();
        connectionPromise = null;
      };
      resolve(db);
    };

    request.onerror = () => {
      connectionPromise = null;
      reject(request.error || new Error('无法打开本地数据库'));
    };
  });
  return connectionPromise;
}

/**
 * 将 IDBRequest 包装为 Promise
 * @param {IDBRequest} request 请求对象
 * @returns {Promise<unknown>}
 */
function requestToPromise(request) {
  return new Promise((resolve, reject) => {
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error);
  });
}

/**
 * 读取单条记录
 * @param {string} store 仓库名称
 * @param {IDBValidKey} key 主键
 * @returns {Promise<unknown>}
 */
export async function getItem(store, key) {
  const db = await openConnection();
  const request = db.transaction(store, 'readonly').objectStore(store).get(key);
  return requestToPromise(request);
}

/**
 * 读取整个仓库
 * @param {string} store 仓库名称
 * @returns {Promise<Array<object>>}
 */
export async function getAll(store) {
  const db = await openConnection();
  const request = db.transaction(store, 'readonly').objectStore(store).getAll();
  const result = await requestToPromise(request);
  return Array.isArray(result) ? result : [];
}

/**
 * 写入单条记录
 * @param {string} store 仓库名称
 * @param {object} value 记录
 * @returns {Promise<object>}
 */
export async function putItem(store, value) {
  const db = await openConnection();
  const transaction = db.transaction(store, 'readwrite');
  transaction.objectStore(store).put(value);
  await transactionDone(transaction);
  return value;
}

/**
 * 删除单条记录
 * @param {string} store 仓库名称
 * @param {IDBValidKey} key 主键
 * @returns {Promise<void>}
 */
export async function deleteItem(store, key) {
  const db = await openConnection();
  const transaction = db.transaction(store, 'readwrite');
  transaction.objectStore(store).delete(key);
  await transactionDone(transaction);
}

/**
 * 清空单个仓库
 * @param {string} store 仓库名称
 * @returns {Promise<void>}
 */
export async function clearStore(store) {
  const db = await openConnection();
  const transaction = db.transaction(store, 'readwrite');
  transaction.objectStore(store).clear();
  await transactionDone(transaction);
}

/**
 * 批量写入同一仓库（单事务）
 * @param {string} store 仓库名称
 * @param {Array<object>} items 记录列表
 * @returns {Promise<void>}
 */
export async function putMany(store, items) {
  if (!items || items.length === 0) return;
  const db = await openConnection();
  const transaction = db.transaction(store, 'readwrite');
  const objectStore = transaction.objectStore(store);
  for (const item of items) objectStore.put(item);
  await transactionDone(transaction);
}

/**
 * 读取索引匹配的全部记录
 * @param {string} store 仓库名称
 * @param {string} indexName 索引名称
 * @param {IDBValidKey} key 索引键
 * @returns {Promise<Array<object>>}
 */
export async function getAllByIndex(store, indexName, key) {
  const db = await openConnection();
  const request = db.transaction(store, 'readonly').objectStore(store).index(indexName).getAll(key);
  const result = await requestToPromise(request);
  return Array.isArray(result) ? result : [];
}

/**
 * 在单个事务中写入多个仓库的多条记录（用于笔记与索引同步写入）
 * @param {Array<{ store: string, value: object }>} entries 写入条目
 * @returns {Promise<void>}
 */
export async function putEntries(entries) {
  if (!entries || entries.length === 0) return;
  const storeNames = [...new Set(entries.map((entry) => entry.store))];
  const db = await openConnection();
  const transaction = db.transaction(storeNames, 'readwrite');
  for (const entry of entries) transaction.objectStore(entry.store).put(entry.value);
  await transactionDone(transaction);
}

/**
 * 在单个事务中删除多个仓库的多条记录
 * @param {Array<{ store: string, key: IDBValidKey }>} entries 删除条目
 * @returns {Promise<void>}
 */
export async function deleteEntries(entries) {
  if (!entries || entries.length === 0) return;
  const storeNames = [...new Set(entries.map((entry) => entry.store))];
  const db = await openConnection();
  const transaction = db.transaction(storeNames, 'readwrite');
  for (const entry of entries) transaction.objectStore(entry.store).delete(entry.key);
  await transactionDone(transaction);
}

/**
 * 在单个事务中清空并重写多个仓库（用于备份恢复）
 * @param {Record<string, Array<object>>} storeMap 仓库名称到记录列表的映射
 * @returns {Promise<void>}
 */
export async function replaceStores(storeMap) {
  const names = Object.keys(storeMap);
  const db = await openConnection();
  const transaction = db.transaction(names, 'readwrite');
  for (const name of names) {
    const objectStore = transaction.objectStore(name);
    objectStore.clear();
    for (const item of storeMap[name] || []) objectStore.put(item);
  }
  await transactionDone(transaction);
}

/**
 * 在单个事务中清空多个仓库
 * @param {string[]} storeNames 仓库名称列表
 * @returns {Promise<void>}
 */
export async function clearStores(storeNames) {
  if (!storeNames || storeNames.length === 0) return;
  const db = await openConnection();
  const transaction = db.transaction(storeNames, 'readwrite');
  for (const name of storeNames) transaction.objectStore(name).clear();
  await transactionDone(transaction);
}

/**
 * 等待事务完成
 * @param {IDBTransaction} transaction 事务
 * @returns {Promise<void>}
 */
function transactionDone(transaction) {
  return new Promise((resolve, reject) => {
    transaction.oncomplete = () => resolve();
    transaction.onerror = () => reject(transaction.error || new Error('数据库事务失败'));
    transaction.onabort = () => reject(transaction.error || new Error('数据库事务已中止'));
  });
}
