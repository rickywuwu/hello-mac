/**
 * 数据访问层（Repository）
 * 页面只通过这里读写数据，SQLite 细节由 src/data/db.js 隔离。
 */

import {
  getItem,
  getAll,
  getAllByIndex,
  putItem,
  deleteItem,
  putMany,
  putEntries,
  deleteEntries,
  replaceStores,
  clearStores,
} from './db.js';
import { validateBackup, BACKUP_APP } from '../core/backup.js';
import { uid } from '../core/utils.js';
import { readLegacyDeferred, clearLegacyDeferred } from '../core/chrome.js';
import {
  buildNoteIndex,
  dataUrlToBlob,
  blobToDataUrl,
  extractEmbeddedImageDataUrls,
  NOTE_ASSET_PREFIX,
} from '../core/note-content.js';

export const APP_VERSION = '0.1.0';

const BACKUP_DATA_STORES = ['logs', 'notes', 'todos', 'deferred', 'settings'];

export const DEFAULT_SETTINGS = {
  theme: 'system',
  darkPalette: 'dark-plus',
  displayName: '',
  soundEnabled: true,
  confettiEnabled: true,
};

const LOCAL_ONLY_SETTING_KEYS = new Set(['markdownDirectoryHandle', 'markdownDirectoryName', 'markdownDirectoryPath', 'markdownExportedAt']);

/* ------------------------------- 工作日志 ------------------------------- */

/**
 * 获取全部日志（按日期倒序）
 * @returns {Promise<Array<{date: string, content: string, updatedAt: string}>>}
 */
export async function listLogs() {
  const logs = await getAll('logs');
  return logs.sort((a, b) => b.date.localeCompare(a.date));
}

/**
 * 获取某天日志
 * @param {string} date 日期键 YYYY-MM-DD
 */
export async function getLog(date) {
  return getItem('logs', date);
}

/**
 * 保存某天日志；内容为空时删除记录
 * @param {string} date 日期键
 * @param {string} content 日志正文
 * @returns {Promise<object|null>}
 */
export async function saveLog(date, content, expectedUpdatedAt) {
  const text = typeof content === 'string' ? content : '';
  if (expectedUpdatedAt !== undefined) {
    const current = await getItem('logs', date);
    const currentUpdatedAt = current?.updatedAt || null;
    if (currentUpdatedAt !== expectedUpdatedAt) {
      throw new Error('LOG_CONFLICT');
    }
  }
  if (!text.trim()) {
    await deleteItem('logs', date);
    return null;
  }
  const record = { date, content: text, updatedAt: new Date().toISOString() };
  await putItem('logs', record);
  return record;
}

/** 删除某天日志 */
export async function deleteLog(date) {
  await deleteItem('logs', date);
}

/* ------------------------------- 工作笔记 ------------------------------- */

/** 列表摘要字段（不包含正文 content） */
function toNoteSummary(record) {
  return {
    id: record.id,
    title: String(record.title || ''),
    category: String(record.category || ''),
    tags: Array.isArray(record.tags) ? record.tags : [],
    createdAt: record.createdAt || '',
    updatedAt: record.updatedAt || '',
    summary: String(record.summary || ''),
  };
}

/** 按更新时间倒序排序摘要 */
function sortNoteSummaries(list) {
  return [...list].sort((a, b) => {
    const diff = String(b.updatedAt || '').localeCompare(String(a.updatedAt || ''));
    return diff !== 0 ? diff : String(b.createdAt || '').localeCompare(String(a.createdAt || ''));
  });
}

/** 生成写入 noteIndex 的索引记录 */
function buildNoteIndexRecord(note) {
  const tags = Array.isArray(note.tags) ? note.tags : [];
  const { summary, searchText } = buildNoteIndex({
    title: note.title || '',
    category: note.category || '',
    tags,
    content: note.content || '',
  });
  return {
    id: note.id,
    title: String(note.title || ''),
    category: String(note.category || ''),
    tags,
    createdAt: note.createdAt || '',
    updatedAt: note.updatedAt || '',
    summary,
    searchText,
  };
}

let noteMigrationPromise = null;

