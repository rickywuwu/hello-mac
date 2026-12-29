/**
 * 轻量弹窗组件：确认框、设置面板、编辑表单共用
 */

import { escapeHtml } from './utils.js';
import { ICONS } from './dom.js';

/** 获取或创建弹窗挂载容器 */
function getModalRoot() {
  let root = document.getElementById('modal-root');
  if (!root) {
    root = document.createElement('div');
    root.id = 'modal-root';
    document.body.appendChild(root);
  }
  return root;
}

/**
 * 打开一个通用弹窗
 * @param {object} options 配置
 * @param {string} options.title 标题
 * @param {string} [options.content] 正文 HTML
 * @param {string} [options.footer] 底部按钮 HTML
 * @param {string} [options.className] 附加类名
 * @param {boolean} [options.dismissible=true] 是否允许 Esc / 点击遮罩关闭
 * @param {(modalEl: HTMLElement, close: (value?: unknown) => void) => void} [options.onMount] 挂载回调
 * @returns {Promise<unknown>} 关闭时 resolve 的值
 */
export function showModal({ title, content = '', footer = '', className = '', dismissible = true, onMount }) {
  return new Promise((resolve) => {
    const overlay = document.createElement('div');
    overlay.className = 'modal-overlay';
    overlay.innerHTML = `
      <div class="modal ${className}" role="dialog" aria-modal="true" aria-label="${escapeHtml(title)}">
        <div class="modal-head">
          <h3 class="modal-title">${escapeHtml(title)}</h3>
          <button class="icon-btn modal-close" type="button" data-modal-close aria-label="关闭">${ICONS.close}</button>
        </div>
        <div class="modal-body">${content}</div>
        ${footer ? `<div class="modal-foot">${footer}</div>` : ''}
      </div>`;

    const modal = overlay.querySelector('.modal');
    const previousFocus = document.activeElement;
    let closed = false;

    const handleKeydown = (event) => {
      if (event.key === 'Escape' && dismissible) {
        event.preventDefault();
        close(null);
      }
    };

    const close = (value = null) => {
      if (closed) return;
      closed = true;
      document.removeEventListener('keydown', handleKeydown, true);
      overlay.classList.remove('is-open');
      setTimeout(() => overlay.remove(), 180);
      if (previousFocus && typeof previousFocus.focus === 'function') {
        try {
          previousFocus.focus({ preventScroll: true });
        } catch {
          // 忽略
        }
      }
      resolve(value);
    };

    overlay.addEventListener('mousedown', (event) => {
      if (event.target === overlay && dismissible) close(null);
    });

    overlay.addEventListener('click', (event) => {
      const closer = event.target.closest('[data-modal-close]');
      if (!closer) return;
      const rawValue = closer.dataset.modalValue;
      let value = null;
      if (rawValue === 'confirm') value = 'confirm';
      else if (rawValue === 'cancel') value = 'cancel';
      else if (rawValue !== undefined) value = rawValue;
      close(value);
    });

    getModalRoot().appendChild(overlay);
    document.addEventListener('keydown', handleKeydown, true);
    requestAnimationFrame(() => {
      overlay.classList.add('is-open');
      const focusTarget = modal.querySelector(
        '.modal-body [autofocus], .modal-body input:not([type="file"]), .modal-body textarea, .modal-body select, .modal-body .segmented-item.is-active, .modal-foot .btn:not(.ghost), .modal-foot .btn, .modal-body button',
      );
      if (focusTarget && typeof focusTarget.focus === 'function') {
        try {
          focusTarget.focus({ preventScroll: true });
        } catch {
          // 忽略
        }
      }
    });

    if (typeof onMount === 'function') onMount(modal, close);
  });
}

/**
 * 确认弹窗
 * @param {object} options 配置
 * @param {string} options.title 标题
 * @param {string} options.message 提示内容
 * @param {string} [options.confirmText='确定'] 确认按钮文案
 * @param {string} [options.cancelText='取消'] 取消按钮文案
 * @param {boolean} [options.danger=false] 是否为危险操作
 * @returns {Promise<boolean>} 是否确认
 */
export function confirmDialog({ title, message, confirmText = '确定', cancelText = '取消', danger = false }) {
  return showModal({
    title,
    content: `<p class="modal-message">${escapeHtml(message)}</p>`,
    className: 'modal-sm',
    footer: `
      <button class="btn ghost" type="button" data-modal-close data-modal-value="cancel">${escapeHtml(cancelText)}</button>
      <button class="btn ${danger ? 'danger' : 'primary'}" type="button" data-modal-close data-modal-value="confirm">${escapeHtml(confirmText)}</button>`,
  }).then((value) => value === 'confirm');
}
