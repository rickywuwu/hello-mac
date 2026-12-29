/**
 * 工作笔记视图：目录管理 + 摘要列表 + 纯文本索引搜索 + wangEditor 5 富文本编辑（按需加载）
 */

import * as repo from '../../data/repository.js';
import { escapeHtml, debounce } from '../../core/utils.js';
import { ICONS, showToast } from '../../core/dom.js';
import { relativeTime, formatTime } from '../../core/date.js';
import { confirmDialog } from '../../core/modal.js';
import { getNoteSnippet, parseTags, availableTags, filterNotes, getDisplayTitle } from './note-utils.js';
import { extractNoteAssetIds, replaceNoteAssetRefs, NOTE_ASSET_PREFIX } from '../../core/note-content.js';
import {
  saveNoteSelection,
  markLastNoteId,
  getNoteSelection,
  removeNoteSelection,
  pruneNoteSelections,
} from './note-selection.js';
import { createRichEditor } from './editor.js';
import { findOccurrences, replaceTextInHtml } from './find-replace.js';

const FOLDER_ICON = `<svg class="dir-icon" viewBox="0 0 20 20" width="14" height="14" aria-hidden="true"><path d="M2 5.5A1.5 1.5 0 0 1 3.5 4h4l1.7 1.8h7.3A1.5 1.5 0 0 1 18 7.3v7.2a1.5 1.5 0 0 1-1.5 1.5h-13A1.5 1.5 0 0 1 2 14.5z" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linejoin="round"/></svg>`;
const IMAGE_ICON = `<svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="3" y="4" width="18" height="16" rx="2"/><circle cx="8.5" cy="9.5" r="1.6"/><path d="m21 15-4.5-4.5L6 20"/></svg>`;

/**
 * 创建工作笔记视图
 */
