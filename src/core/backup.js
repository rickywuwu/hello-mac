/**
 * 备份文件校验：纯函数，便于单元测试
 */

export const BACKUP_APP = 'hello';
export const BACKUP_STORES = ['logs', 'notes', 'todos', 'deferred', 'settings'];

/**
 * 校验单个仓库记录是否满足 keyPath 要求
 * @param {string} store 仓库名称
 * @param {unknown} item 记录
 * @returns {string} 错误信息，空字符串代表通过
 */
function validateItem(store, item) {
  if (!item || typeof item !== 'object' || Array.isArray(item)) {
    return `${store} 中存在格式不正确的记录`;
  }
  if (store === 'logs') {
    return typeof item.date === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(item.date)
      ? ''
      : '工作日志缺少有效的 date 字段';
  }
  if (store === 'notes' || store === 'todos' || store === 'deferred') {
    return typeof item.id === 'string' && item.id.length > 0 ? '' : `${store} 中存在缺少 id 的记录`;
  }
  if (store === 'settings') {
    return typeof item.key === 'string' && item.key.length > 0 ? '' : '配置项缺少 key 字段';
  }
  return '';
}

/**
 * 校验备份文件结构
 * @param {unknown} payload 解析后的 JSON 对象
 * @returns {{ ok: boolean, error?: string, summary?: Record<string, number> }}
 */
export function validateBackup(payload) {
  if (!payload || typeof payload !== 'object' || Array.isArray(payload)) {
    return { ok: false, error: '备份文件格式不正确' };
  }
  if (payload.app !== BACKUP_APP) {
    return { ok: false, error: '这不是 Hello 的备份文件' };
  }
  if (!payload.data || typeof payload.data !== 'object' || Array.isArray(payload.data)) {
    return { ok: false, error: '备份文件缺少 data 字段' };
  }

  const summary = {};
  for (const store of BACKUP_STORES) {
    const list = payload.data[store];
    if (!Array.isArray(list)) {
      return { ok: false, error: `备份中的 ${store} 数据格式不正确` };
    }
    const seenKeys = new Set();
    for (const item of list) {
      const error = validateItem(store, item);
      if (error) return { ok: false, error };
      const key = store === 'logs' ? item.date : store === 'settings' ? item.key : item.id;
      if (seenKeys.has(key)) return { ok: false, error: `备份中的 ${store} 存在重复记录` };
      seenKeys.add(key);
    }
    summary[store] = list.length;
  }

  // noteImages 为 v2 新增的可选仓库：兼容没有图片的旧备份，存在时必须格式正确。
  if (payload.data.noteImages !== undefined) {
    const list = payload.data.noteImages;
    if (!Array.isArray(list)) {
      return { ok: false, error: '备份中的 noteImages 数据格式不正确' };
    }
    const seenIds = new Set();
    for (const item of list) {
      if (!item || typeof item !== 'object' || Array.isArray(item)) {
        return { ok: false, error: '备份中的 noteImages 存在格式不正确的记录' };
      }
      if (typeof item.id !== 'string' || item.id.length === 0) {
        return { ok: false, error: '备份中的 noteImages 存在缺少 id 的记录' };
      }
      if (typeof item.noteId !== 'string' || typeof item.dataUrl !== 'string' || !item.dataUrl.startsWith('data:')) {
        return { ok: false, error: '备份中的笔记图片缺少有效的 noteId 或 dataUrl' };
      }
      if (seenIds.has(item.id)) {
        return { ok: false, error: '备份中的 noteImages 存在重复记录' };
      }
      seenIds.add(item.id);
    }
    summary.noteImages = list.length;
  }

  return { ok: true, summary };
}
