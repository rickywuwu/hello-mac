/**
 * DOM 辅助：图标库、Toast 提示
 */

import { escapeHtml } from './utils.js';

/**
 * 生成统一风格的描边 SVG 图标
 * @param {string} content 内部路径
 * @param {number} strokeWidth 线宽
 */
function svg(content, strokeWidth = 1.8) {
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="${strokeWidth}" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${content}</svg>`;
}

export const ICONS = {
  tabs: svg('<path d="M3 8.25V18A2.25 2.25 0 0 0 5.25 20.25h13.5A2.25 2.25 0 0 0 21 18V8.25M3 8.25V6a2.25 2.25 0 0 1 2.25-2.25h13.5A2.25 2.25 0 0 1 21 6v2.25M3 8.25h18"/>'),
  logs: svg('<path d="M12 6.75c-1.9-1.3-4.4-1.9-7.5-1.8v12.6c3.1-.1 5.6.5 7.5 1.8 1.9-1.3 4.4-1.9 7.5-1.8V4.95c-3.1-.1-5.6.5-7.5 1.8Zm0 0v12.6"/>'),
  notes: svg('<path d="M16.86 4.49a1.62 1.62 0 0 1 2.3 0l.35.35a1.62 1.62 0 0 1 0 2.3L9.6 17.05 5 18.5l1.45-4.6L16.86 4.49Z"/><path d="M13 20h7"/>'),
  todos: svg('<rect x="3.5" y="3.5" width="17" height="17" rx="4"/><path d="m8.2 12.2 2.5 2.5 5-5.4"/>'),
  settings: svg('<circle cx="12" cy="12" r="3.2"/><path d="M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 1 1-2.83 2.83l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 1 1-4 0v-.09a1.65 1.65 0 0 0-1.08-1.51 1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 1 1-2.83-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 1 1 0-4h.09A1.65 1.65 0 0 0 4.6 9a1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 1 1 2.83-2.83l.06.06A1.65 1.65 0 0 0 9 4.6h.08A1.65 1.65 0 0 0 10.09 3V3a2 2 0 1 1 4 0v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 1 1 2.83 2.83l-.06.06A1.65 1.65 0 0 0 19.4 9v.08a1.65 1.65 0 0 0 1.51 1H21a2 2 0 1 1 0 4h-.09a1.65 1.65 0 0 0-1.51 1Z"/>'),
  close: svg('<path d="M6 18 18 6M6 6l12 12"/>', 2),
  plus: svg('<path d="M12 5v14M5 12h14"/>', 2),
  trash: svg('<path d="M4 7h16M9 7V4.8c0-.44.36-.8.8-.8h4.4c.44 0 .8.36.8.8V7m3.5 0-.8 12.1a2 2 0 0 1-2 1.9H10.3a2 2 0 0 1-2-1.9L7.5 7M10 11v6M14 11v6"/>'),
  edit: svg('<path d="M16.86 4.49a1.62 1.62 0 0 1 2.3 0l.35.35a1.62 1.62 0 0 1 0 2.3L9.6 17.05 5 18.5l1.45-4.6L16.86 4.49Z"/>'),
  focus: svg('<path d="m4.5 19.5 15-15m0 0H8.25m11.25 0v11.25"/>'),
  archive: svg('<path d="M20.25 7.5l-.625 10.632a2.25 2.25 0 0 1-2.247 2.118H6.622a2.25 2.25 0 0 1-2.247-2.118L3.75 7.5m6 4.125l2.25 2.25m0 0l2.25 2.25M12 13.875l2.25-2.25M12 13.875l-2.25 2.25M3.375 7.5h17.25c.621 0 1.125-.504 1.125-1.125v-1.5c0-.621-.504-1.125-1.125-1.125H3.375c-.621 0-1.125.504-1.125 1.125v1.5c0 .621.504 1.125 1.125 1.125Z"/>'),
  bookmark: svg('<path d="M17.6 3.32c1.1.13 1.9 1.08 1.9 2.19V21L12 17.25 4.5 21V5.51c0-1.11.8-2.06 1.9-2.19a48.5 48.5 0 0 1 11.2 0Z"/>'),
  sun: svg('<circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.93 4.93l1.42 1.42M17.66 17.66l1.41 1.41M2 12h2M20 12h2M4.93 19.07l1.42-1.42M17.66 6.34l1.41-1.41"/>'),
  moon: svg('<path d="M21 12.8A8.5 8.5 0 1 1 11.2 3a6.6 6.6 0 0 0 9.8 9.8Z"/>'),
  monitor: svg('<rect x="3" y="4" width="18" height="12" rx="2"/><path d="M8 20h8M12 16v4"/>'),
  search: svg('<circle cx="11" cy="11" r="7"/><path d="m20 20-3.5-3.5"/>'),
  chevronLeft: svg('<path d="m15 18-6-6 6-6"/>', 2),
  chevronRight: svg('<path d="m9 18 6-6-6-6"/>', 2),
  chevronDown: svg('<path d="m6 9 6 6 6-6"/>', 2),
  calendar: svg('<rect x="3" y="5" width="18" height="16" rx="2"/><path d="M16 3v4M8 3v4M3 10h18"/>'),
  clock: svg('<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>'),
  refresh: svg('<path d="M20 12a8 8 0 0 1-14.3 4.9M4 12a8 8 0 0 1 14.3-4.9M18.5 3.5v4h-4M5.5 20.5v-4h4"/>'),
  check: svg('<path d="m4.5 12.75 6 6 9-13.5"/>', 2),
  checkCircle: svg('<circle cx="12" cy="12" r="9"/><path d="m8.25 12.3 2.6 2.6 4.9-5.6"/>'),
  alert: svg('<path d="M12 9v4m0 4h.01M10.3 3.9 2.6 17.2A2 2 0 0 0 4.3 20h15.4a2 2 0 0 0 1.7-2.8L13.7 3.9a2 2 0 0 0-3.4 0Z"/>'),
  inbox: svg('<path d="M4 13.5V6a2 2 0 0 1 2-2h12a2 2 0 0 1 2 2v7.5M4 13.5h4.5l1.2 2.2h4.6l1.2-2.2H20M4 13.5V18a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-4.5"/>'),
  tag: svg('<path d="M3.5 12.2V5a1.5 1.5 0 0 1 1.5-1.5h7.2a1.5 1.5 0 0 1 1.06.44l7.1 7.1a1.5 1.5 0 0 1 0 2.12l-7.2 7.2a1.5 1.5 0 0 1-2.12 0l-7.1-7.1a1.5 1.5 0 0 1-.44-1.06Z"/><circle cx="7.75" cy="7.75" r="1.1"/>'),
};

let toastTimer = null;

/**
 * 显示底部轻提示
 * @param {string} message 提示文本
 * @param {'success'|'error'} [type='success'] 类型
 */
export function showToast(message, type = 'success') {
  const toast = document.getElementById('toast');
  if (!toast) return;
  toast.innerHTML = `${type === 'error' ? ICONS.alert : ICONS.checkCircle}<span>${escapeHtml(message)}</span>`;
  toast.classList.toggle('toast-error', type === 'error');
  toast.classList.add('visible');
  if (toastTimer) clearTimeout(toastTimer);
  toastTimer = setTimeout(() => toast.classList.remove('visible'), 2400);
}