/** 执行笔记存储迁移：补齐摘要/纯文本索引，并将历史内联 Base64 图片转换为 BLOB */
async function migrateNoteStorageInternal() {
  const noteRecords = await getAll('notes');
  const indexRecords = await getAll('noteIndex');
  const indexMap = new Map(indexRecords.map((record) => [record.id, record]));
  const notesToUpdate = [];
  const indexesToPut = [];

  for (const source of noteRecords) {
    const note = { ...source };
    let content = String(note.content || '');
    let contentChanged = false;

    for (const dataUrl of extractEmbeddedImageDataUrls(content)) {
      const blob = dataUrlToBlob(dataUrl);
      if (!blob) continue;
      try {
        const image = await saveNoteImage(note.id, blob, { name: 'image' });
        content = content.split(dataUrl).join(`${NOTE_ASSET_PREFIX}${image.id}`);
        contentChanged = true;
      } catch (error) {
        console.warn('[hello] 迁移内联图片失败:', error);
      }
    }
    if (contentChanged) {
      note.content = content;
      notesToUpdate.push(note);
    }

    const index = buildNoteIndexRecord(note);
    const previous = indexMap.get(note.id);
    const changed =
      !previous ||
      previous.summary !== index.summary ||
      previous.searchText !== index.searchText ||
      previous.title !== index.title ||
      previous.category !== index.category ||
      previous.updatedAt !== index.updatedAt ||
      previous.createdAt !== index.createdAt ||
      JSON.stringify(previous.tags || []) !== JSON.stringify(index.tags);
    if (changed) indexesToPut.push(index);
  }

  if (notesToUpdate.length) await putMany('notes', notesToUpdate);
  if (indexesToPut.length) await putMany('noteIndex', indexesToPut);

  const noteIds = new Set(noteRecords.map((note) => note.id));
  const staleIndexKeys = indexRecords
    .filter((record) => !noteIds.has(record.id))
    .map((record) => ({ store: 'noteIndex', key: record.id }));
  if (staleIndexKeys.length) await deleteEntries(staleIndexKeys);
}

/**
 * 确保笔记存储升级到 v2（应用启动与恢复备份后调用）
 * @returns {Promise<boolean>} 是否执行了迁移
 */
export async function migrateNoteStorage() {
  if (noteMigrationPromise) return noteMigrationPromise;
  noteMigrationPromise = (async () => {
    const version = Number(await getSetting('noteStorageVersion', 0));
    if (version >= 2) return false;
    await migrateNoteStorageInternal();
    await setSetting('noteStorageVersion', 2);
    return true;
  })().catch((error) => {
    noteMigrationPromise = null;
    throw error;
  });
  return noteMigrationPromise;
}

/**
 * 获取全部笔记摘要（按更新时间倒序；只读 noteIndex，不加载正文）
 * @returns {Promise<Array<object>>}
 */
export async function listNoteSummaries() {
  await migrateNoteStorage();
  const records = await getAll('noteIndex');
  return sortNoteSummaries(records.map(toNoteSummary));
}

/**
 * 使用纯文本索引搜索笔记摘要
 * @param {{ query?: string, category?: string }} options 搜索条件
 * @returns {Promise<Array<object>>}
 */
export async function searchNoteSummaries({ query = '', category = 'all' } = {}) {
  await migrateNoteStorage();
  const keyword = String(query || '').trim().toLowerCase();
  const records = await getAll('noteIndex');
  const matched = records.filter((record) => {
    if (category !== 'all' && String(record.category || '') !== category) return false;
    if (!keyword) return true;
    return String(record.searchText || '').includes(keyword);
  });
  return sortNoteSummaries(matched.map(toNoteSummary));
}

/**
 * 获取单条笔记（完整正文，按需读取）
 * @param {string} id 笔记 ID
 */
export async function getNote(id) {
  return getItem('notes', id);
}

/**
 * 新建笔记
 * @param {{ title?: string, content?: string, category?: string, tags?: string[] }} input 笔记字段
 * @returns {Promise<object>}
 */
