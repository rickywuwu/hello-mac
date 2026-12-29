import test from 'node:test';
import assert from 'node:assert/strict';
import {
  toDateKey,
  parseDateKey,
  addDays,
  shiftMonth,
  formatChineseDate,
  formatShortDate,
  getMonthCells,
  getDueInfo,
  relativeTime,
} from '../src/core/date.js';

test('toDateKey 使用本地日期而非 UTC', () => {
  assert.equal(toDateKey(new Date(2026, 11, 28, 23, 30)), '2026-12-28');
  assert.equal(toDateKey(new Date(2026, 0, 1, 0, 5)), '2026-01-01');
});

test('parseDateKey 校验合法性', () => {
  assert.equal(parseDateKey('2026-12-28').getDate(), 28);
  assert.equal(parseDateKey('2026-02-30'), null);
  assert.equal(parseDateKey('not-a-date'), null);
  assert.equal(parseDateKey(null), null);
});

test('addDays 与 shiftMonth 正确处理跨月跨年', () => {
  assert.equal(addDays('2026-12-31', 1), '2027-01-01');
  assert.equal(addDays('2026-03-01', -1), '2026-02-28');
  assert.deepEqual(shiftMonth(2026, 12, 1), { year: 2027, month: 1 });
  assert.deepEqual(shiftMonth(2026, 1, -1), { year: 2025, month: 12 });
});

test('formatChineseDate 与 formatShortDate 输出中文日期', () => {
  assert.equal(formatChineseDate('2026-12-28'), '2026年12月28日 星期一');
  assert.equal(formatShortDate('2026-12-28'), '12月28日 周一');
  assert.equal(formatShortDate('2026-12-28', false), '12月28日');
  assert.equal(formatChineseDate('bad'), '');
});

test('getMonthCells 生成周一开头的 42 格月历', () => {
  const cells = getMonthCells(2026, 12);
  assert.equal(cells.length, 42);
  // 2026-12-01 是星期二，周一开头则第一格为 2026-11-30
  assert.equal(cells[0].dateKey, '2026-11-30');
  assert.equal(cells[0].inMonth, false);
  assert.equal(cells.filter((cell) => cell.inMonth).length, 31);
  assert.equal(cells[1].dateKey, '2026-12-01');
});

test('getDueInfo 返回逾期、今天、明天、未来状态', () => {
  const today = '2026-12-28';
  assert.deepEqual(getDueInfo('', today), { state: 'none', text: '' });
  assert.equal(getDueInfo('2026-12-26', today).state, 'overdue');
  assert.equal(getDueInfo('2026-12-26', today).text, '已逾期 2 天');
  assert.equal(getDueInfo('2026-12-27', today).text, '昨天到期');
  assert.equal(getDueInfo('2026-12-28', today).state, 'today');
  assert.equal(getDueInfo('2026-12-29', today).state, 'tomorrow');
  assert.equal(getDueInfo('2027-01-02', today).text, '2027年1月2日到期');
});

test('relativeTime 输出友好的相对时间', () => {
  const now = new Date('2026-12-28T12:00:00');
  assert.equal(relativeTime(new Date('2026-12-28T11:59:30').toISOString(), now), '刚刚');
  assert.equal(relativeTime(new Date('2026-12-28T11:50:00').toISOString(), now), '10 分钟前');
  assert.equal(relativeTime(new Date('2026-12-28T09:00:00').toISOString(), now), '3 小时前');
  assert.equal(relativeTime(new Date('2026-12-27T12:00:00').toISOString(), now), '昨天');
  assert.equal(relativeTime(new Date('2026-12-25T12:00:00').toISOString(), now), '3 天前');
  assert.equal(relativeTime(new Date('2026-12-20T12:00:00').toISOString(), now), '12月20日');
});
