/**
 * wangEditor 5 富文本编辑器封装
 * 通过动态 import 按需加载，首次打开笔记编辑器时才下载对应分包
 */

import { clamp } from '../../core/utils.js';
import { computeToolbarPlacement, isMultiLineSelection } from './toolbar-position.js';

let modulePromise = null;

// 菜单行为、可用状态和选区操作都交给 wangEditor。
// 文字颜色、背景高亮、有序/无序列表为高频操作，直接放在主栏；
// 其余低频操作收进“更多”分组。
const toolbarKeys = [
  'headerSelect', '|',
  {
    key: 'group-justify',
    title: '对齐',
    iconSvg: '<svg viewBox="0 0 20 20"><path d="M1 2h18v2H1zM1 7h12v2H1zM1 12h18v2H1zM1 17h12v2H1z"/></svg>',
    menuKeys: ['justifyLeft', 'justifyCenter', 'justifyRight', 'justifyJustify'],
  },
  '|', 'bold', 'through', 'italic', 'underline', 'code', 'insertLink', '|',
  'color', 'bgColor', '|',
  'bulletedList', 'numberedList', '|',
  {
    key: 'group-more',
    title: '更多',
    menuKeys: [
      'fontSize',
      'todo', 'blockquote',
      'codeBlock', 'divider',
      'insertTable', 'clearStyle',
      'sup', 'sub',
      'undo', 'redo',
    ],
  },
];

/** 动态加载 wangEditor 及其样式 */
function loadWangEditor() {
  if (!modulePromise) {
    modulePromise = Promise.all([
      import('@wangeditor/editor'),
      import('@wangeditor/editor/dist/css/style.css'),
    ])
      .then(([editorModule]) => editorModule)
      .catch((error) => {
        modulePromise = null;
        throw error;
      });
  }
  return modulePromise;
}

/** 将本地图片读取为 base64，保证离线可用 */
function readFileAsDataUrl(file) {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(String(reader.result || ''));
    reader.onerror = () => reject(reader.error || new Error('读取图片失败'));
    reader.readAsDataURL(file);
  });
}

/**
 * 将 wangEditor 工具栏改为选中文字时出现的悬浮格式条。
 * wangEditor 仍负责菜单行为，这里只负责显示、定位和生命周期。
 */
function setupFloatingToolbar(toolbarEl, editorEl, editor) {
  const controller = new AbortController();
  const { signal } = controller;
  let pointerId = null;
  let frame = 0;
  let openGroup = null;

  function closeGroup() {
    if (!openGroup) return;
    openGroup.setAttribute('aria-expanded', 'false');
    openGroup = null;
  }

  // 原生分组默认悬停展开。这里改用点击，防止浮条出现时正好经过鼠标而误开。
  toolbarEl.addEventListener('click', (event) => {
    const trigger = event.target.closest('.w-e-bar-item-group > button');
    if (trigger) {
      const wasOpen = openGroup === trigger;
      closeGroup();
      editor.hidePanelOrModal();
      if (!wasOpen && !trigger.classList.contains('disabled')) {
        openGroup = trigger;
        trigger.setAttribute('aria-expanded', 'true');
      }
      return;
    }
    const key = event.target.closest('button')?.dataset.menuKey;
    if (!['fontSize', 'color', 'insertTable'].includes(key)) closeGroup();
  }, { signal });

  editorEl.addEventListener('keydown', (event) => {
    if (event.key === 'Escape') {
      closeGroup();
      editor.hidePanelOrModal();
    }
  }, { signal });

  function hide() {
    closeGroup();
    cancelAnimationFrame(frame);
    frame = 0;
    if (!toolbarEl.hidden) toolbarEl.hidden = true;
  }

  function position() {
    frame = 0;
    const selection = window.getSelection();
    const editable = editorEl.querySelector('[data-slate-editor]');
    if (
      !editable || editable !== document.activeElement ||
      !selection?.rangeCount || selection.isCollapsed ||
      !editable.contains(selection.anchorNode) || !editable.contains(selection.focusNode) ||
      !selection.toString().trim()
    ) {
      hide();
      return;
    }

    const range = selection.getRangeAt(0);
    const rect = range.getBoundingClientRect();
    const bounds = editorEl.getBoundingClientRect();
    const top = Math.max(rect.top, bounds.top, 0);
    const bottom = Math.min(rect.bottom, bounds.bottom, window.innerHeight);
    if (bottom <= top || !rect.width) {
      hide();
      return;
    }
    // 单行选区（含同一行内多个片段）放在上方；跨行或自动换行选区放在下方
    const multiLine = isMultiLineSelection(range.getClientRects());

    // 同一帧内完成首次测量和定位。更新已有浮条时只移动位置，不反复切换可见性。
    if (toolbarEl.hidden) {
      toolbarEl.hidden = false;
      for (const button of toolbarEl.querySelectorAll('.w-e-bar-item-group > button')) {
        const group = toolbarKeys.find((item) => item.key === button.dataset.menuKey);
        button.setAttribute('aria-label', group.title);
        button.setAttribute('aria-expanded', 'false');
      }
    }
    const { width, height } = toolbarEl.getBoundingClientRect();
    const gap = 10;
    const padding = 8;
    const left = rect.left + (rect.width - width) / 2;
    const placement = computeToolbarPlacement({
      top,
      bottom,
      toolbarHeight: height,
      viewportHeight: window.innerHeight,
      multiLine,
      padding,
      gap,
    });
    toolbarEl.style.left = `${Math.round(clamp(left, padding, window.innerWidth - width - padding))}px`;
    toolbarEl.style.top = `${Math.round(placement.top)}px`;
    const spaceBelow = window.innerHeight - placement.top - height;
    toolbarEl.classList.toggle('opens-up', spaceBelow < 320 && placement.top > spaceBelow);
  }

  function schedulePosition() {
    if (pointerId === null && !frame && editorEl.contains(document.activeElement)) {
      frame = requestAnimationFrame(position);
    }
  }

  function cancelSelection() {
    pointerId = null;
    editorEl.classList.remove('is-selecting');
    hide();
  }

  // 监听窗口上的释放事件，拖出正文后松手也能正确结束选区操作。
  document.addEventListener('pointerdown', (event) => {
    if (toolbarEl.contains(event.target)) return;
    hide();
    if (event.button !== 0 || !event.isPrimary || !editorEl.contains(event.target)) return;
    if (!event.target.closest('[data-slate-editor]')) return;
    pointerId = event.pointerId;
    editorEl.classList.add('is-selecting');
  }, { capture: true, signal });
  window.addEventListener('pointerup', (event) => {
    if (pointerId !== event.pointerId) return;
    pointerId = null;
    editorEl.classList.remove('is-selecting');
    schedulePosition();
  }, { capture: true, signal });
  window.addEventListener('pointercancel', cancelSelection, { capture: true, signal });
  window.addEventListener('blur', cancelSelection, { signal });
  document.addEventListener('selectionchange', schedulePosition, { signal });
  editorEl.addEventListener('focusout', hide, { signal });
  window.addEventListener('resize', schedulePosition, { signal });
  window.addEventListener('scroll', schedulePosition, { capture: true, signal });

  return () => {
    controller.abort();
    cancelSelection();
  };
}

