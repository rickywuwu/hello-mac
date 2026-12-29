/**
 * 待办事项视图：新建、编辑、完成、删除、优先级、重要程度、快捷截止时间、筛选
 */

import * as repo from '../../data/repository.js';
import { escapeHtml } from '../../core/utils.js';
import { ICONS, showToast } from '../../core/dom.js';
import { getDueInfo, relativeTime, todayKey } from '../../core/date.js';
import { showModal, confirmDialog } from '../../core/modal.js';
import {
  PRIORITY_OPTIONS,
  IMPORTANCE_OPTIONS,
  QUICK_DUE_OPTIONS,
  priorityLabel,
  normalizePriority,
  importanceLabel,
  normalizeImportance,
  computeQuickDue,
  sortTodos,
  filterTodos,
  getTodoStats,
  isOverdue,
} from './todo-utils.js';

/** 渲染紧凑的选项按钮组（单选语义由原生 radio 保证） */
function renderOptionRadios(name, options, current) {
  return options
    .map(
      (option) =>
        `<label class="todo-seg-option todo-seg-${option.value}"><input type="radio" name="${name}" value="${option.value}"${
          option.value === current ? ' checked' : ''
        }><span>${option.label}</span></label>`,
    )
    .join('');
}

/** 渲染快捷截止时间选项（小圆点 + 文字） */
function renderQuickDueButtons() {
  return QUICK_DUE_OPTIONS.map(
    (option) =>
      `<button class="quick-due-chip" type="button" data-quick-due="${option.hours}" aria-pressed="false"><span class="quick-due-dot" aria-hidden="true"></span>${option.label}</button>`,
  ).join('');
}

/**
 * 绑定快捷截止时间与自定义日期选择
 * @param {HTMLElement} root 包含截止控件的容器（新建表单或编辑弹窗）
 * @param {{ dueDate?: string, dueTime?: string }} initial 初始截止值
 * @param {AbortSignal} [signal] 可选销毁信号
 * @returns {{ getValue: () => { dueDate: string, dueTime: string }, reset: () => void, setValue: (value: { dueDate?: string, dueTime?: string }) => void }}
 */
function bindDuePicker(root, initial = {}, signal) {
  const quickWrap = root.querySelector('.quick-due');
  const dateInput = root.querySelector('.todo-due-date');
  const timeInput = root.querySelector('.todo-due-time');
  const preview = root.querySelector('.todo-due-preview');
  let activeHours = '';
  const listenerOptions = signal ? { signal } : undefined;

  /** 刷新截止时间预览文字 */
  function updatePreview() {
    if (!preview) return;
    const dueDate = dateInput?.value || '';
    const dueTime = dueDate ? timeInput?.value || '' : '';
    preview.textContent = dueDate ? getDueInfo(dueDate, todayKey(), dueTime).text : '';
  }

  /** 同步快捷选项的选中态 */
  function syncChips() {
    if (!quickWrap) return;
    for (const button of quickWrap.querySelectorAll('[data-quick-due]')) {
      const active = button.dataset.quickDue === activeHours;
      button.classList.toggle('is-active', active);
      button.setAttribute('aria-pressed', String(active));
    }
  }

  /** 应用快捷截止时间 */
  function applyQuick(hours) {
    const due = computeQuickDue(Number(hours), new Date());
    activeHours = String(hours);
    if (dateInput) dateInput.value = due.dueDate;
    if (timeInput) timeInput.value = due.dueTime;
    syncChips();
    updatePreview();
  }

  /** 自定义日期变化：清除快捷选中态与具体时间 */
  function handleCustomDate() {
    activeHours = '';
    if (timeInput) timeInput.value = '';
    syncChips();
    updatePreview();
  }

  if (dateInput) {
    dateInput.value = initial.dueDate || '';
    dateInput.addEventListener('change', handleCustomDate, listenerOptions);
    dateInput.addEventListener('input', handleCustomDate, listenerOptions);
  }
  if (timeInput) timeInput.value = initial.dueDate ? initial.dueTime || '' : '';

  if (quickWrap) {
    quickWrap.addEventListener(
      'click',
      (event) => {
        const button = event.target.closest('[data-quick-due]');
        if (!button) return;
        const hours = button.dataset.quickDue || '';
        if (activeHours === hours) {
          // 再次点击取消快捷选项，同时清空截止时间
          activeHours = '';
          if (dateInput) dateInput.value = '';
          if (timeInput) timeInput.value = '';
          syncChips();
          updatePreview();
          return;
        }
        applyQuick(hours);
      },
      listenerOptions,
    );
  }

  updatePreview();

  return {
    getValue() {
      const dueDate = dateInput?.value || '';
      return { dueDate, dueTime: dueDate ? timeInput?.value || '' : '' };
    },
    reset() {
      activeHours = '';
      if (dateInput) dateInput.value = '';
      if (timeInput) timeInput.value = '';
      syncChips();
      updatePreview();
    },
    setValue(value = {}) {
      activeHours = '';
      if (dateInput) dateInput.value = value.dueDate || '';
      if (timeInput) timeInput.value = value.dueDate ? value.dueTime || '' : '';
      syncChips();
      updatePreview();
    },
  };
}

