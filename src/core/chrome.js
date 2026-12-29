/**
 * Chrome 扩展 API 兼容封装
 * 在普通浏览器预览环境下会降级为空数据，保证页面仍可运行
 */

const api = typeof chrome !== 'undefined' ? chrome : null;

/** 是否运行在 Chrome 扩展环境 */
export function isExtensionRuntime() {
  return Boolean(api?.runtime?.id && api?.tabs?.query);
}

/** 获取扩展 ID */
export function getExtensionId() {
  return api?.runtime?.id || '';
}

/** 获取扩展自身页面地址（用于识别重复的 Hello 标签页） */
export function getOwnPageUrl() {
  try {
    return api?.runtime?.getURL ? api.runtime.getURL('index.html') : '';
  } catch {
    return '';
  }
}

/**
 * 查询所有标签页
 * @returns {Promise<Array<object>>}
 */
export async function queryAllTabs() {
  if (!api?.tabs?.query) return [];
  try {
    const tabs = await api.tabs.query({});
    return Array.isArray(tabs) ? tabs : [];
  } catch {
    return [];
  }
}

/**
 * 关闭指定 ID 的标签页
 * @param {number[]} ids 标签页 ID 列表
 */
export async function removeTabs(ids) {
  if (!api?.tabs?.remove || !ids || ids.length === 0) return;
  try {
    await api.tabs.remove(ids);
  } catch {
    // 标签页可能已被用户关闭，忽略
  }
}

/**
 * 激活指定标签页
 * @param {number} tabId 标签页 ID
 */
export async function activateTab(tabId) {
  if (!api?.tabs?.update || tabId == null) return;
  try {
    await api.tabs.update(tabId, { active: true });
  } catch {
    // 忽略
  }
}

/**
 * 聚焦到指定窗口
 * @param {number} windowId 窗口 ID
 */
export async function focusWindow(windowId) {
  if (!api?.windows?.update || windowId == null) return;
  try {
    await api.windows.update(windowId, { focused: true });
  } catch {
    // 忽略
  }
}

/**
 * 获取当前窗口
 * @returns {Promise<{ id?: number }|null>}
 */
export async function getCurrentWindow() {
  if (!api?.windows?.getCurrent) return null;
  try {
    return await api.windows.getCurrent();
  } catch {
    return null;
  }
}

/**
 * 读取旧版保存在 chrome.storage.local 中的稍后读数据
 * @returns {Promise<Array<object>>}
 */
export async function readLegacyDeferred() {
  if (!api?.storage?.local?.get) return [];
  try {
    const result = await api.storage.local.get('deferred');
    return Array.isArray(result?.deferred) ? result.deferred : [];
  } catch {
    return [];
  }
}

/** 清除旧版 chrome.storage.local 稍后读数据，避免重复迁移 */
export async function clearLegacyDeferred() {
  if (!api?.storage?.local?.remove) return;
  try {
    await api.storage.local.remove('deferred');
  } catch {
    // 忽略
  }
}

/**
 * 获取本地站点图标地址（使用 Chrome 内置 _favicon 接口，离线可用）
 * @param {string} pageUrl 页面地址
 * @returns {string}
 */
export function getFaviconUrl(pageUrl) {
  if (!api?.runtime?.getURL || !pageUrl) return '';
  try {
    return api.runtime.getURL(`/_favicon/?pageUrl=${encodeURIComponent(pageUrl)}&size=16`);
  } catch {
    return '';
  }
}

/**
 * 请求浏览器将扩展的本地数据标记为持久化存储。
 *
 * Manifest 已声明 unlimitedStorage；这里再调用 persist() 作为兼容旧版本
 * Chrome/不同配置的 best-effort 保护。失败不影响应用启动。
 */
export async function requestPersistentStorage() {
  try {
    if (navigator.storage?.persist) return await navigator.storage.persist();
  } catch {
    // 浏览器拒绝或不支持时继续使用 IndexedDB
  }
  return false;
}