/**
 * 创建富文本编辑器
 * @param {object} options 配置
 * @param {HTMLElement} options.toolbarEl 工具栏容器
 * @param {HTMLElement} options.editorEl 编辑区域容器
 * @param {string} [options.html] 初始 HTML
 * @param {string} [options.placeholder] 占位提示
 * @param {() => void} [options.onChange] 内容变化回调
 * @param {(file: File) => Promise<{ url: string, alt?: string, href?: string }>} [options.uploadImage] 图片上传回调（由外部保存 Blob 并返回可显示的临时地址）
 * @returns {Promise<{ editor: object, toolbar: object, destroy: () => void }>}
 */
export async function createRichEditor({ toolbarEl, editorEl, html = '', placeholder = '', onChange, uploadImage }) {
  const { createEditor, createToolbar } = await loadWangEditor();

  editorEl.innerHTML = '';
  toolbarEl.innerHTML = '';

  const editorConfig = {
    placeholder,
    // 普通文本只使用 Hello 格式条，保留 wangEditor 的图片、表格等上下文菜单。
    hoverbarKeys: { text: { menuKeys: [] } },
    onChange: () => {
      if (typeof onChange === 'function') onChange();
    },
    MENU_CONF: {
      uploadImage: {
        // 优先把图片存为 IndexedDB Blob，仅把临时 object URL 插入编辑器；
        // 未提供 uploadImage 回调时退回 base64，兼容独立使用编辑器封装的场景。
        async customUpload(file, insertFn) {
          if (typeof uploadImage === 'function') {
            try {
              const result = await uploadImage(file);
              const url = typeof result === 'string' ? result : result?.url;
              if (!url) throw new Error('图片保存未返回地址');
              insertFn(url, result?.alt || file?.name || 'image', result?.href || '');
            } catch (error) {
              console.error('[hello] 插入图片失败:', error);
            }
            return;
          }
          const dataUrl = await readFileAsDataUrl(file);
          insertFn(dataUrl, file?.name || 'image', '');
        },
      },
    },
  };

  const editor = createEditor({
    selector: editorEl,
    html: html || '<p><br></p>',
    config: editorConfig,
    mode: 'default',
  });

  const toolbar = createToolbar({
    editor,
    selector: toolbarEl,
    config: { toolbarKeys },
    mode: 'default',
  });
  const destroyFloatingToolbar = setupFloatingToolbar(toolbarEl, editorEl, editor);

  return {
    editor,
    toolbar,
    destroy() {
      destroyFloatingToolbar();
      try {
        toolbar?.destroy();
      } catch {
        // 忽略销毁异常
      }
      try {
        editor?.destroy();
      } catch {
        // 忽略销毁异常
      }
    },
  };
}