/**
 * 创建待办事项视图
 */
export function createTodosView() {
  let rootEl = null;
  let controller = null;
  let refs = {};
  let todos = [];
  let filter = 'all';
  let duePicker = null;

  /** 渲染顶部统计 */
  function renderSummary() {
    if (!refs.todoSummary) return;
    const stats = getTodoStats(todos);
    refs.todoSummary.innerHTML = `
      <span>共 ${stats.total} 项</span>
      <span class="dot-sep">·</span>
      <span>进行中 ${stats.active}</span>
      <span class="dot-sep">·</span>
      <span>已完成 ${stats.completed}</span>
      ${stats.overdue > 0 ? `<span class="todo-overdue-badge">${stats.overdue} 项逾期</span>` : ''}`;
  }

  /** 渲染筛选标签 */
  function renderFilters() {
    if (!refs.todoFilters) return;
    const stats = getTodoStats(todos);
    const tabs = [
      { value: 'all', label: '全部', count: stats.total },
      { value: 'active', label: '进行中', count: stats.active },
      { value: 'completed', label: '已完成', count: stats.completed },
    ];
    refs.todoFilters.innerHTML = tabs
      .map(
        (tab) =>
          `<button class="filter-tab${filter === tab.value ? ' is-active' : ''}" type="button" role="tab" aria-selected="${filter === tab.value}" data-action="filter-todos" data-filter="${tab.value}">${tab.label}<span class="filter-count">${tab.count}</span></button>`,
      )
      .join('');
  }

  /** 渲染单条待办 */
  function renderTodoItem(todo) {
    const due = getDueInfo(todo.dueDate, todayKey(), todo.dueTime || '');
    const priority = normalizePriority(todo.priority);
    const importance = normalizeImportance(todo.importance);
    const completed = Boolean(todo.completed);
    const dueHtml =
      due.state === 'none'
        ? ''
        : `<span class="due-text due-${due.state}${isOverdue(todo) ? ' is-overdue' : ''}">${escapeHtml(due.text)}</span>`;
    const importanceHtml =
      importance === 'normal'
        ? ''
        : `<span class="importance-pill importance-${importance}">${importanceLabel(importance)}</span>`;
    const completedHtml = completed
      ? `<span class="todo-completed-time">${escapeHtml(relativeTime(todo.completedAt || todo.updatedAt))}完成</span>`
      : '';
    const id = escapeHtml(todo.id);
    return `<div class="todo-item${completed ? ' is-completed' : ''}" data-id="${id}">
      <button class="todo-check${completed ? ' is-checked' : ''}" type="button" data-action="toggle-todo" data-id="${id}" aria-pressed="${completed}" aria-label="${completed ? '标记为未完成' : '标记为完成'}">${ICONS.check}</button>
      <div class="todo-main">
        <div class="todo-title">${escapeHtml(todo.title)}</div>
        <div class="todo-meta">
          <span class="priority-pill priority-${priority}">${priorityLabel(priority)}优先级</span>
          ${importanceHtml}
          ${dueHtml}
          ${completedHtml}
        </div>
      </div>
      <div class="todo-actions">
        <button class="icon-btn icon-btn-sm" type="button" data-action="edit-todo" data-id="${id}" title="编辑" aria-label="编辑待办">${ICONS.edit}</button>
        <button class="icon-btn icon-btn-sm icon-btn-danger" type="button" data-action="delete-todo" data-id="${id}" title="删除" aria-label="删除待办">${ICONS.trash}</button>
      </div>
    </div>`;
  }

  /** 渲染待办列表 */
  function renderList() {
    if (!refs.todoList) return;
    const filtered = sortTodos(filterTodos(todos, filter));
    if (filtered.length === 0) {
      let title = '还没有待办事项';
      let text = '在上方输入内容，开始规划今天的工作。';
      if (todos.length > 0 && filter === 'active') {
        title = '没有进行中的待办';
        text = '所有事项都已完成，休息一下吧。';
      } else if (todos.length > 0 && filter === 'completed') {
        title = '还没有已完成的待办';
        text = '完成一项后，它会出现在这里。';
      }
      refs.todoList.innerHTML = `
        <div class="todo-empty">
          <div class="todo-empty-icon">${ICONS.checkCircle}</div>
          <div class="todo-empty-title">${title}</div>
          <div class="todo-empty-text">${text}</div>
        </div>`;
      return;
    }

    let html = '';
    let completedDividerShown = false;
    for (const todo of filtered) {
      if (filter === 'all' && todo.completed && !completedDividerShown) {
        html += '<div class="todo-group-label">已完成</div>';
        completedDividerShown = true;
      }
      html += renderTodoItem(todo);
    }
    refs.todoList.innerHTML = html;
  }

  /** 渲染整个视图数据区域 */
  function renderAll() {
    renderSummary();
    renderFilters();
    renderList();
  }

  /** 从数据库重新加载并渲染 */
  async function reload() {
    try {
      todos = await repo.listTodos();
    } catch (error) {
      console.error('[hello] 加载待办失败:', error);
      todos = [];
      showToast('加载待办失败', 'error');
    }
    if (rootEl) renderAll();
  }

  /** 添加待办 */
  async function handleSubmit(event) {
    if (event.target.id !== 'todoAddForm') return;
    event.preventDefault();
    const title = String(refs.todoInput?.value || '').trim();
    if (!title) {
      refs.todoInput?.focus();
      return;
    }
    const priority =
      rootEl?.querySelector('input[name="todoPriority"]:checked')?.value || 'medium';
    const importance =
      rootEl?.querySelector('input[name="todoImportance"]:checked')?.value || 'normal';
    const { dueDate, dueTime } = duePicker?.getValue() || { dueDate: '', dueTime: '' };
    try {
      await repo.createTodo({ title, priority, importance, dueDate, dueTime });
      if (refs.todoInput) refs.todoInput.value = '';
      duePicker?.reset();
      if (filter === 'completed') filter = 'all';
      await reload();
      refs.todoInput?.focus();
      showToast('已添加待办');
    } catch (error) {
      console.error('[hello] 添加待办失败:', error);
      showToast('添加待办失败，请重试', 'error');
    }
  }

  /** 切换完成状态 */
  async function handleToggle(id) {
    const todo = todos.find((item) => item.id === id);
    if (!todo) return;
    try {
      const next = await repo.toggleTodo(id, !todo.completed);
      if (next) {
        const index = todos.findIndex((item) => item.id === id);
        if (index >= 0) todos[index] = next;
        if (rootEl) renderAll();
      }
    } catch (error) {
      console.error('[hello] 更新待办状态失败:', error);
      showToast('更新待办失败，请重试', 'error');
    }
  }

  /** 打开编辑弹窗 */
  async function openEditModal(id) {
    const todo = todos.find((item) => item.id === id);
    if (!todo) return;
    const currentPriority = normalizePriority(todo.priority);
    const currentImportance = normalizeImportance(todo.importance);
    const initialDue = { dueDate: todo.dueDate || '', dueTime: todo.dueTime || '' };

    const content = `
      <form class="todo-edit-form" id="todoEditForm" autocomplete="off">
        <label class="form-field">
          <span>标题</span>
          <input id="editTodoTitle" type="text" maxlength="200" value="${escapeHtml(todo.title)}">
        </label>
        <div class="todo-edit-options">
          <div class="todo-option-group">
            <span class="todo-option-label">优先级</span>
            <div class="todo-segmented" role="radiogroup" aria-label="优先级">${renderOptionRadios('editPriority', PRIORITY_OPTIONS, currentPriority)}</div>
          </div>
          <div class="todo-option-group">
            <span class="todo-option-label">重要程度</span>
            <div class="todo-segmented" role="radiogroup" aria-label="重要程度">${renderOptionRadios('editImportance', IMPORTANCE_OPTIONS, currentImportance)}</div>
          </div>
        </div>
        <div class="todo-option-group todo-due-group">
          <span class="todo-option-label">截止</span>
          <div class="todo-due-line">
            <div class="quick-due" role="group" aria-label="快捷截止时间">${renderQuickDueButtons()}</div>
            <label class="todo-due-custom">
              <input class="todo-due-date" type="date" value="${escapeHtml(initialDue.dueDate)}" aria-label="自定义截止日期">
            </label>
            <input class="todo-due-time" type="hidden" value="${escapeHtml(initialDue.dueTime)}">
          </div>
          <span class="todo-due-preview" aria-live="polite"></span>
        </div>
        <div class="form-error" id="editTodoError" hidden></div>
      </form>`;

    const footer = `
      <button class="btn ghost" type="button" data-modal-close data-modal-value="cancel">取消</button>
      <button class="btn primary" type="submit" form="todoEditForm">保存</button>`;

    await showModal({
      title: '编辑待办',
      content,
      footer,
      className: 'modal-md',
      onMount(modal, close) {
        const form = modal.querySelector('#todoEditForm');
        const titleInput = modal.querySelector('#editTodoTitle');
        const errorEl = modal.querySelector('#editTodoError');
        const picker = bindDuePicker(modal, initialDue);

        form.addEventListener('submit', async (event) => {
          event.preventDefault();
          const title = String(titleInput.value || '').trim();
          if (!title) {
            errorEl.textContent = '标题不能为空';
            errorEl.hidden = false;
            titleInput.focus();
            return;
          }
          const priority = form.querySelector('input[name="editPriority"]:checked')?.value || 'medium';
          const importance =
            form.querySelector('input[name="editImportance"]:checked')?.value || 'normal';
          const { dueDate, dueTime } = picker.getValue();
          try {
            const saved = await repo.saveTodo({
              ...todo,
              title,
              priority,
              importance,
              dueDate,
              dueTime,
            });
            const index = todos.findIndex((item) => item.id === id);
            if (index >= 0) todos[index] = saved;
            if (rootEl) renderAll();
            close('saved');
            showToast('待办已更新');
          } catch (error) {
            console.error('[hello] 保存待办失败:', error);
            errorEl.textContent = '保存失败，请重试';
            errorEl.hidden = false;
          }
        });
      },
    });
  }

  /** 删除待办 */
  async function handleDelete(id) {
    const todo = todos.find((item) => item.id === id);
    if (!todo) return;
    const confirmed = await confirmDialog({
      title: '删除待办',
      message: `确定删除「${todo.title}」吗？`,
      confirmText: '删除',
      cancelText: '取消',
      danger: true,
    });
    if (!confirmed) return;
    try {
      await repo.deleteTodo(id);
      todos = todos.filter((item) => item.id !== id);
      if (rootEl) renderAll();
      showToast('待办已删除');
    } catch (error) {
      console.error('[hello] 删除待办失败:', error);
      showToast('删除待办失败，请重试', 'error');
    }
  }

  /** 点击事件 */
  async function handleClick(event) {
    const actionEl = event.target.closest('[data-action]');
    if (!actionEl || !rootEl?.contains(actionEl)) return;
    const action = actionEl.dataset.action;
    const id = actionEl.dataset.id;

    if (action === 'filter-todos') {
      filter = actionEl.dataset.filter || 'all';
      renderAll();
      return;
    }
    if (action === 'toggle-todo' && id) {
      await handleToggle(id);
      return;
    }
    if (action === 'edit-todo' && id) {
      await openEditModal(id);
      return;
    }
    if (action === 'delete-todo' && id) {
      await handleDelete(id);
    }
  }

  /** 渲染骨架 */
  function renderShell() {
    rootEl = document.createElement('div');
    rootEl.className = 'todos-view';
    rootEl.innerHTML = `
      <section class="page-head">
        <div>
          <h1 class="page-title">待办事项</h1>
          <p class="page-subtitle">把要做的事写下来，一件一件完成。</p>
        </div>
        <div class="todo-summary" id="todoSummary"></div>
      </section>

      <form class="panel todo-add-form" id="todoAddForm" autocomplete="off">
        <div class="todo-add-main">
          <input class="todo-add-title" id="todoInput" type="text" maxlength="200" placeholder="添加一条待办，回车保存…" aria-label="待办标题">
          <button class="btn primary" type="submit">${ICONS.plus}<span>添加</span></button>
        </div>
        <div class="todo-add-options">
          <div class="todo-option-group">
            <span class="todo-option-label">优先级</span>
            <div class="todo-segmented" role="radiogroup" aria-label="优先级">${renderOptionRadios('todoPriority', PRIORITY_OPTIONS, 'medium')}</div>
          </div>
          <div class="todo-option-group">
            <span class="todo-option-label">重要程度</span>
            <div class="todo-segmented" role="radiogroup" aria-label="重要程度">${renderOptionRadios('todoImportance', IMPORTANCE_OPTIONS, 'normal')}</div>
          </div>
          <div class="todo-option-group todo-due-group">
            <span class="todo-option-label">截止</span>
            <div class="todo-due-line">
              <div class="quick-due" role="group" aria-label="快捷截止时间">${renderQuickDueButtons()}</div>
              <label class="todo-due-custom">
                <input class="todo-due-date" type="date" aria-label="自定义截止日期">
              </label>
              <input class="todo-due-time" type="hidden">
            </div>
            <span class="todo-due-preview" aria-live="polite"></span>
          </div>
        </div>
      </form>

      <div class="todo-toolbar">
        <div class="filter-tabs" id="todoFilters" role="tablist" aria-label="待办筛选"></div>
      </div>

      <section class="panel todo-list-panel">
        <div class="todo-list" id="todoList"></div>
      </section>`;

    refs = {
      todoAddForm: rootEl.querySelector('#todoAddForm'),
      todoSummary: rootEl.querySelector('#todoSummary'),
      todoFilters: rootEl.querySelector('#todoFilters'),
      todoList: rootEl.querySelector('#todoList'),
      todoInput: rootEl.querySelector('#todoInput'),
    };
  }

  return {
    async mount(container) {
      controller = new AbortController();
      const { signal } = controller;

      todos = [];
      filter = 'all';
      renderShell();
      container.replaceChildren(rootEl);

      duePicker = bindDuePicker(refs.todoAddForm, {}, signal);
      rootEl.addEventListener('click', handleClick, { signal });
      rootEl.addEventListener('submit', handleSubmit, { signal });

      await reload();
    },

    destroy() {
      if (controller) {
        controller.abort();
        controller = null;
      }
      rootEl = null;
      refs = {};
      todos = [];
      duePicker = null;
    },
  };
}