export async function createNote(input = {}) {
  const now = new Date().toISOString();
  const note = {
    id: uid(),
    title: String(input.title || ''),
    content: String(input.content || ''),
    category: String(input.category || ''),
    tags: Array.isArray(input.tags) ? input.tags : [],
    createdAt: now,
    updatedAt: now,
  };
  const index = buildNoteIndexRecord(note);
  await putEntries([
    { store: 'notes', value: note },
    { store: 'noteIndex', value: index },
  ]);
  return { ...note, summary: index.summary };
}

/**
 * 保存笔记（同时更新列表摘要与纯文本索引）
 * @param {object} note 完整笔记对象
 * @param {string} [expectedUpdatedAt] 乐观锁基准时间
 * @returns {Promise<object>}
 */
export async function saveNote(note, expectedUpdatedAt) {
  if (!note || !note.id) throw new Error('笔记缺少 id');
  let existing = null;
  if (expectedUpdatedAt !== undefined) {
    existing = await getItem('notes', note.id);
    if (!existing || existing.updatedAt !== expectedUpdatedAt) {
      throw new Error('NOTE_CONFLICT');
    }
  }
  if (!note.createdAt && !existing) existing = await getItem('notes', note.id);
  const now = new Date().toISOString();
  const next = {
    id: note.id,
    title: String(note.title || ''),
    content: String(note.content || ''),
    category: String(note.category || ''),
    tags: Array.isArray(note.tags) ? note.tags : [],
    createdAt: note.createdAt || existing?.createdAt || now,
    updatedAt: now,
  };
  const index = buildNoteIndexRecord(next);
  await putEntries([
    { store: 'notes', value: next },
    { store: 'noteIndex', value: index },
  ]);
  return { ...next, summary: index.summary };
}

/** 删除笔记及其索引与图片资源 */
export async function deleteNote(id) {
  const images = await getAllByIndex('noteImages', 'noteId', id);
  const entries = [
    { store: 'notes', key: id },
    { store: 'noteIndex', key: id },
    ...images.map((image) => ({ store: 'noteImages', key: image.id })),
  ];
  await deleteEntries(entries);
}

/* ------------------------------- 笔记图片（Blob） ------------------------------- */

/**
 * 保存笔记图片 Blob
 * @param {string} noteId 所属笔记 ID
 * @param {Blob} blob 图片 Blob/File
 * @param {{ name?: string, mime?: string }} [meta] 元数据
 * @returns {Promise<{ id: string, noteId: string, mime: string, name: string, size: number }>}
 */
export async function saveNoteImage(noteId, blob, meta = {}) {
  if (!noteId) throw new Error('图片缺少所属笔记');
  if (!blob || typeof blob.size !== 'number') throw new Error('图片数据无效');
  const record = {
    id: uid(),
    noteId,
    blob,
    mime: String(meta.mime || blob.type || 'application/octet-stream'),
    name: String(meta.name || ''),
    size: blob.size,
    createdAt: new Date().toISOString(),
  };
  await putItem('noteImages', record);
  return { id: record.id, noteId, mime: record.mime, name: record.name, size: record.size };
}

/** 获取单张笔记图片记录（含 Blob） */
export async function getNoteImage(id) {
  return getItem('noteImages', id);
}

/** 获取某条笔记的全部图片记录 */
export async function getNoteImagesByNote(noteId) {
  return getAllByIndex('noteImages', 'noteId', noteId);
}

/**
 * 清理笔记未引用的图片（保存笔记后调用）
 * @param {string} noteId 笔记 ID
 * @param {Iterable<string>|Set<string>} keepIds 仍被引用的图片 ID 集合
 */
export async function pruneNoteImages(noteId, keepIds) {
  const keep = keepIds instanceof Set ? keepIds : new Set(Array.from(keepIds || []));
  const images = await getAllByIndex('noteImages', 'noteId', noteId);
  const stale = images
    .filter((image) => !keep.has(image.id))
    .map((image) => ({ store: 'noteImages', key: image.id }));
  if (stale.length) await deleteEntries(stale);
}

/* ------------------------------- 笔记目录 ------------------------------- */

/**
 * 获取全部笔记目录名称（兼容旧分类字段，自动把已有笔记分类纳入目录）
 * @returns {Promise<string[]>}
 */
