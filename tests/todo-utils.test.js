import test from 'node:test';
import assert from 'node:assert/strict';
import {
  sortTodos,
  filterTodos,
  getTodoStats,
  isOverdue,
  priorityLabel,
  normalizePriority,
  importanceLabel,
  normalizeImportance,
  computeQuickDue,
  QUICK_DUE_OPTIONS,
} from '../src/features/todos/todo-utils.js';
import { getDueInfo } from '../src/core/date.js';

test('priorityLabel 与 normalizePriority 容错', () => {
  assert.equal(priorityLabel('high'), '高');
  assert.equal(priorityLabel('unknown'), '中');
  assert.equal(normalizePriority('low'), 'low');
  assert.equal(normalizePriority(''), 'medium');
});

test('importanceLabel 与 normalizeImportance 容错', () => {
  assert.equal(importanceLabel('important'), '重要');
  assert.equal(importanceLabel('urgent'), '紧急');
  assert.equal(importanceLabel('normal'), '普通');
  assert.equal(importanceLabel('unknown'), '普通');
  assert.equal(normalizeImportance('urgent'), 'urgent');
  assert.equal(normalizeImportance(''), 'normal');
});

test('QUICK_DUE_OPTIONS 提供 5 个默认快捷时间', () => {
  assert.deepEqual(
    QUICK_DUE_OPTIONS.map((option) => [option.hours, option.label]),
    [
      [2, '2小时后'],
      [6, '6小时后'],
      [12, '12小时后'],
      [24, '1天后'],
      [168, '7天后'],
    ],
  );
});

test('computeQuickDue 按本地时间计算日期与时分', () => {
  const now = new Date(2026, 11, 29, 22, 30, 0);
  assert.deepEqual(computeQuickDue(2, now), { dueDate: '2026-12-30', dueTime: '00:30' });
  assert.deepEqual(computeQuickDue(6, now), { dueDate: '2026-12-30', dueTime: '04:30' });
  assert.deepEqual(computeQuickDue(12, now), { dueDate: '2026-12-30', dueTime: '10:30' });
  assert.deepEqual(computeQuickDue(24, now), { dueDate: '2026-12-30', dueTime: '22:30' });
  assert.deepEqual(computeQuickDue(168, now), { dueDate: '2027-01-05', dueTime: '22:30' });
});

test('getDueInfo 支持具体截止时间显示与逾期', () => {
  const now = new Date(2026, 11, 29, 10, 0, 0);
  assert.deepEqual(getDueInfo('2026-12-29', '2026-12-29', '18:00', now), {
    state: 'today',
    text: '今天 18:00 到期',
  });
  assert.deepEqual(getDueInfo('2026-12-30', '2026-12-29', '09:00', now), {
    state: 'tomorrow',
    text: '明天 09:00 到期',
  });
  assert.equal(getDueInfo('2026-12-29', '2026-12-29', '08:00', now).text, '已逾期 2 小时');
  assert.equal(getDueInfo('2026-12-29', '2026-12-29', '09:30', now).text, '已逾期 30 分钟');
  assert.equal(getDueInfo('2026-12-31', '2026-12-29', '09:30', now).text, '12月31日 09:30 到期');
  assert.equal(getDueInfo('2027-01-02', '2026-12-29', '09:30', now).text, '2027年1月2日 09:30 到期');
});

test('sortTodos 未完成在前，按优先级与截止日期排序', () => {
  const todos = [
    { id: 'a', completed: false, priority: 'low', dueDate: '', createdAt: '2026-12-01T00:00:00.000Z' },
    { id: 'b', completed: false, priority: 'high', dueDate: '2026-12-30', createdAt: '2026-12-02T00:00:00.000Z' },
    { id: 'c', completed: false, priority: 'high', dueDate: '2026-12-28', createdAt: '2026-12-03T00:00:00.000Z' },
    { id: 'd', completed: false, priority: 'medium', dueDate: '2026-12-29', createdAt: '2026-12-04T00:00:00.000Z' },
    { id: 'e', completed: true, priority: 'high', dueDate: '', completedAt: '2026-12-27T10:00:00.000Z' },
    { id: 'f', completed: true, priority: 'high', dueDate: '', completedAt: '2026-12-28T10:00:00.000Z' },
  ];
  assert.deepEqual(sortTodos(todos).map((todo) => todo.id), ['c', 'b', 'd', 'a', 'f', 'e']);
});

test('sortTodos 同一天内按具体时间排序', () => {
  const todos = [
    { id: 'late', completed: false, priority: 'high', dueDate: '2026-12-29', dueTime: '18:00' },
    { id: 'early', completed: false, priority: 'high', dueDate: '2026-12-29', dueTime: '09:00' },
  ];
  assert.deepEqual(sortTodos(todos).map((todo) => todo.id), ['early', 'late']);
});

test('filterTodos 按状态筛选', () => {
  const todos = [{ completed: true }, { completed: false }];
  assert.equal(filterTodos(todos, 'all').length, 2);
  assert.equal(filterTodos(todos, 'active').length, 1);
  assert.equal(filterTodos(todos, 'completed').length, 1);
  assert.equal(filterTodos(todos, 'active')[0].completed, false);
});

test('getTodoStats 与 isOverdue 统计', () => {
  const today = '2026-12-28';
  const todos = [
    { completed: false, dueDate: '2026-12-27' },
    { completed: false, dueDate: '2026-12-28' },
    { completed: false, dueDate: '' },
    { completed: true, dueDate: '2026-12-01' },
  ];
  assert.deepEqual(getTodoStats(todos, today), { total: 4, active: 3, completed: 1, overdue: 1, dueToday: 1 });
  assert.equal(isOverdue(todos[0], today), true);
  assert.equal(isOverdue(todos[1], today), false);
  assert.equal(isOverdue(todos[3], today), false);
});

test('isOverdue 带具体时间时按当前时刻判断', () => {
  const today = '2026-12-29';
  const now = new Date(2026, 11, 29, 10, 0, 0);
  assert.equal(isOverdue({ dueDate: today, dueTime: '09:00' }, today, now), true);
  assert.equal(isOverdue({ dueDate: today, dueTime: '18:00' }, today, now), false);
});