export function createNotesView() {
  let rootEl = null;
  let controller = null;
  let refs = {};
  /** 列表摘要（不含正文 content） */
  let notes = [];
  /** 目录名称列表（持久化在 settings.noteDirectories） */
  let directories = [];
  let tagOptions = [];
  /** 当前打开的完整笔记（含正文，按需读取） */
  let currentNote = null;
  let query = '';
  let directoryFilter = 'all';
  let searchResults = null;
  let searchToken = 0;

  let richHandle = null;
  let editorInitPromise = null;
  let editorNoteId = null;
  let editorToken = 0;
  let suppressEditorChange = false;
  let destroyed = false;
  let activeEditorHtml = '';
  let activeObjectUrls = [];
  const objectUrlToAssetId = new Map();
  let selectionSaveTimer = 0;
  let restoringSelection = false;
  /** 点击插入图片按钮时暂存的编辑器选区，选完文件后据此还原插入位置 */
  let pendingImageSelection = null;
  let findState = { query: '', currentIndex: -1, matchCount: 0 };

  const saveDebounced = debounce(persistCurrentNote, 700);

  /** 更新保存状态展示 */
  function setSaveStatus(text, state = 'saved') {
    if (!refs.noteSaveStatus) return;
    refs.noteSaveStatus.textContent = text;
    refs.noteSaveStatus.dataset.state = state;
  }

  /** 释放当前笔记图片的临时 object URL */
  function releaseNoteImageUrls() {
    for (const url of activeObjectUrls) {
      try {
        URL.revokeObjectURL(url);
      } catch {
        // 忽略释放异常
      }
    }
    activeObjectUrls = [];
    objectUrlToAssetId.clear();
  }

  /**
   * 将持久化 HTML 中的 hello-asset:// 图片引用转换为临时 object URL 供编辑器显示
   * @param {string} storedHtml 存储的 HTML
   * @returns {Promise<string>}
   */
  async function hydrateNoteContent(storedHtml) {
    const html = String(storedHtml || '');
    const assetIds = extractNoteAssetIds(html);
    if (assetIds.size === 0) return html;
    const replacements = new Map();
    for (const assetId of assetIds) {
      try {
        const image = await repo.getNoteImage(assetId);
        if (!image?.blob) continue;
        const url = URL.createObjectURL(image.blob);
        activeObjectUrls.push(url);
        objectUrlToAssetId.set(url, assetId);
        replacements.set(assetId, url);
      } catch (error) {
        console.warn('[hello] 加载笔记图片失败:', error);
      }
    }
    return replaceNoteAssetRefs(html, (assetId) => replacements.get(assetId));
  }

  /**
   * 将编辑器 HTML 中的临时 object URL 还原为持久化的 hello-asset:// 引用
   * @param {string} html 编辑器 HTML
   * @returns {string}
   */
  function dehydrateNoteHtml(html) {
    let next = String(html || '');
    for (const [url, assetId] of objectUrlToAssetId) {
      if (url && next.includes(url)) next = next.split(url).join(`${NOTE_ASSET_PREFIX}${assetId}`);
    }
    return next;
  }

  /** 获取当前富文本可编辑根节点 */
  function getEditableElement() {
    return refs.editorBody?.querySelector('[data-slate-editor]') || null;
  }

  /** 获取当前笔记正文的纯文本。查找只针对正文，不会搜索标题、标签或左侧列表。 */
  function getEditableText() {
    return getEditableElement()?.textContent || '';
  }

  function resetFindState() {
    findState = { query: '', currentIndex: -1, matchCount: 0 };
    if (refs.noteFindStatus) refs.noteFindStatus.textContent = '';
  }

  function updateFindStatus(text = '') {
    if (refs.noteFindStatus) refs.noteFindStatus.textContent = text;
  }

  function openFindReplace({ focusReplace = false } = {}) {
    if (!currentNote || !refs.noteFindReplace) return;
    refs.noteFindReplace.hidden = false;
    refs.noteFindInput?.focus();
    if (focusReplace) refs.noteReplaceInput?.focus();
  }

  function closeFindReplace() {
    if (!refs.noteFindReplace) return;
    refs.noteFindReplace.hidden = true;
    resetFindState();
  }

  /** 根据纯文本偏移选中一处匹配，避免依赖浏览器 window.find。 */
  function selectFindMatch(index) {
    const editable = getEditableElement();
    const matches = findOccurrences(getEditableText(), refs.noteFindInput?.value || '');
    if (!editable || !matches.length) {
      findState = { query: refs.noteFindInput?.value || '', currentIndex: -1, matchCount: 0 };
      updateFindStatus(refs.noteFindInput?.value ? '未找到' : '');
      return false;
    }
    const normalizedIndex = (index + matches.length) % matches.length;
    const match = matches[normalizedIndex];
    const start = getPointFromTextOffset(editable, match.start);
    const end = getPointFromTextOffset(editable, match.end);
    if (!start || !end) return false;
    try {
      editable.focus({ preventScroll: true });
      const selection = window.getSelection();
      selection.setBaseAndExtent(start.node, start.offset, end.node, end.offset);
      findState = {
        query: refs.noteFindInput?.value || '',
        currentIndex: normalizedIndex,
        matchCount: matches.length,
      };
      updateFindStatus(`第 ${normalizedIndex + 1} / ${matches.length} 处`);
      return true;
    } catch {
      return false;
    }
  }

  function findNextMatch(direction = 1) {
    const keyword = String(refs.noteFindInput?.value || '');
    if (!keyword) {
      resetFindState();
      return;
    }
    const matches = findOccurrences(getEditableText(), keyword);
    if (!matches.length) {
      findState = { query: keyword, currentIndex: -1, matchCount: 0 };
      updateFindStatus('未找到');
      return;
    }
    const sameQuery = findState.query === keyword && findState.matchCount === matches.length;
    const start = sameQuery ? findState.currentIndex + direction : direction > 0 ? 0 : matches.length - 1;
    selectFindMatch(start);
  }

  function replaceCurrentMatch() {
    const editable = getEditableElement();
    const keyword = String(refs.noteFindInput?.value || '');
    const replacement = String(refs.noteReplaceInput?.value || '');
    const selection = window.getSelection();
    if (!editable || !selection?.rangeCount || !keyword || !editable.contains(selection.anchorNode) || !editable.contains(selection.focusNode)) {
      updateFindStatus('请先查找一处内容');
      return;
    }
    const selectedText = selection.toString();
    if (selectedText.toLocaleLowerCase() !== keyword.toLocaleLowerCase()) {
      updateFindStatus('请先查找一处内容');
      return;
    }
    editable.focus({ preventScroll: true });
    let replaced = false;
    try {
      replaced = document.execCommand('insertText', false, replacement);
    } catch {
      replaced = false;
    }
    if (!replaced && richHandle?.editor) {
      try {
        // WebKit 某些版本不返回 execCommand 结果，wangEditor 的 API 是安全兜底。
        richHandle.editor.deleteFragment();
        richHandle.editor.insertText(replacement);
        replaced = true;
      } catch {
        replaced = false;
      }
    }
    if (!replaced) {
      updateFindStatus('替换失败，请重试');
      return;
    }
    setSaveStatus('正在输入…', 'typing');
    saveDebounced();
    window.setTimeout(() => findNextMatch(1), 0);
  }

  function replaceAllMatches() {
    if (!richHandle?.editor) return;
    const keyword = String(refs.noteFindInput?.value || '');
    if (!keyword) {
      updateFindStatus('请输入查找内容');
      return;
    }
    const replacement = String(refs.noteReplaceInput?.value || '');
    const result = replaceTextInHtml(richHandle.editor.getHtml(), keyword, replacement);
    if (!result.count) {
      updateFindStatus('未找到');
      return;
    }
    suppressEditorChange = true;
    try {
      richHandle.editor.setHtml(result.html || '<p><br></p>');
    } finally {
      window.setTimeout(() => {
        suppressEditorChange = false;
      }, 0);
    }
    setSaveStatus('正在输入…', 'typing');
    saveDebounced();
    findState = { query: keyword, currentIndex: -1, matchCount: 0 };
    updateFindStatus(`已替换 ${result.count} 处`);
  }

  /**
   * 计算编辑器内某个 DOM 选区端点的纯文本偏移
   * @param {HTMLElement} root 可编辑根节点
   * @param {Node} node 选区端点节点
   * @param {number} offset 选区端点偏移
   * @returns {number|null}
   */
  function getTextOffsetFromPoint(root, node, offset) {
    if (!root || !node) return null;
    try {
      if (node !== root && !root.contains(node)) return null;
      const range = document.createRange();
      range.selectNodeContents(root);
      range.setEnd(node, offset);
      return range.toString().length;
    } catch {
      return null;
    }
  }

  /**
   * 根据纯文本偏移还原 DOM 文本节点与节点内偏移
   * @param {HTMLElement} root 可编辑根节点
   * @param {number} offset 纯文本偏移
   * @returns {{ node: Text, offset: number }|null}
   */
  function getPointFromTextOffset(root, offset) {
    const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
    let remaining = Math.max(0, Number(offset) || 0);
    let fallback = null;
    while (walker.nextNode()) {
      const node = walker.currentNode;
      const length = node.nodeValue ? node.nodeValue.length : 0;
      if (length > 0) fallback = { node, offset: length };
      if (remaining <= length) return { node, offset: Math.max(0, remaining) };
      remaining -= length;
    }
    return fallback;
  }

  /** 同步捕获当前编辑器内的光标/选区（仅当焦点位于笔记正文中） */
  function captureSelectionState() {
    if (!rootEl || !currentNote || !richHandle?.editor) return null;
    const editable = getEditableElement();
    if (!editable) return null;
    const selection = window.getSelection();
    if (!selection || !selection.rangeCount || !selection.anchorNode || !selection.focusNode) return null;
    if (!editable.contains(selection.anchorNode) || !editable.contains(selection.focusNode)) return null;
    const anchor = getTextOffsetFromPoint(editable, selection.anchorNode, selection.anchorOffset);
    const focus = getTextOffsetFromPoint(editable, selection.focusNode, selection.focusOffset);
    if (anchor === null || focus === null) return null;
    return { noteId: currentNote.id, anchor, focus };
  }

  /** 将当前光标/选区按当前笔记 ID 写入本地记忆 */
  function persistCurrentSelection() {
    const state = captureSelectionState();
    if (state) saveNoteSelection(state.noteId, state.anchor, state.focus);
    return state;
  }

  /** 取消待执行的选区持久化（避免切换笔记后写入旧偏移） */
  function cancelScheduledSelectionPersist() {
    if (selectionSaveTimer) {
      clearTimeout(selectionSaveTimer);
      selectionSaveTimer = 0;
    }
  }

  /** 选区变化时延迟保存，避免拖动/连续输入时频繁写入 */
  function scheduleSelectionPersist() {
    if (restoringSelection || !rootEl || !currentNote) return;
    cancelScheduledSelectionPersist();
    selectionSaveTimer = window.setTimeout(() => {
      selectionSaveTimer = 0;
      persistCurrentSelection();
    }, 120);
  }

  /**
   * 恢复指定笔记中记忆的光标/选区
   * @param {{ noteId: string, anchor: number|null, focus: number|null }} state 记忆状态
   * @returns {boolean}
   */
  function restoreNoteSelection(state) {
    if (!rootEl || !richHandle?.editor || !currentNote || !state || state.noteId !== currentNote.id) return false;
    if (!Number.isInteger(state.anchor) || !Number.isInteger(state.focus)) return false;
    const editable = getEditableElement();
    if (!editable) return false;
    const anchorPoint = getPointFromTextOffset(editable, state.anchor);
    const focusPoint = getPointFromTextOffset(editable, state.focus);
    if (!anchorPoint || !focusPoint) return false;
    restoringSelection = true;
    try {
      editable.focus({ preventScroll: true });
      const selection = window.getSelection();
      selection.setBaseAndExtent(anchorPoint.node, anchorPoint.offset, focusPoint.node, focusPoint.offset);
      return true;
    } catch (error) {
      console.warn('[hello] 恢复笔记光标失败:', error);
      return false;
    } finally {
      // 等选区同步事件稳定后再恢复自动保存，避免刚恢复的选区被中间状态覆盖
      setTimeout(() => {
        restoringSelection = false;
      }, 80);
    }
  }

  /**
   * 上传图片回调：Blob 存入 SQLite BLOB，编辑器内使用临时 object URL
   * @param {File} file 图片文件
   */
  async function handleImageUpload(file) {
    if (!currentNote?.id) throw new Error('未打开笔记');
    try {
      const image = await repo.saveNoteImage(currentNote.id, file, { name: file?.name || '', mime: file?.type || '' });
      const url = URL.createObjectURL(file);
      activeObjectUrls.push(url);
      objectUrlToAssetId.set(url, image.id);
      return { url, alt: file?.name || 'image' };
    } catch (error) {
      console.error('[hello] 图片保存失败:', error);
      showToast('图片保存失败，请重试', 'error');
      throw error;
    }
  }

  /** 复制编辑器当前选区，避免异步上传图片期间选区被重置 */
  function cloneEditorSelection(editor) {
    if (!editor?.selection) return null;
    try {
      return JSON.parse(JSON.stringify(editor.selection));
    } catch {
      return null;
    }
  }

  /** 将选中的本地图片保存为 Blob 并插入编辑器当前光标位置 */
  async function insertNoteImage(file) {
    if (!file || !currentNote || !richHandle?.editor) return;
    const editor = richHandle.editor;
    // 优先使用点击插入图片按钮时记录的光标位置；直接投递文件时退回到当前选区
    const savedSelection = pendingImageSelection || cloneEditorSelection(editor);
    pendingImageSelection = null;
    try {
      const uploaded = await handleImageUpload(file);
      if (!rootEl || destroyed || !richHandle?.editor || richHandle.editor !== editor) return;
      // 不能调用 focus(true)（会把光标移到文末），先还原选区再插入图片
      editor.focus();
      if (savedSelection) editor.select(savedSelection);
      editor.insertNode({
        type: 'image',
        src: uploaded.url,
        alt: uploaded.alt || 'image',
        href: '',
        style: {},
        children: [{ text: '' }],
      });
      setSaveStatus('正在输入…', 'typing');
      saveDebounced();
    } catch (error) {
      console.error('[hello] 插入图片失败:', error);
      showToast('插入图片失败，请重试', 'error');
    }
  }

  /** 渲染目录列表 */
  function renderDirectoryList() {
    if (!refs.noteDirectories) return;
    const counts = new Map();
    let uncategorizedCount = 0;
    for (const note of notes) {
      const category = String(note.category || '').trim();
      if (!category) uncategorizedCount += 1;
      else counts.set(category, (counts.get(category) || 0) + 1);
    }
    if (directoryFilter !== 'all' && directoryFilter !== '' && !directories.includes(directoryFilter)) {
      directoryFilter = 'all';
    }
    const rows = [
      `<div class="directory-row${directoryFilter === 'all' ? ' is-active' : ''}">
        <button class="directory-item" type="button" data-action="filter-category" data-category="all" title="全部笔记">
          ${FOLDER_ICON}<span class="directory-name">全部笔记</span><span class="directory-count">${notes.length}</span>
        </button>
      </div>`,
      ...directories.map((name) => {
        const count = counts.get(name) || 0;
        return `<div class="directory-row${directoryFilter === name ? ' is-active' : ''}">
          <button class="directory-item" type="button" data-action="filter-category" data-category="${escapeHtml(name)}" title="${escapeHtml(name)}">
            ${FOLDER_ICON}<span class="directory-name">${escapeHtml(name)}</span><span class="directory-count">${count}</span>
          </button>
          <button class="directory-delete" type="button" data-action="delete-directory" data-category="${escapeHtml(name)}" title="删除目录「${escapeHtml(name)}」" aria-label="删除目录 ${escapeHtml(name)}">${ICONS.trash}</button>
        </div>`;
      }),
    ];
    if (uncategorizedCount > 0 || directoryFilter === '') {
      rows.push(`<div class="directory-row${directoryFilter === '' ? ' is-active' : ''}">
        <button class="directory-item" type="button" data-action="filter-category" data-category="" title="未分类">
          ${FOLDER_ICON}<span class="directory-name">未分类</span><span class="directory-count">${uncategorizedCount}</span>
        </button>
      </div>`);
    }
    refs.noteDirectories.innerHTML = rows.join('');
  }

  /** 渲染编辑区中的目录下拉选项 */
  function renderDirectoryOptions() {
    if (!refs.noteCategory) return;
    const current = String(currentNote?.category || '').trim();
    const names = [...directories];
    if (current && !names.includes(current)) names.unshift(current);
    const button = refs.noteCategory;
    button.value = current;
    button.textContent = current || '未分类';
    button.title = button.textContent;
    if (!refs.categoryList.hidden) return;
    refs.categoryList.innerHTML = ['', ...names].map((name, i) =>
      `<div role="option" id="dir-option-${i}" data-action="choose-category" data-value="${escapeHtml(name)}"
        aria-selected="${name === current}">${escapeHtml(name || '未分类')}</div>`
    ).join('');
  }

  function closeCategory() {
    refs.categoryList.hidden = true;
    refs.noteCategory.setAttribute('aria-expanded', 'false');
    refs.noteCategory.removeAttribute('aria-activedescendant');
  }

  function highlightCategory(option) {
    refs.categoryList.querySelector('.active')?.classList.remove('active');
    option.classList.add('active');
    refs.noteCategory.setAttribute('aria-activedescendant', option.id);
    option.scrollIntoView({ block: 'nearest' });
  }

  function openCategory() {
    renderDirectoryOptions();
    refs.categoryList.hidden = false;
    refs.noteCategory.focus();
    refs.noteCategory.setAttribute('aria-expanded', 'true');
    highlightCategory(refs.categoryList.querySelector('[aria-selected="true"]'));
  }

  function chooseCategory(option) {
    closeCategory();
    refs.noteCategory.focus();
    if (!currentNote || refs.noteCategory.value === option.dataset.value) return;
    refs.noteCategory.value = option.dataset.value;
    refs.noteCategory.dispatchEvent(new Event('change', { bubbles: true }));
    renderDirectoryOptions();
    saveDebounced.flush();
  }

  /** 获取当前要展示的笔记摘要列表 */
  function getVisibleNotes() {
    if (query.trim() && searchResults !== null) return searchResults;
    return filterNotes(notes, { query: '', category: directoryFilter });
  }

  /** 渲染笔记列表 */
  function renderNoteList() {
    if (!refs.notesList) return;
    const filtered = getVisibleNotes();
    if (filtered.length === 0) {
      let emptyText = '还没有笔记，点击「新建笔记」开始记录。';
      if (notes.length > 0 && query.trim()) emptyText = '没有匹配的笔记，换个关键词或目录试试。';
      else if (notes.length > 0 && directoryFilter !== 'all') {
        emptyText = `「${directoryFilter || '未分类'}」中还没有笔记，点击「新建笔记」开始记录。`;
      }
      refs.notesList.innerHTML = `<div class="notes-empty-list">${escapeHtml(emptyText)}</div>`;
      return;
    }
    refs.notesList.innerHTML = filtered
      .map((note) => {
        const tags = Array.isArray(note.tags) ? note.tags : [];
        const visibleTags = tags
          .slice(0, 2)
          .map((tag) => `<span class="note-tag">#${escapeHtml(tag)}</span>`)
          .join('');
        const moreTags = tags.length > 2 ? `<span class="note-tag note-tag-more">+${tags.length - 2}</span>` : '';
        const snippet = note.summary || getNoteSnippet(note.content || '', 72) || '暂无正文内容';
        return `<button class="note-card${currentNote?.id === note.id ? ' is-active' : ''}" type="button" data-action="select-note" data-id="${escapeHtml(note.id)}">
          <div class="note-card-title">${escapeHtml(getDisplayTitle(note))}</div>
          <div class="note-card-snippet">${escapeHtml(snippet)}</div>
          <div class="note-card-meta">
            ${note.category ? `<span class="note-category-chip">${escapeHtml(note.category)}</span>` : ''}
            ${visibleTags}${moreTags}
            <span class="note-time">${escapeHtml(relativeTime(note.updatedAt))}</span>
          </div>
        </button>`;
      })
      .join('');
  }

  /** 使用纯文本索引异步刷新搜索结果 */
  async function refreshSearchResults() {
    const keyword = query.trim();
    if (!keyword) {
      searchResults = null;
      renderNoteList();
      return;
    }
    const token = ++searchToken;
    try {
      const results = await repo.searchNoteSummaries({ query: keyword, category: directoryFilter });
      if (token !== searchToken || destroyed || !rootEl) return;
      searchResults = results;
      renderNoteList();
    } catch (error) {
      console.error('[hello] 搜索笔记失败:', error);
      if (token !== searchToken || destroyed || !rootEl) return;
      searchResults = [];
      renderNoteList();
    }
  }

  /** 笔记变化后刷新列表（搜索中走索引查询，否则本地按目录过滤） */
  async function refreshNoteListAfterMutation() {
    if (query.trim()) await refreshSearchResults();
    else renderNoteList();
  }

  /** 显示编辑区 */
  function showEditorPane() {
    if (refs.noteEmpty) refs.noteEmpty.hidden = true;
    if (refs.noteEditorWrap) refs.noteEditorWrap.hidden = false;
  }

  /** 隐藏编辑区并显示空状态 */
  function hideEditorPane() {
    if (refs.noteEmpty) refs.noteEmpty.hidden = false;
    if (refs.noteEditorWrap) refs.noteEditorWrap.hidden = true;
  }

  function renderTags() {
    if (!currentNote) return;
    const active = new Set(currentNote.tags.map(tag => tag.toLowerCase()));
    const options = parseTags([...tagOptions, ...currentNote.tags], Infinity);
    refs.noteTags.innerHTML = options.map(tag =>
      `<button type="button" class="tag-choice" data-action="toggle-tag" data-tag="${escapeHtml(tag)}"
        aria-pressed="${active.has(tag.toLowerCase())}">${escapeHtml(tag)}</button>`
    ).join('') || '<button type="button" class="tag-choice" data-action="manage-tags">＋ 设置标签</button>';
  }

  /** 将笔记字段填充到表单 */
  function populateNoteFields(note) {
    closeCategory();
    if (refs.noteTitle) refs.noteTitle.value = note.title || '';
    renderDirectoryOptions();
    if (refs.noteCategory) refs.noteCategory.value = String(note.category || '').trim();
    currentNote.tags = parseTags(note.tags, Infinity);
    renderTags();
    if (note.updatedAt) setSaveStatus(`已保存 ${formatTime(note.updatedAt)}`, 'saved');
    else setSaveStatus('自动保存', 'saved');
  }

  /** 设置富文本编辑器内容（期间不触发自动保存） */
  function setEditorHtml(html) {
    if (!richHandle?.editor) return;
    const target = html || '<p><br></p>';
    suppressEditorChange = true;
    try {
      // 避免对同一内容重复 setHtml（特别是空内容与外部输入框聚焦时）触发 Slate 归一化异常
      let current = '';
      try {
        current = richHandle.editor.getHtml();
      } catch {
        current = '';
      }
      if (current !== target) richHandle.editor.setHtml(target);
    } catch (error) {
      console.warn('[hello] 设置编辑器内容失败:', error);
    }
    setTimeout(() => {
      suppressEditorChange = false;
    }, 0);
  }

  /** 清空编辑器内容 */
  function clearEditorContent() {
    if (!richHandle?.editor) return;
    suppressEditorChange = true;
    try {
      richHandle.editor.setHtml('<p><br></p>');
    } catch {
      // 忽略
    }
    setTimeout(() => {
      suppressEditorChange = false;
    }, 0);
  }

  /** 编辑器内容变化回调 */
  function handleEditorChange() {
    if (suppressEditorChange || destroyed || !currentNote) return;
    setSaveStatus('正在输入…', 'typing');
    saveDebounced();
  }

  /** 按需加载并初始化富文本编辑器 */
  async function ensureEditorLoaded(note, hydratedHtml = '') {
    if (!rootEl) return;
    if (richHandle) {
      editorNoteId = note.id;
      setEditorHtml(hydratedHtml || '<p><br></p>');
      return;
    }
    if (!editorInitPromise) {
      refs.editorBody.innerHTML = '<div class="editor-state">富文本编辑器加载中…</div>';
      suppressEditorChange = true;
      const token = ++editorToken;
      const initHtml = hydratedHtml || '';
      editorInitPromise = (async () => {
        try {
          const created = await createRichEditor({
            toolbarEl: refs.editorToolbar,
            editorEl: refs.editorBody,
            html: initHtml,
            placeholder: '开始记录你的想法…',
            onChange: handleEditorChange,
            uploadImage: handleImageUpload,
          });
          if (destroyed || !rootEl || token !== editorToken) {
            created.destroy();
            return null;
          }
          richHandle = created;
          editorNoteId = currentNote?.id || note.id;
          return created;
        } catch (error) {
          console.error('[hello] 打开富文本编辑器失败:', error);
          if (rootEl && refs.editorBody) {
            refs.editorBody.innerHTML = '<div class="editor-state editor-state-error">编辑器加载失败，请刷新页面重试。</div>';
          }
          return null;
        } finally {
          editorInitPromise = null;
          setTimeout(() => {
            suppressEditorChange = false;
          }, 0);
        }
      })();
    }
    await editorInitPromise;
    if (!rootEl || destroyed || !richHandle || !currentNote) return;
    // 首次创建编辑器时已使用 initHtml 初始化内容；只有加载期间切到了其他笔记时才需要重设
    if (editorNoteId !== currentNote.id) {
      editorNoteId = currentNote.id;
      setEditorHtml(activeEditorHtml);
    }
  }

  /** 保存当前笔记（正文写入 notes，摘要与纯文本索引写入 noteIndex） */
  async function persistCurrentNote() {
    if (!currentNote || !rootEl) return true;
    const id = currentNote.id;
    const content =
      richHandle?.editor && editorNoteId === id
        ? dehydrateNoteHtml(richHandle.editor.getHtml())
        : currentNote.content || '';
    const draft = {
      ...currentNote,
      title: refs.noteTitle?.value ?? currentNote.title,
      category: String(refs.noteCategory?.value ?? currentNote.category ?? '').trim(),
      tags: [...currentNote.tags],
      content,
    };
    setSaveStatus('正在保存…', 'saving');
    try {
      const saved = await repo.saveNote(draft, currentNote.updatedAt);
      // 仅保留正文仍引用的图片 Blob，清理撤销/删除后的孤儿图片
      try {
        await repo.pruneNoteImages(id, extractNoteAssetIds(saved.content));
      } catch (error) {
        console.warn('[hello] 清理未引用图片失败:', error);
      }
      const summary = {
        id: saved.id,
        title: saved.title || '',
        category: saved.category || '',
        tags: Array.isArray(saved.tags) ? saved.tags : [],
        createdAt: saved.createdAt || '',
        updatedAt: saved.updatedAt || '',
        summary: saved.summary ?? getNoteSnippet(saved.content, 90),
      };
      const index = notes.findIndex((note) => note.id === id);
      if (index >= 0) notes[index] = summary;
      else notes.unshift(summary);
      if (!rootEl) return true;
      if (currentNote?.id === id) {
        currentNote = { ...currentNote, ...saved, tags: currentNote.tags };
        setSaveStatus(`已保存 ${formatTime(saved.updatedAt)}`, 'saved');
      }
      renderDirectoryList();
      renderDirectoryOptions();
      await refreshNoteListAfterMutation();
      return true;
    } catch (error) {
      console.error('[hello] 保存笔记失败:', error);
      if (rootEl && currentNote?.id === id) {
        setSaveStatus(
          error?.message === 'NOTE_CONFLICT' ? '数据已被其他页面修改，请先刷新' : '保存失败，请重试',
          'error',
        );
      }
      return false;
    }
  }

  /** 选择一条笔记（按需读取完整正文与图片 Blob） */
  async function selectNote(id) {
    if (!rootEl) return;
    const target = notes.find((note) => note.id === id);
    if (!target) return;
    if (currentNote?.id === id) return;

    // 先记住上一条笔记的光标/选区，再同步触发未保存内容落盘
    persistCurrentSelection();
    cancelScheduledSelectionPersist();
    const flushed = await flushPendingChanges();
    if (!flushed) return;
    saveDebounced.cancel();

    let full = null;
    try {
      full = await repo.getNote(id);
    } catch (error) {
      console.error('[hello] 读取笔记失败:', error);
      showToast('读取笔记失败，请重试', 'error');
      return;
    }
    if (!rootEl) return;
    if (!full) {
      notes = notes.filter((note) => note.id !== id);
      renderDirectoryList();
      renderNoteList();
      showToast('笔记不存在或已被删除', 'error');
      return;
    }

    releaseNoteImageUrls();
    pendingImageSelection = null;
    closeFindReplace();
    activeEditorHtml = await hydrateNoteContent(full.content || '');
    if (!rootEl) {
      releaseNoteImageUrls();
      return;
    }
    currentNote = { ...full };
    markLastNoteId(currentNote.id);
    showEditorPane();
    populateNoteFields(currentNote);
    renderNoteList();
    // 读取该笔记自己的光标记忆，恢复期间暂停选区自动保存
    const savedSelection = getNoteSelection(id);
    if (savedSelection) restoringSelection = true;
    await ensureEditorLoaded(currentNote, activeEditorHtml);
    if (!rootEl || destroyed || currentNote?.id !== id) {
      restoringSelection = false;
      return;
    }
    // 等 wangEditor 完成内容更新后再恢复光标/选区，避免被 Slate 重置
    if (savedSelection) {
      window.setTimeout(() => {
        if (!rootEl || destroyed || currentNote?.id !== id) {
          restoringSelection = false;
          return;
        }
        const restored = restoreNoteSelection({
          noteId: id,
          anchor: savedSelection.anchor,
          focus: savedSelection.focus,
        });
        if (!restored) restoringSelection = false;
      }, 60);
    } else {
      restoringSelection = false;
    }
  }

  /** 新建笔记 */
  async function createNewNote() {
    if (!rootEl) return;
    persistCurrentSelection();
    cancelScheduledSelectionPersist();
    const flushed = await flushPendingChanges();
    if (!flushed) return;
    saveDebounced.cancel();
    const initialCategory = directoryFilter !== 'all' && directoryFilter !== '' ? directoryFilter : '';
    try {
      const created = await repo.createNote({ category: initialCategory });
      if (!rootEl) return;
      notes.unshift({
        id: created.id,
        title: created.title || '',
        category: created.category || '',
        tags: Array.isArray(created.tags) ? created.tags : [],
        createdAt: created.createdAt || '',
        updatedAt: created.updatedAt || '',
        summary: created.summary || '',
      });
      currentNote = { ...created };
      markLastNoteId(currentNote.id);
      activeEditorHtml = '';
      pendingImageSelection = null;
      resetFindState();
      releaseNoteImageUrls();
      query = '';
      if (refs.noteSearch) refs.noteSearch.value = '';
      searchResults = null;
      renderDirectoryList();
      renderDirectoryOptions();
      renderNoteList();
      showEditorPane();
      populateNoteFields(currentNote);
      setSaveStatus('已创建', 'saved');
      refs.noteTitle?.focus();
      await ensureEditorLoaded(currentNote, '');
      if (rootEl) refs.noteTitle?.focus();
      showToast('已新建笔记');
    } catch (error) {
      console.error('[hello] 新建笔记失败:', error);
      showToast('新建笔记失败，请重试', 'error');
    }
  }

  /** 删除当前笔记（含图片资源） */
  async function deleteCurrentNote() {
    if (!currentNote || !rootEl) return;
    const id = currentNote.id;
    const title = getDisplayTitle(currentNote);
    const confirmed = await confirmDialog({
      title: '删除笔记',
      message: `确定删除「${title}」吗？删除后无法恢复。`,
      confirmText: '删除',
      cancelText: '取消',
      danger: true,
    });
    if (!confirmed || !rootEl || !currentNote || currentNote.id !== id) return;

    cancelScheduledSelectionPersist();
    const flushed = await flushPendingChanges();
    if (!flushed) return;
    saveDebounced.cancel();
    try {
      await repo.deleteNote(id);
      removeNoteSelection(id);
      if (!rootEl) return;
      notes = notes.filter((note) => note.id !== id);
      currentNote = null;
      activeEditorHtml = '';
      pendingImageSelection = null;
      hideEditorPane();
      clearEditorContent();
      releaseNoteImageUrls();
      renderDirectoryList();
      renderDirectoryOptions();
      await refreshNoteListAfterMutation();
      const next = getVisibleNotes()[0];
      if (next) await selectNote(next.id);
      showToast('笔记已删除');
    } catch (error) {
      console.error('[hello] 删除笔记失败:', error);
      showToast('删除笔记失败，请重试', 'error');
    }
  }

  /** 打开新建目录输入框 */
  function openDirectoryCreate() {
    if (!refs.directoryCreate) return;
    refs.directoryCreate.hidden = false;
    if (refs.directoryNameInput) {
      refs.directoryNameInput.value = '';
      refs.directoryNameInput.focus();
    }
  }

  /** 关闭新建目录输入框 */
  function closeDirectoryCreate() {
    if (!refs.directoryCreate) return;
    refs.directoryCreate.hidden = true;
    if (refs.directoryNameInput) refs.directoryNameInput.value = '';
  }

  /** 确认创建目录 */
  async function confirmCreateDirectory() {
    if (!rootEl) return;
    const name = refs.directoryNameInput?.value ?? '';
    try {
      const created = await repo.createNoteDirectory(name);
      directories = await repo.listNoteDirectories();
      closeDirectoryCreate();
      query = '';
      if (refs.noteSearch) refs.noteSearch.value = '';
      searchResults = null;
      directoryFilter = created;
      renderDirectoryList();
      renderDirectoryOptions();
      renderNoteList();
      showToast(`已创建目录「${created}」`);
    } catch (error) {
      if (error?.message === 'DUPLICATE_DIRECTORY') showToast('同名目录已存在', 'error');
      else showToast(error?.message || '创建目录失败，请重试', 'error');
      refs.directoryNameInput?.focus();
    }
  }

  /** 删除目录（二次确认，目录内笔记移至未分类） */
  async function deleteDirectory(name) {
    if (!rootEl) return;
    const directoryName = String(name || '').trim();
    if (!directoryName) return;
    const count = notes.filter((note) => String(note.category || '').trim() === directoryName).length;
    const confirmed = await confirmDialog({
      title: '删除目录',
      message:
        count > 0
          ? `确定删除目录「${directoryName}」吗？目录内的 ${count} 条笔记将移至「未分类」，不会删除笔记。`
          : `确定删除目录「${directoryName}」吗？删除后无法恢复。`,
      confirmText: '删除目录',
      cancelText: '取消',
      danger: true,
    });
    if (!confirmed || !rootEl) return;

    const flushed = await flushPendingChanges();
    if (!flushed) return;
    saveDebounced.cancel();
    try {
      const result = await repo.deleteNoteDirectory(directoryName);
      directories = await repo.listNoteDirectories();
      notes = await repo.listNoteSummaries();
      if (directoryFilter === directoryName) directoryFilter = 'all';
      if (!rootEl) return;
      if (currentNote && String(currentNote.category || '').trim() === directoryName) {
        currentNote = { ...currentNote, category: '' };
        renderDirectoryOptions();
      }
      renderDirectoryList();
      renderDirectoryOptions();
      await refreshNoteListAfterMutation();
      showToast(
        result.moved > 0 ? `目录已删除，${result.moved} 条笔记已移至「未分类」` : '目录已删除',
      );
    } catch (error) {
      console.error('[hello] 删除目录失败:', error);
      showToast('删除目录失败，请重试', 'error');
    }
  }

  /** 点击事件 */
  async function handleClick(event) {
    const actionEl = event.target.closest('[data-action]');
    if (!actionEl || !rootEl?.contains(actionEl)) return;
    const action = actionEl.dataset.action;

    if (action === 'manage-tags') {
      document.getElementById('settingsBtn')?.click();
      return;
    }
    if (action === 'toggle-tag' && currentNote) {
      const tag = actionEl.dataset.tag;
      const selected = actionEl.getAttribute('aria-pressed') === 'true';
      currentNote.tags = selected
        ? currentNote.tags.filter(item => item.toLowerCase() !== tag.toLowerCase())
        : [...currentNote.tags, tag];
      actionEl.setAttribute('aria-pressed', String(!selected));
      setSaveStatus('正在输入…', 'typing');
      saveDebounced();
      return;
    }

    if (action === 'toggle-category') {
      if (refs.categoryList.hidden) openCategory();
      else closeCategory();
      return;
    }
    if (action === 'choose-category') {
      chooseCategory(actionEl);
      return;
    }

    if (action === 'new-note') {
      await createNewNote();
      return;
    }
    if (action === 'select-note') {
      await selectNote(actionEl.dataset.id || '');
      return;
    }
    if (action === 'filter-category') {
      directoryFilter = actionEl.dataset.category ?? 'all';
      renderDirectoryList();
      await refreshNoteListAfterMutation();
      return;
    }
    if (action === 'delete-note') {
      await deleteCurrentNote();
      return;
    }
    if (action === 'insert-image') {
      if (!currentNote || !richHandle?.editor) {
        showToast('请先打开或新建一条笔记', 'error');
        return;
      }
      // 点击按钮会让编辑器失焦，先记录光标位置，等选完图片后原位插入
      pendingImageSelection = cloneEditorSelection(richHandle.editor);
      if (refs.noteImageInput) {
        refs.noteImageInput.value = '';
        refs.noteImageInput.click();
      }
      return;
    }
    if (action === 'find-replace') {
      openFindReplace();
      return;
    }
    if (action === 'close-find') {
      closeFindReplace();
      return;
    }
    if (action === 'find-prev') {
      findNextMatch(-1);
      return;
    }
    if (action === 'find-next') {
      findNextMatch(1);
      return;
    }
    if (action === 'replace-one') {
      replaceCurrentMatch();
      return;
    }
    if (action === 'replace-all') {
      replaceAllMatches();
      return;
    }
    if (action === 'new-directory') {
      openDirectoryCreate();
      return;
    }
    if (action === 'confirm-directory') {
      await confirmCreateDirectory();
      return;
    }
    if (action === 'cancel-directory') {
      closeDirectoryCreate();
      return;
    }
    if (action === 'delete-directory') {
      await deleteDirectory(actionEl.dataset.category || '');
    }
  }

  /** 输入事件 */
  function handleInput(event) {
    const target = event.target;
    if (target.id === 'noteSearch') {
      query = target.value;
      void refreshSearchResults();
      return;
    }
    if (target.id === 'noteFindInput') {
      const keyword = String(target.value || '');
      if (!keyword) {
        resetFindState();
        return;
      }
      // 输入过程中只更新计数，不抢回编辑器焦点；按 Enter/上下按钮时才选中正文匹配。
      const matchCount = findOccurrences(getEditableText(), keyword).length;
      findState = { query: keyword, currentIndex: -1, matchCount };
      updateFindStatus(matchCount ? `共 ${matchCount} 处` : '未找到');
      return;
    }
    if (!currentNote) return;
    if (target.id === 'noteTitle') {
      currentNote.title = target.value;
    } else if (target.id === 'noteCategory') {
      currentNote.category = target.value.trim();
    } else {
      return;
    }
    setSaveStatus('正在输入…', 'typing');
    saveDebounced();
  }

  /** 表单 change 事件：目录下拉框与图片选择 */
  async function handleChange(event) {
    if (event.target.id === 'noteCategory') {
      handleInput(event);
      return;
    }
    if (event.target.id === 'noteImageInput') {
      const file = event.target.files?.[0];
      event.target.value = '';
      if (file) await insertNoteImage(file);
    }
  }

  /** 键盘事件：查找/替换快捷键、新建目录输入框 Enter 确认 / Esc 取消 */
  function handleKeydown(event) {
    if (event.target === refs.noteCategory) {
      const list = refs.categoryList;
      const active = list.querySelector('.active');
      if (['ArrowDown', 'ArrowUp', 'Home', 'End'].includes(event.key)) {
        event.preventDefault();
        if (list.hidden) openCategory();
        else if (event.key === 'Home') highlightCategory(list.firstElementChild);
        else if (event.key === 'End') highlightCategory(list.lastElementChild);
        else if (event.key === 'ArrowDown') highlightCategory(active.nextElementSibling || list.firstElementChild);
        else highlightCategory(active.previousElementSibling || list.lastElementChild);
        return;
      }
      if (!list.hidden && ['Escape', 'Enter', ' '].includes(event.key)) {
        event.preventDefault();
        if (event.key === 'Escape') closeCategory();
        else chooseCategory(active);
        return;
      }
    }
    const commandKey = event.metaKey || event.ctrlKey;
    if (commandKey && event.key.toLowerCase() === 'f') {
      event.preventDefault();
      openFindReplace();
      return;
    }
    if (commandKey && event.key.toLowerCase() === 'h') {
      event.preventDefault();
      openFindReplace({ focusReplace: true });
      return;
    }
    if (event.key === 'Escape' && !refs.noteFindReplace?.hidden) {
      event.preventDefault();
      closeFindReplace();
      return;
    }
    if (event.target.id === 'noteFindInput' && event.key === 'Enter') {
      event.preventDefault();
      findNextMatch(event.shiftKey ? -1 : 1);
      return;
    }
    if (event.target.id === 'noteReplaceInput' && event.key === 'Enter') {
      event.preventDefault();
      replaceCurrentMatch();
      return;
    }
    if (event.target.id !== 'directoryNameInput') return;
    if (event.key === 'Enter') {
      event.preventDefault();
      void confirmCreateDirectory();
    } else if (event.key === 'Escape') {
      event.preventDefault();
      closeDirectoryCreate();
    }
  }

  /** 失焦立即保存 */
  function handleFocusOut(event) {
    if (event.target === refs.noteCategory) closeCategory();
    if (event.target?.closest?.('.editor-shell')) {
      cancelScheduledSelectionPersist();
      persistCurrentSelection();
    }
    const id = event.target.id;
    if (id === 'noteTitle' || id === 'noteCategory') {
      saveDebounced.flush();
    }
  }

  /** 渲染骨架 */
  function renderShell() {
    rootEl = document.createElement('div');
    rootEl.className = 'notes-view';
    rootEl.innerHTML = `
      <section class="page-head">
        <div>
          <h1 class="page-title">工作笔记</h1>
          <p class="page-subtitle">把想法、方案与复盘沉淀下来。</p>
        </div>
        <button class="btn primary btn-sm" type="button" data-action="new-note">${ICONS.plus}<span>新建笔记</span></button>
      </section>

      <div class="notes-layout">
        <aside class="panel notes-sidebar">
          <div class="search-box">
            ${ICONS.search}
            <input id="noteSearch" type="text" placeholder="搜索标题、内容或标签…" autocomplete="off" aria-label="搜索笔记">
          </div>
          <div class="notes-dirs">
            <div class="notes-dirs-head">
              <span class="notes-dirs-title">目录</span>
              <button class="dir-add-btn" type="button" data-action="new-directory" title="新建目录" aria-label="新建目录">${ICONS.plus}<span>新建</span></button>
            </div>
            <div class="directory-list" id="noteDirectories" role="navigation" aria-label="笔记目录"></div>
            <div class="directory-create" id="directoryCreate" hidden>
              <input id="directoryNameInput" type="text" maxlength="30" placeholder="输入目录名称…" autocomplete="off" aria-label="目录名称">
              <button class="dir-create-confirm" type="button" data-action="confirm-directory">确定</button>
              <button class="dir-create-cancel" type="button" data-action="cancel-directory">取消</button>
            </div>
          </div>
          <div class="notes-list" id="notesList"></div>
        </aside>

        <section class="panel note-editor-pane">
          <div class="note-empty" id="noteEmpty">
            <div class="note-empty-icon">${ICONS.notes}</div>
            <div class="note-empty-title">选择或新建一条笔记</div>
            <div class="note-empty-text">支持图片、表格、代码块与列表，内容仅保存在本机。</div>
          </div>

          <div class="note-editor" id="noteEditorWrap" hidden>
            <input class="note-title-input" id="noteTitle" type="text" placeholder="无标题笔记" maxlength="120" autocomplete="off" aria-label="笔记标题">
            <div class="note-meta-row">
              <div class="note-meta-field category-picker">
                <span id="categoryLabel">目录</span>
                <button type="button" id="noteCategory" data-action="toggle-category" role="combobox"
                  aria-labelledby="categoryLabel" aria-expanded="false" aria-controls="categoryList"></button>
                <div id="categoryList" role="listbox" aria-labelledby="categoryLabel" hidden></div>
              </div>
              <div class="note-meta-field note-meta-tags">
                <span id="tagsLabel">标签</span>
                <div id="noteTags" class="tag-choices" role="group" aria-labelledby="tagsLabel"></div>
              </div>
              <div class="note-meta-right">
                <span class="save-status" id="noteSaveStatus" data-state="saved"></span>
                <button class="icon-btn" type="button" data-action="find-replace" title="查找与替换（⌘F / ⌘H）" aria-label="查找与替换">${ICONS.search}</button>
                <button class="icon-btn" type="button" data-action="insert-image" title="插入图片" aria-label="插入图片">${IMAGE_ICON}</button>
                <button class="icon-btn icon-btn-danger" type="button" data-action="delete-note" title="删除笔记" aria-label="删除笔记">${ICONS.trash}</button>
              </div>
            </div>
            <div class="note-find-replace" id="noteFindReplace" hidden>
              <label class="find-replace-field">
                <span>查找</span>
                <input id="noteFindInput" type="search" placeholder="查找正文…" autocomplete="off" aria-label="查找正文">
              </label>
              <label class="find-replace-field">
                <span>替换</span>
                <input id="noteReplaceInput" type="text" placeholder="替换为…" autocomplete="off" aria-label="替换为">
              </label>
              <div class="find-replace-actions">
                <button class="btn ghost btn-sm" type="button" data-action="find-prev" title="上一个（Shift+Enter）">上一个</button>
                <button class="btn ghost btn-sm" type="button" data-action="find-next" title="下一个（Enter）">下一个</button>
                <button class="btn ghost btn-sm" type="button" data-action="replace-one">替换</button>
                <button class="btn ghost btn-sm" type="button" data-action="replace-all">全部替换</button>
                <span class="find-replace-status" id="noteFindStatus" aria-live="polite"></span>
                <button class="icon-btn icon-btn-sm" type="button" data-action="close-find" title="关闭查找" aria-label="关闭查找">×</button>
              </div>
            </div>
            <input id="noteImageInput" type="file" accept="image/*" hidden>
            <div class="editor-shell">
              <div class="editor-toolbar" id="noteEditorToolbar" role="toolbar" aria-label="文本格式工具栏" hidden></div>
              <div class="editor-body" id="noteEditorBody"></div>
            </div>
          </div>
        </section>
      </div>`;

    refs = {
      noteSearch: rootEl.querySelector('#noteSearch'),
      noteDirectories: rootEl.querySelector('#noteDirectories'),
      directoryCreate: rootEl.querySelector('#directoryCreate'),
      directoryNameInput: rootEl.querySelector('#directoryNameInput'),
      notesList: rootEl.querySelector('#notesList'),
      noteEmpty: rootEl.querySelector('#noteEmpty'),
      noteEditorWrap: rootEl.querySelector('#noteEditorWrap'),
      noteTitle: rootEl.querySelector('#noteTitle'),
      noteCategory: rootEl.querySelector('#noteCategory'),
      categoryList: rootEl.querySelector('#categoryList'),
      noteTags: rootEl.querySelector('#noteTags'),
      noteImageInput: rootEl.querySelector('#noteImageInput'),
      noteSaveStatus: rootEl.querySelector('#noteSaveStatus'),
      noteFindReplace: rootEl.querySelector('#noteFindReplace'),
      noteFindInput: rootEl.querySelector('#noteFindInput'),
      noteReplaceInput: rootEl.querySelector('#noteReplaceInput'),
      noteFindStatus: rootEl.querySelector('#noteFindStatus'),
      editorShell: rootEl.querySelector('.editor-shell'),
      editorToolbar: rootEl.querySelector('#noteEditorToolbar'),
      editorBody: rootEl.querySelector('#noteEditorBody'),
    };
  }

  async function flushPendingChanges() {
    const result = saveDebounced.flush();
    return result && typeof result.then === 'function' ? (await result) !== false : result !== false;
  }

  return {
    async mount(container) {
      destroyed = false;
      controller = new AbortController();
      const { signal } = controller;

      notes = [];
      directories = [];
      currentNote = null;
      query = '';
      directoryFilter = 'all';
      searchResults = null;
      searchToken += 1;
      richHandle = null;
      editorInitPromise = null;
      editorNoteId = null;
      suppressEditorChange = false;
      editorToken += 1;
      activeEditorHtml = '';
      pendingImageSelection = null;
      findState = { query: '', currentIndex: -1, matchCount: 0 };
      cancelScheduledSelectionPersist();
      releaseNoteImageUrls();

      renderShell();
      container.replaceChildren(rootEl);
      refs.noteCategory.parentElement.addEventListener('mousedown', (event) => event.preventDefault(), { signal });
      document.addEventListener('pointerdown', (event) => {
        if (!refs.categoryList.hidden && !refs.noteCategory.parentElement.contains(event.target)) closeCategory();
      }, { signal });

      rootEl.addEventListener('click', handleClick, { signal });
      rootEl.addEventListener('input', handleInput, { signal });
      rootEl.addEventListener('change', handleChange, { signal });
      rootEl.addEventListener('keydown', handleKeydown, { signal });
      rootEl.addEventListener('focusout', handleFocusOut, { signal });
      document.addEventListener('selectionchange', scheduleSelectionPersist, { signal });

      try {
        notes = await repo.listNoteSummaries();
        directories = await repo.listNoteDirectories();
        tagOptions = availableTags(await repo.getSetting('noteTags', null), notes);
      } catch (error) {
        console.error('[hello] 加载笔记失败:', error);
        notes = [];
        directories = [];
        showToast('加载笔记失败', 'error');
      }
      if (!rootEl) return;

      renderDirectoryList();
      renderDirectoryOptions();
      renderNoteList();
      // 清理已不存在笔记的光标记忆，并优先打开上次的笔记
      const savedSelection = pruneNoteSelections(new Set(notes.map((note) => note.id)));
      const lastNote = savedSelection.lastNoteId
        ? notes.find((note) => note.id === savedSelection.lastNoteId)
        : null;
      const initial = lastNote || filterNotes(notes, { query: '', category: 'all' })[0];
      if (initial) await selectNote(initial.id);
      else hideEditorPane();
    },

    setTagOptions(tags) {
      tagOptions = tags;
      renderTags();
    },
    flushPendingChanges,

    async destroy(options = {}) {
      const shouldFlush = options.flush !== false;
      destroyed = true;
      editorToken += 1;
      // 离开视图前记住当前笔记与光标/选区位置，并落盘未保存内容
      cancelScheduledSelectionPersist();
      if (shouldFlush) {
        persistCurrentSelection();
        await flushPendingChanges();
      }
      saveDebounced.cancel();
      if (controller) {
        controller.abort();
        controller = null;
      }
      if (richHandle) {
        richHandle.destroy();
        richHandle = null;
      }
      releaseNoteImageUrls();
      rootEl = null;
      refs = {};
      notes = [];
      directories = [];
      currentNote = null;
      searchResults = null;
      activeEditorHtml = '';
    },
  };
}