export async function listNoteDirectories() {
  await migrateNoteStorage();
  const stored = await getSetting('noteDirectories', []);
  const names = [];
  const seen = new Set();
  const add = (raw) => {
    const name = String(raw || '').trim();
    if (!name) return;
    const key = name.toLowerCase();
    if (seen.has(key)) return;
    seen.add(key);
    names.push(name);
  };
  if (Array.isArray(stored)) stored.forEach(add);
  let changed = !Array.isArray(stored);

  const indexRecords = await getAll('noteIndex');
  const categories = [...new Set(indexRecords.map((record) => String(record.category || '').trim()).filter(Boolean))].sort(
    (a, b) => a.localeCompare(b, 'zh-CN'),
  );
  for (const category of categories) {
    if (!seen.has(category.toLowerCase())) {
      add(category);
      changed = true;
    }
  }
  if (changed) await setSetting('noteDirectories', names);
  return names;
}

/**
 * 创建笔记目录
 * @param {string} name 目录名称
 * @returns {Promise<string>} 创建后的目录名称
 */
export async function createNoteDirectory(name) {
  const trimmed = String(name || '').trim();
  if (!trimmed) throw new Error('目录名称不能为空');
  if (trimmed.length > 30) throw new Error('目录名称不能超过 30 个字符');
  const current = await listNoteDirectories();
  if (current.some((item) => item.toLowerCase() === trimmed.toLowerCase())) {
    throw new Error('DUPLICATE_DIRECTORY');
  }
  await setSetting('noteDirectories', [...current, trimmed]);
  return trimmed;
}

/**
 * 删除笔记目录，并把目录内的笔记移至未分类（不删除笔记）
 * @param {string} name 目录名称
 * @returns {Promise<{ moved: number }>} 被移动的笔记数量
 */
export async function deleteNoteDirectory(name) {
  const target = String(name || '').trim();
  if (!target) return { moved: 0 };
  const current = await listNoteDirectories();
  await setSetting(
    'noteDirectories',
    current.filter((item) => item !== target),
  );

  const indexRecords = await getAll('noteIndex');
  const targets = indexRecords.filter((record) => String(record.category || '').trim() === target);
  const entries = [];
  for (const meta of targets) {
    const note = await getItem('notes', meta.id);
    if (!note) continue;
    const updated = { ...note, category: '' };
    entries.push({ store: 'notes', value: updated });
    entries.push({ store: 'noteIndex', value: buildNoteIndexRecord(updated) });
  }
  if (entries.length) await putEntries(entries);
  return { moved: targets.length };
}

/* ------------------------------- 待办事项 ------------------------------- */

/**
 * 获取全部待办
 */
export async function listTodos() {
  return getAll('todos');
}

/** 规范化待办截止时间，非法格式置空 */
function normalizeDueTime(value) {
  const text = String(value || '');
  return /^([01]\d|2[0-3]):[0-5]\d$/.test(text) ? text : '';
}

/** 规范化待办重要程度 */
function normalizeTodoImportance(value) {
  return ['normal', 'important', 'urgent'].includes(value) ? value : 'normal';
}

/**
 * 新建待办
 * @param {{ title: string, priority?: 'high'|'medium'|'low', importance?: 'normal'|'important'|'urgent', dueDate?: string, dueTime?: string }} input 待办字段
 * @returns {Promise<object>}
 */
export async function createTodo(input = {}) {
  const title = String(input.title || '').trim();
  if (!title) throw new Error('待办标题不能为空');
  const now = new Date().toISOString();
  const todo = {
    id: uid(),
    title,
    completed: false,
    priority: ['high', 'medium', 'low'].includes(input.priority) ? input.priority : 'medium',
    importance: normalizeTodoImportance(input.importance),
    dueDate: String(input.dueDate || ''),
    dueTime: normalizeDueTime(input.dueTime),
    createdAt: now,
    updatedAt: now,
    completedAt: null,
  };
  await putItem('todos', todo);
  return todo;
}

/**
 * 保存待办
 * @param {object} todo 完整待办对象
 * @returns {Promise<object>}
 */
