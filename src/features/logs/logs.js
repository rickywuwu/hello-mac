/**
 * 工作日志视图：月历切换、历史日志、按日期记录、自动保存、今日待办快捷面板
 */

import * as repo from '../../data/repository.js';
import {
  todayKey,
  parseDateKey,
  formatChineseDate,
  formatShortDate,
  formatMonthTitle,
  formatTime,
  getMonthCells,
  shiftMonth,
} from '../../core/date.js';
import { escapeHtml, debounce } from '../../core/utils.js';
import { ICONS, showToast } from '../../core/dom.js';
import { showModal } from '../../core/modal.js';
import { sortTodos, priorityLabel, importanceLabel, normalizeImportance } from '../todos/todo-utils.js';
import { getDueInfo } from '../../core/date.js';

/**
 * 创建工作日日志视图
 * @param {{ getSettings: () => object, navigate: (view: string) => void }} ctx 应用上下文
 */
export function createLogsView(ctx) {
  let rootEl = null;
  let controller = null;
  let refs = {};
  let selectedDate = todayKey();
  let viewYear = new Date().getFullYear();
  let viewMonth = new Date().getMonth() + 1;
  let logs = [];
  let todos = [];
  let loadedUpdatedAt = null;

  /** 自动保存（600ms 防抖） */
  const saveDebounced = debounce(() => {
    void saveCurrentLog();
  }, 600);

  /** 更新保存状态展示 */
  function setSaveStatus(text, state = 'idle') {
    if (!refs.logSaveStatus) return;
    refs.logSaveStatus.textContent = text;
    refs.logSaveStatus.dataset.state = state;
  }

  /** 渲染月历 */
  function renderCalendar() {
    if (!refs.calendarGrid) return;
    const logDates = new Set(logs.map((log) => log.date));
    const todoDates = new Set(todos.filter((todo) => todo.dueDate && !todo.completed).map((todo) => todo.dueDate));
    const today = todayKey();
    const cells = getMonthCells(viewYear, viewMonth);

    if (refs.calendarTitle) refs.calendarTitle.textContent = formatMonthTitle(viewYear, viewMonth);
    refs.calendarGrid.innerHTML = cells
      .map((cell) => {
        const classes = ['calendar-day'];
        if (!cell.inMonth) classes.push('is-outside');
        if (cell.dateKey === today) classes.push('is-today');
        if (cell.dateKey === selectedDate) classes.push('is-selected');
        if (logDates.has(cell.dateKey)) classes.push('has-log');
        if (todoDates.has(cell.dateKey)) classes.push('has-todo');
        const markers = `${logDates.has(cell.dateKey) ? '<i class="calendar-dot calendar-dot-log"></i>' : ''}${todoDates.has(cell.dateKey) ? '<i class="calendar-dot calendar-dot-todo"></i>' : ''}`;
        const ariaLabel = `${cell.dateKey}${logDates.has(cell.dateKey) ? '，有工作日志' : ''}${todoDates.has(cell.dateKey) ? '，有待办' : ''}`;
        return `<button class="${classes.join(' ')}" type="button" data-action="select-date" data-date="${cell.dateKey}" aria-label="${ariaLabel}">
          <span>${cell.day}</span><span class="calendar-markers">${markers}</span>
        </button>`;
      })
      .join('');
  }

  /** 在当前选中日期创建待办或打开工作日志 */
  async function openCalendarCreateModal() {
    const date = selectedDate;
    const content = `
      <form class="calendar-create-form" id="calendarCreateForm" autocomplete="off">
        <div class="calendar-create-date">${escapeHtml(formatChineseDate(date))}</div>
        <div class="calendar-create-types" role="radiogroup" aria-label="事项类型">
          <label class="calendar-create-type is-active"><input type="radio" name="calendarItemType" value="todo" checked><span>待办事项</span><small>创建后会出现在待办列表和日历上</small></label>
          <label class="calendar-create-type"><input type="radio" name="calendarItemType" value="log"><span>工作日志</span><small>切换到这一天的日志编辑区</small></label>
        </div>
        <div id="calendarTodoFields">
          <label class="form-field"><span>事项名称</span><input id="calendarTodoTitle" type="text" maxlength="200" placeholder="例如：完成方案评审" autofocus></label>
          <div class="calendar-create-row">
            <label class="form-field"><span>截止时间（可选）</span><input id="calendarTodoTime" type="time"></label>
            <label class="form-field"><span>优先级</span><select id="calendarTodoPriority"><option value="high">高</option><option value="medium" selected>中</option><option value="low">低</option></select></label>
          </div>
        </div>
        <div class="form-error" id="calendarCreateError" hidden></div>
      </form>`;
    const footer = `
      <button class="btn ghost" type="button" data-modal-close data-modal-value="cancel">取消</button>
      <button class="btn primary" type="submit" form="calendarCreateForm">创建</button>`;

    const result = await showModal({
      title: '在日历上创建事项',
      content,
      footer,
      className: 'modal-md calendar-create-modal',
      onMount(modal, close) {
        const form = modal.querySelector('#calendarCreateForm');
        const typeInputs = modal.querySelectorAll('input[name="calendarItemType"]');
        const todoFields = modal.querySelector('#calendarTodoFields');
        const titleInput = modal.querySelector('#calendarTodoTitle');
        const errorEl = modal.querySelector('#calendarCreateError');
        const submitButton = modal.querySelector('button[type="submit"]');

        const syncType = () => {
          const type = modal.querySelector('input[name="calendarItemType"]:checked')?.value || 'todo';
          todoFields.hidden = type !== 'todo';
          submitButton.textContent = type === 'todo' ? '创建待办' : '打开日志';
          modal.querySelectorAll('.calendar-create-type').forEach((label) => {
            label.classList.toggle('is-active', Boolean(label.querySelector('input')?.checked));
          });
          if (type === 'todo') titleInput.focus();
        };

        typeInputs.forEach((input) => input.addEventListener('change', syncType));
        syncType();
        form.addEventListener('submit', async (event) => {
          event.preventDefault();
          const type = modal.querySelector('input[name="calendarItemType"]:checked')?.value || 'todo';
          if (type === 'log') {
            close('log');
            return;
          }
          const title = String(titleInput.value || '').trim();
          if (!title) {
            errorEl.textContent = '请填写事项名称';
            errorEl.hidden = false;
            titleInput.focus();
            return;
          }
          try {
            await repo.createTodo({
              title,
              dueDate: date,
              dueTime: modal.querySelector('#calendarTodoTime')?.value || '',
              priority: modal.querySelector('#calendarTodoPriority')?.value || 'medium',
            });
            todos = await repo.listTodos();
            renderCalendar();
            renderTodoPanel();
            close('todo');
            showToast(`已创建 ${formatShortDate(date, false)} 待办`);
          } catch (error) {
            console.error('[hello] 从日历创建待办失败:', error);
            errorEl.textContent = '创建失败，请重试';
            errorEl.hidden = false;
          }
        });
      },
    });

    if (result === 'log') refs.logContent?.focus();
  }

  /** 渲染历史日志列表 */
  function renderHistory() {
    if (!refs.historyList) return;
    if (refs.historyCount) refs.historyCount.textContent = logs.length ? `${logs.length} 篇` : '';
    if (logs.length === 0) {
      refs.historyList.innerHTML = '<div class="side-empty">还没有历史日志，写下第一条记录吧。</div>';
      return;
    }
    const today = todayKey();
    refs.historyList.innerHTML = logs
      .map((log) => {
        const snippet = String(log.content || '').replace(/\s+/g, ' ').trim().slice(0, 64) || '（空白）';
        return `<button class="history-item${log.date === selectedDate ? ' is-active' : ''}" type="button" data-action="select-date" data-date="${log.date}">
          <div class="history-item-head">
            <span class="history-date">${escapeHtml(formatShortDate(log.date))}</span>
            ${log.date === today ? '<span class="history-today">今天</span>' : ''}
          </div>
          <div class="history-snippet">${escapeHtml(snippet)}</div>
        </button>`;
      })
      .join('');
  }

  /** 渲染日志编辑区 */
  function renderEditor(record) {
    if (!refs.logContent) return;
    loadedUpdatedAt = record?.updatedAt || null;
    const isToday = selectedDate === todayKey();
    if (refs.logDateTitle) refs.logDateTitle.textContent = isToday ? '今日工作日志' : '工作日志';
    if (refs.logDateSub) refs.logDateSub.textContent = formatChineseDate(selectedDate);
    refs.logContent.placeholder = isToday ? '记录今天的工作进展...' : '记录这一天的工作进展...';
    refs.logContent.value = record?.content || '';
    if (refs.logChars) refs.logChars.textContent = `${refs.logContent.value.length} 字`;
    if (record) {
      setSaveStatus(`已保存 · ${formatTime(record.updatedAt)}`, 'saved');
    } else {
      setSaveStatus('输入后自动保存', 'idle');
    }
  }

  /** 渲染右侧待办快捷面板 */
  function renderTodoPanel() {
    if (!refs.logTodoList) return;
    const active = sortTodos(todos).filter((todo) => !todo.completed);
    if (refs.logTodoCount) refs.logTodoCount.textContent = active.length ? `${active.length} 项` : '';
    if (active.length === 0) {
      refs.logTodoList.innerHTML = '<div class="side-empty">暂无待办，享受当下。</div>';
      return;
    }
    const today = todayKey();
    refs.logTodoList.innerHTML = active
      .map((todo) => {
        const due = getDueInfo(todo.dueDate, today, todo.dueTime || '');
        const importance = normalizeImportance(todo.importance);
        const importanceHtml =
          importance !== 'normal'
            ? ` · <span class="importance-text importance-${importance}">${importanceLabel(importance)}</span>`
            : '';
        return `<div class="log-todo-item" data-todo-id="${escapeHtml(todo.id)}">
          <button class="todo-check todo-check-sm" type="button" data-action="quick-toggle-todo" data-id="${escapeHtml(todo.id)}" title="标记完成" aria-label="标记完成">${ICONS.check}</button>
          <div class="log-todo-main">
            <div class="log-todo-title">${escapeHtml(todo.title)}</div>
            <div class="log-todo-meta">
              <span class="priority-dot priority-${todo.priority}"></span>${priorityLabel(todo.priority)}优先级${importanceHtml}${
                due.state !== 'none' ? ` · <span class="due-text due-${due.state}">${escapeHtml(due.text)}</span>` : ''
              }
            </div>
          </div>
        </div>`;
      })
      .join('');
  }

  /** 保存当前日期的日志内容 */
  async function saveCurrentLog() {
    if (!rootEl || !refs.logContent) return true;
    const date = selectedDate;
    const content = refs.logContent.value;
    try {
      const saved = await repo.saveLog(date, content, loadedUpdatedAt);
      loadedUpdatedAt = saved?.updatedAt || null;
      const index = logs.findIndex((log) => log.date === date);
      if (saved) {
        if (index >= 0) logs[index] = saved;
        else {
          logs.push(saved);
          logs.sort((a, b) => b.date.localeCompare(a.date));
        }
      } else if (index >= 0) {
        logs.splice(index, 1);
      }
      if (!rootEl) return;
      if (date === selectedDate) {
        if (saved) setSaveStatus(`已自动保存 ${formatTime(saved.updatedAt)}`, 'saved');
        else setSaveStatus('输入后自动保存', 'idle');
        if (refs.logChars) refs.logChars.textContent = `${content.length} 字`;
      }
      renderCalendar();
      renderHistory();
      return true;
    } catch (error) {
      console.error('[hello] 保存日志失败:', error);
      if (rootEl && date === selectedDate) {
        setSaveStatus(error?.message === 'LOG_CONFLICT' ? '数据已被其他页面修改，请先刷新' : '保存失败，请重试', 'error');
      }
      return false;
    }
  }

  /**
   * 切换选中日期并加载日志
   * @param {string} dateKey 日期键
   * @param {boolean} [force=false] 相同日期也强制重载
   */
  async function selectDate(dateKey, force = false) {
    if (!parseDateKey(dateKey)) return;
    if (!force && dateKey === selectedDate) return;

    // 先同步落盘旧日期未保存内容
    const flushed = await flushPendingChanges();
    if (!flushed) return;

    selectedDate = dateKey;
    loadedUpdatedAt = null;
    const parsed = parseDateKey(dateKey);
    viewYear = parsed.getFullYear();
    viewMonth = parsed.getMonth() + 1;

    let record = null;
    try {
      record = await repo.getLog(dateKey);
    } catch (error) {
      console.error('[hello] 读取日志失败:', error);
      showToast('读取日志失败', 'error');
    }
    if (!rootEl) return;
    loadedUpdatedAt = record?.updatedAt || null;
    renderCalendar();
    renderHistory();
    renderEditor(record || null);
  }

  /** 加载全部日志与待办 */
  async function loadAll() {
    try {
      [logs, todos] = await Promise.all([repo.listLogs(), repo.listTodos()]);
    } catch (error) {
      console.error('[hello] 加载日志数据失败:', error);
      logs = [];
      todos = [];
    }
    if (!rootEl) return;
    const record = logs.find((log) => log.date === selectedDate) || null;
    renderCalendar();
    renderHistory();
    renderEditor(record);
    renderTodoPanel();
  }

  /** 点击事件处理 */
  async function handleClick(event) {
    const actionEl = event.target.closest('[data-action]');
    if (!actionEl || !rootEl?.contains(actionEl)) return;
    const action = actionEl.dataset.action;

    if (action === 'prev-month') {
      const shifted = shiftMonth(viewYear, viewMonth, -1);
      viewYear = shifted.year;
      viewMonth = shifted.month;
      renderCalendar();
      return;
    }

    if (action === 'next-month') {
      const shifted = shiftMonth(viewYear, viewMonth, 1);
      viewYear = shifted.year;
      viewMonth = shifted.month;
      renderCalendar();
      return;
    }

    if (action === 'select-date') {
      await selectDate(actionEl.dataset.date || '');
      return;
    }

    if (action === 'goto-today') {
      await selectDate(todayKey(), true);
      return;
    }

    if (action === 'new-calendar-item') {
      await openCalendarCreateModal();
      return;
    }

    if (action === 'goto-todos') {
      ctx.navigate('todos');
      return;
    }

    if (action === 'quick-toggle-todo') {
      const id = actionEl.dataset.id;
      if (!id) return;
      try {
        await repo.toggleTodo(id, true);
        todos = await repo.listTodos();
        if (rootEl) renderTodoPanel();
        showToast('已完成一项待办');
      } catch (error) {
        console.error('[hello] 更新待办失败:', error);
        showToast('更新待办失败，请重试', 'error');
      }
    }
  }

  /** 输入事件处理 */
  function handleInput(event) {
    if (event.target.id !== 'logContent') return;
    if (refs.logChars) refs.logChars.textContent = `${event.target.value.length} 字`;
    setSaveStatus('正在输入…', 'typing');
    saveDebounced();
  }

  /** 失焦立即保存 */
  function handleFocusOut(event) {
    if (event.target.id !== 'logContent') return;
    saveDebounced.flush();
  }

  /** 快速添加待办 */
  async function handleSubmit(event) {
    if (event.target.id !== 'logTodoForm') return;
    event.preventDefault();
    const input = refs.logTodoInput;
    const title = String(input?.value || '').trim();
    if (!title) {
      input?.focus();
      return;
    }
    try {
      await repo.createTodo({ title, priority: 'medium' });
      if (input) input.value = '';
      todos = await repo.listTodos();
      if (rootEl) renderTodoPanel();
      input?.focus();
      showToast('已添加待办');
    } catch (error) {
      console.error('[hello] 添加待办失败:', error);
      showToast('添加待办失败，请重试', 'error');
    }
  }

  /** 渲染骨架 */
  function renderShell() {
    rootEl = document.createElement('div');
    rootEl.className = 'logs-view';
    rootEl.innerHTML = `
      <section class="page-head">
        <div>
          <h1 class="page-title">工作日志</h1>
          <p class="page-subtitle">每天一点记录，留住工作的脉络。</p>
        </div>
        <button class="btn ghost btn-sm" type="button" data-action="goto-today">
          ${ICONS.calendar}<span>回到今天</span>
        </button>
      </section>

      <div class="logs-layout">
        <aside class="logs-side">
          <section class="panel calendar-panel">
            <div class="calendar-head">
              <div class="calendar-nav">
                <button class="icon-btn icon-btn-sm" type="button" data-action="prev-month" aria-label="上个月">${ICONS.chevronLeft}</button>
                <div class="calendar-title" id="calendarTitle"></div>
                <button class="icon-btn icon-btn-sm" type="button" data-action="next-month" aria-label="下个月">${ICONS.chevronRight}</button>
              </div>
              <button class="calendar-add-btn" type="button" data-action="new-calendar-item" aria-label="在选中日期创建事项">${ICONS.plus}<span>新建</span></button>
            </div>
            <div class="calendar-weekdays">
              <span>一</span><span>二</span><span>三</span><span>四</span><span>五</span><span>六</span><span>日</span>
            </div>
            <div class="calendar-grid" id="calendarGrid"></div>
          </section>

          <section class="panel history-panel">
            <div class="panel-title-row">
              <span class="panel-title">历史日志</span>
              <span class="panel-count" id="historyCount"></span>
            </div>
            <div class="history-list" id="historyList"></div>
          </section>
        </aside>

        <section class="panel log-editor-panel">
          <div class="log-editor-head">
            <div>
              <div class="log-date-title" id="logDateTitle"></div>
              <div class="log-date-sub" id="logDateSub"></div>
            </div>
            <div class="save-status" id="logSaveStatus" data-state="idle"></div>
          </div>
          <textarea id="logContent" class="log-textarea" placeholder="记录今天的工作进展..." spellcheck="false"></textarea>
          <div class="log-editor-foot">
            <span>输入后自动保存到本机</span>
            <span id="logChars">0 字</span>
          </div>
        </section>

        <aside class="panel log-todo-panel">
          <div class="panel-title-row">
            <span class="panel-title">待办事项 <span class="panel-count" id="logTodoCount"></span></span>
            <button class="link-btn" type="button" data-action="goto-todos">查看全部</button>
          </div>
          <div class="log-todo-list" id="logTodoList"></div>
          <form class="log-todo-add" id="logTodoForm">
            <input id="logTodoInput" type="text" maxlength="120" placeholder="快速添加待办，回车保存" autocomplete="off">
            <button class="icon-btn icon-btn-sm" type="submit" aria-label="添加待办">${ICONS.plus}</button>
          </form>
        </aside>
      </div>`;

    refs = {
      calendarTitle: rootEl.querySelector('#calendarTitle'),
      calendarGrid: rootEl.querySelector('#calendarGrid'),
      historyCount: rootEl.querySelector('#historyCount'),
      historyList: rootEl.querySelector('#historyList'),
      logDateTitle: rootEl.querySelector('#logDateTitle'),
      logDateSub: rootEl.querySelector('#logDateSub'),
      logSaveStatus: rootEl.querySelector('#logSaveStatus'),
      logContent: rootEl.querySelector('#logContent'),
      logChars: rootEl.querySelector('#logChars'),
      logTodoCount: rootEl.querySelector('#logTodoCount'),
      logTodoList: rootEl.querySelector('#logTodoList'),
      logTodoForm: rootEl.querySelector('#logTodoForm'),
      logTodoInput: rootEl.querySelector('#logTodoInput'),
    };
  }

  async function flushPendingChanges() {
    const result = saveDebounced.flush();
    return result && typeof result.then === 'function' ? (await result) !== false : result !== false;
  }

  return {
    async mount(container) {
      controller = new AbortController();
      const { signal } = controller;

      selectedDate = todayKey();
      const today = parseDateKey(selectedDate);
      viewYear = today.getFullYear();
      viewMonth = today.getMonth() + 1;

      renderShell();
      container.replaceChildren(rootEl);

      rootEl.addEventListener('click', handleClick, { signal });
      rootEl.addEventListener('input', handleInput, { signal });
      rootEl.addEventListener('focusout', handleFocusOut, { signal });
      rootEl.addEventListener('submit', handleSubmit, { signal });

      await loadAll();
    },

    flushPendingChanges,

    async destroy(options = {}) {
      // 正常切换视图时落盘未保存内容；备份恢复/清空数据时丢弃未保存内容
      const shouldFlush = options.flush !== false;
      if (shouldFlush) await flushPendingChanges();
      saveDebounced.cancel();
      if (controller) {
        controller.abort();
        controller = null;
      }
      rootEl = null;
      refs = {};
      loadedUpdatedAt = null;
    },
  };
}
