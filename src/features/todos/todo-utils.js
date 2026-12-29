/**
 * 待办事项纯逻辑：优先级、重要程度、快捷截止时间、排序、筛选、统计（便于单元测试）
 */

import { todayKey, toDateKey, pad2 } from '../../core/date.js';

export const PRIORITY_RANK = { high: 0, medium: 1, low: 2 };
export const PRIORITY_LABELS = { high: '高', medium: '中', low: '低' };
export const PRIORITY_OPTIONS = [
  { value: 'low', label: '低' },
  { value: 'medium', label: '中' },
  { value: 'high', label: '高' },
];

export const IMPORTANCE_LABELS = { normal: '普通', important: '重要', urgent: '紧急' };
export const IMPORTANCE_OPTIONS = [
  { value: 'normal', label: '普通' },
  { value: 'important', label: '重要' },
  { value: 'urgent', label: '紧急' },
];

/** 快捷截止时间选项：用户点击后直接按当前时间推算具体日期与时间 */
export const QUICK_DUE_OPTIONS = [
  { hours: 2, label: '2小时后' },
  { hours: 6, label: '6小时后' },
  { hours: 12, label: '12小时后' },
  { hours: 24, label: '1天后' },
  { hours: 168, label: '7天后' },
];

/** 优先级中文标签 */
export function priorityLabel(priority) {
  return PRIORITY_LABELS[priority] || PRIORITY_LABELS.medium;
}

/** 规范化优先级 */
export function normalizePriority(priority) {
  return ['high', 'medium', 'low'].includes(priority) ? priority : 'medium';
}

/** 重要程度中文标签 */
export function importanceLabel(importance) {
  return IMPORTANCE_LABELS[importance] || IMPORTANCE_LABELS.normal;
}

/** 规范化重要程度 */
export function normalizeImportance(importance) {
  return ['normal', 'important', 'urgent'].includes(importance) ? importance : 'normal';
}

/**
 * 根据当前时间与小时数计算快捷截止的本地日期和时间
 * @param {number} hours 偏移小时数
 * @param {Date} [now] 当前时间，便于测试注入
 * @returns {{ dueDate: string, dueTime: string }}
 */
export function computeQuickDue(hours, now = new Date()) {
  const base = now instanceof Date ? now : new Date(now);
  const target = new Date(base.getTime() + Number(hours || 0) * 60 * 60 * 1000);
  return {
    dueDate: toDateKey(target),
    dueTime: `${pad2(target.getHours())}:${pad2(target.getMinutes())}`,
  };
}

/**
 * 取待办截止时间排序键：有具体时间时优先于当天仅日期
 * @param {object} todo 待办
 * @returns {string}
 */
function dueSortKey(todo) {
  if (!todo?.dueDate) return '';
  return `${todo.dueDate}T${todo.dueTime || '23:59'}`;
}

/**
 * 待办排序：未完成在前；未完成按优先级、截止日期/时间（无截止日期靠后）、创建时间排序；
 * 已完成按完成时间倒序排在最前（整体位于未完成之后）
 * @param {Array<object>} list 待办列表
 * @returns {Array<object>}
 */
export function sortTodos(list) {
  const rank = PRIORITY_RANK;
  return [...(list || [])].sort((a, b) => {
    if (Boolean(a.completed) !== Boolean(b.completed)) return a.completed ? 1 : -1;
    if (a.completed && b.completed) {
      return String(b.completedAt || '').localeCompare(String(a.completedAt || ''));
    }
    const priorityDiff = (rank[a.priority] ?? rank.medium) - (rank[b.priority] ?? rank.medium);
    if (priorityDiff !== 0) return priorityDiff;
    const dueA = dueSortKey(a);
    const dueB = dueSortKey(b);
    if (dueA !== dueB) {
      if (!dueA) return 1;
      if (!dueB) return -1;
      return dueA.localeCompare(dueB);
    }
    return String(a.createdAt || '').localeCompare(String(b.createdAt || ''));
  });
}

/**
 * 按状态筛选待办
 * @param {Array<object>} list 待办列表
 * @param {'all'|'active'|'completed'} filter 筛选条件
 * @returns {Array<object>}
 */
export function filterTodos(list, filter = 'all') {
  if (filter === 'active') return (list || []).filter((todo) => !todo.completed);
  if (filter === 'completed') return (list || []).filter((todo) => todo.completed);
  return [...(list || [])];
}

/**
 * 判断待办是否逾期
 * @param {object} todo 待办
 * @param {string} [today] 今天日期键
 * @param {Date} [now] 当前时间，便于测试注入
 * @returns {boolean}
 */
export function isOverdue(todo, today = todayKey(), now = new Date()) {
  if (!todo || todo.completed || !todo.dueDate) return false;
  if (todo.dueTime) {
    // 带具体时间的待办按当前时刻判断是否已过截止时间
    const due = new Date(`${todo.dueDate}T${todo.dueTime}:00`);
    if (!Number.isNaN(due.getTime())) return now.getTime() > due.getTime();
  }
  return Boolean(todo.dueDate && todo.dueDate < today);
}

/**
 * 统计待办数据
 * @param {Array<object>} list 待办列表
 * @param {string} [today] 今天日期键
 * @param {Date} [now] 当前时间，便于测试注入
 */
export function getTodoStats(list, today = todayKey(), now = new Date()) {
  const items = list || [];
  const active = items.filter((todo) => !todo.completed);
  return {
    total: items.length,
    active: active.length,
    completed: items.length - active.length,
    overdue: active.filter((todo) => isOverdue(todo, today, now)).length,
    dueToday: active.filter((todo) => todo.dueDate === today).length,
  };
}