export async function saveTodo(todo) {
  if (!todo || !todo.id) throw new Error('待办缺少 id');
  const title = String(todo.title || '').trim();
  if (!title) throw new Error('待办标题不能为空');
  const next = {
    ...todo,
    title,
    priority: ['high', 'medium', 'low'].includes(todo.priority) ? todo.priority : 'medium',
    importance: normalizeTodoImportance(todo.importance),
    dueDate: String(todo.dueDate || ''),
    dueTime: normalizeDueTime(todo.dueTime),
    updatedAt: new Date().toISOString(),
  };
  await putItem('todos', next);
  return next;
}

/**
 * 切换待办完成状态
 * @param {string} id 待办 ID
 * @param {boolean} completed 是否完成
 * @returns {Promise<object|null>}
 */
export async function toggleTodo(id, completed) {
  const todo = await getItem('todos', id);
  if (!todo) return null;
  const next = {
    ...todo,
    completed: Boolean(completed),
    completedAt: completed ? new Date().toISOString() : null,
    updatedAt: new Date().toISOString(),
  };
  await putItem('todos', next);
  return next;
}

/** 删除待办 */
export async function deleteTodo(id) {
  await deleteItem('todos', id);
}

/* ------------------------------- 稍后阅读 ------------------------------- */

/** 获取全部稍后阅读记录（含已忽略） */
export async function listDeferred() {
  return getAll('deferred');
}

/**
 * 获取稍后阅读分区：进行中与已归档
 */
export async function getDeferredSections() {
  const all = await listDeferred();
  const visible = all.filter((item) => !item.dismissed);
  return {
    active: visible
      .filter((item) => !item.completed)
      .sort((a, b) => String(b.savedAt || '').localeCompare(String(a.savedAt || ''))),
    archived: visible
      .filter((item) => item.completed)
      .sort((a, b) =>
        String(b.completedAt || b.savedAt || '').localeCompare(String(a.completedAt || a.savedAt || '')),
      ),
  };
}

/**
 * 保存一个标签页到稍后阅读
 * @param {{ url: string, title: string }} tab 标签页信息
 * @returns {Promise<object>}
 */
export async function saveDeferred(tab) {
  const record = {
    id: uid(),
    url: String(tab.url || ''),
    title: String(tab.title || tab.url || ''),
    savedAt: new Date().toISOString(),
    completed: false,
    completedAt: null,
    dismissed: false,
  };
  await putItem('deferred', record);
  return record;
}

/** 勾选稍后阅读（移入归档） */
export async function completeDeferred(id) {
  const record = await getItem('deferred', id);
  if (!record) return null;
  const next = { ...record, completed: true, completedAt: new Date().toISOString() };
  await putItem('deferred', next);
  return next;
}

/** 忽略稍后阅读记录 */
export async function dismissDeferred(id) {
  const record = await getItem('deferred', id);
  if (!record) return null;
  const next = { ...record, dismissed: true };
  await putItem('deferred', next);
  return next;
}

/**
 * 将旧版 chrome.storage.local 中的稍后读数据迁移到 IndexedDB
 * @returns {Promise<number>} 迁移条数
 */
export async function migrateLegacyDeferred() {
  const existing = await getAll('deferred');
  if (existing.length > 0) return 0;
  const legacy = await readLegacyDeferred();
  if (!legacy.length) return 0;

  const seenIds = new Set();
  const records = [];
  for (const item of legacy) {
    if (!item || !item.url) continue;
    let id = String(item.id || uid());
    if (seenIds.has(id)) id = uid();
    seenIds.add(id);
    records.push({
      id,
      url: String(item.url),
      title: String(item.title || item.url),
      savedAt: item.savedAt || new Date().toISOString(),
      completed: Boolean(item.completed),
      completedAt: item.completedAt || null,
      dismissed: Boolean(item.dismissed),
    });
  }
  if (records.length > 0) await putMany('deferred', records);
  await clearLegacyDeferred();
  return records.length;
}

/* ------------------------------- 设置 ------------------------------- */

/**
 * 读取单个设置项
 * @param {string} key 配置键
 * @param {unknown} fallback 默认值
 */
export async function getSetting(key, fallback) {
  const record = await getItem('settings', key);
  return record ? record.value : fallback;
}

