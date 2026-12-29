/**
 * 通用工具函数：唯一标识、HTML 转义、防抖、数值范围限制
 */

/**
 * 生成唯一标识，优先使用 crypto.randomUUID
 * @returns {string}
 */
export function uid() {
  if (typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function') {
    return crypto.randomUUID();
  }
  return `${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 10)}`;
}

/**
 * 将文本转义为可安全插入 HTML 的字符串
 * @param {unknown} value 原始值
 * @returns {string}
 */
export function escapeHtml(value) {
  return String(value ?? '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

/**
 * 创建带 flush/cancel 能力的防抖函数，适用于自动保存场景
 * @param {Function} fn 需要防抖执行的函数
 * @param {number} wait 等待毫秒数
 * @returns {Function & { flush: () => unknown, cancel: () => void, pending: () => boolean }}
 */
export function debounce(fn, wait) {
  let timer = null;
  let lastArgs = null;

  const wrapped = (...args) => {
    lastArgs = args;
    if (timer) clearTimeout(timer);
    timer = setTimeout(() => {
      timer = null;
      const currentArgs = lastArgs;
      lastArgs = null;
      fn(...currentArgs);
    }, wait);
  };

  wrapped.flush = () => {
    if (!timer) return undefined;
    clearTimeout(timer);
    timer = null;
    const currentArgs = lastArgs;
    lastArgs = null;
    return fn(...currentArgs);
  };

  wrapped.cancel = () => {
    if (timer) clearTimeout(timer);
    timer = null;
    lastArgs = null;
  };

  wrapped.pending = () => timer !== null;

  return wrapped;
}

/**
 * 将数值限制在指定区间内
 * @param {number} value 数值
 * @param {number} min 最小值
 * @param {number} max 最大值
 * @returns {number}
 */
export function clamp(value, min, max) {
  return Math.min(Math.max(value, min), max);
}