/**
 * 写入单个设置项
 * @param {string} key 配置键
 * @param {unknown} value 配置值
 */
export async function setSetting(key, value) {
  await putItem('settings', { key, value });
  return value;
}

/** 获取合并默认值后的全部设置 */
export async function getAllSettings() {
  const records = await getAll('settings');
  const settings = { ...DEFAULT_SETTINGS };
  for (const record of records) {
    if (record && typeof record.key === 'string') settings[record.key] = record.value;
  }
  settings.theme = ['system', 'light', 'dark'].includes(settings.theme) ? settings.theme : 'system';
  return settings;
}

/* ------------------------------- 备份与恢复 ------------------------------- */

/**
 * 导出完整备份对象
 */
export async function exportBackup() {
  const data = {};
  for (const store of BACKUP_DATA_STORES) data[store] = await getAll(store);
  // FileSystemDirectoryHandle 用于记住 Markdown 导出目录，不能写进 JSON 备份。
  data.settings = data.settings.map((record) =>
    LOCAL_ONLY_SETTING_KEYS.has(record?.key) ? { ...record, value: null } : record,
  );
  // 笔记图片 Blob 以 DataURL 写入备份，便于单文件导入恢复。
  const images = await getAll('noteImages');
  data.noteImages = await Promise.all(
    images.map(async (image) => {
      let dataUrl = '';
      try {
        dataUrl = image.blob ? await blobToDataUrl(image.blob) : '';
      } catch (error) {
        console.warn('[hello] 导出笔记图片失败:', error);
      }
      return {
        id: image.id,
        noteId: image.noteId || '',
        name: image.name || '',
        mime: image.mime || image.blob?.type || 'application/octet-stream',
        size: image.size ?? image.blob?.size ?? 0,
        createdAt: image.createdAt || '',
        dataUrl,
      };
    }),
  );
  return {
    app: BACKUP_APP,
    version: APP_VERSION,
    exportedAt: new Date().toISOString(),
    data,
  };
}

/**
 * 从备份对象恢复数据（覆盖全部仓库）
 * @param {unknown} payload 备份对象
 */
export async function restoreBackup(payload) {
  const check = validateBackup(payload);
  if (!check.ok) throw new Error(check.error);
  const storeMap = {};
  for (const store of BACKUP_DATA_STORES) {
    storeMap[store] = Array.isArray(payload.data[store]) ? payload.data[store] : [];
  }
  // 目录句柄和本机导出状态不可跨设备恢复，保留当前浏览器已有的本地配置。
  const localSettings = (await getAll('settings')).filter((record) => LOCAL_ONLY_SETTING_KEYS.has(record?.key));
  storeMap.settings = storeMap.settings.filter((record) => !LOCAL_ONLY_SETTING_KEYS.has(record?.key));
  storeMap.settings.push(...localSettings);

  // 恢复笔记图片：DataURL → Blob；旧备份没有 noteImages 时视为无图片。
  const restoredImages = [];
  for (const item of payload.data.noteImages || []) {
    const blob = dataUrlToBlob(item.dataUrl);
    if (!blob) continue;
    restoredImages.push({
      id: item.id,
      noteId: String(item.noteId || ''),
      blob,
      mime: item.mime || blob.type || 'application/octet-stream',
      name: item.name || '',
      size: item.size || blob.size,
      createdAt: item.createdAt || new Date().toISOString(),
    });
  }
  storeMap.noteImages = restoredImages;
  storeMap.noteIndex = [];

  await replaceStores(storeMap);
  // 重建摘要/纯文本索引，并兼容旧备份中的内联 Base64 图片。
  await migrateNoteStorageInternal();
  await setSetting('noteStorageVersion', 2);
}

/** 清空工作数据（保留设置） */
export async function resetWorkData() {
  await clearStores(['logs', 'notes', 'noteIndex', 'noteImages', 'todos', 'deferred']);
}

/** 获取各类数据条数，用于设置页展示 */
export async function getDataCounts() {
  const counts = {};
  for (const store of ['logs', 'notes', 'noteImages', 'todos', 'deferred']) {
    counts[store] = (await getAll(store)).length;
  }
  return counts;
}
