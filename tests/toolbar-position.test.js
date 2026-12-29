import test from 'node:test';
import assert from 'node:assert/strict';
import { isMultiLineSelection, computeToolbarPlacement } from '../src/features/notes/toolbar-position.js';

const rect = (top, bottom, width = 120, height = bottom - top) => ({ top, bottom, width, height });

test('isMultiLineSelection 判断单行与多行选区', () => {
  // 同一行内的多个片段（如加粗与非加粗混选）仍视为单行
  assert.equal(isMultiLineSelection([rect(100, 126), rect(100, 126)]), false);
  // 跨两行
  assert.equal(isMultiLineSelection([rect(100, 126), rect(126, 152)]), true);
  // 自动换行形成多行矩形
  assert.equal(isMultiLineSelection([rect(100, 126, 360), rect(80, 100, 126, 20)]), true);
  // 忽略零宽/空矩形
  assert.equal(isMultiLineSelection([rect(100, 126), rect(100, 126, 0, 26), rect(100, 126, 0, 26)]), false);
  assert.equal(isMultiLineSelection([]), false);
  assert.equal(isMultiLineSelection(null), false);
});

test('单行选区默认显示在选区上方', () => {
  const result = computeToolbarPlacement({
    top: 300,
    bottom: 326,
    toolbarHeight: 40,
    viewportHeight: 900,
    multiLine: false,
  });
  assert.deepEqual(result, { top: 250, above: true, clamped: false });
});

test('多行选区默认显示在选区下方', () => {
  const result = computeToolbarPlacement({
    top: 300,
    bottom: 380,
    toolbarHeight: 40,
    viewportHeight: 900,
    multiLine: true,
  });
  assert.deepEqual(result, { top: 390, above: false, clamped: false });
});

test('单行选区上方空间不足时翻到下方', () => {
  const result = computeToolbarPlacement({
    top: 30,
    bottom: 56,
    toolbarHeight: 40,
    viewportHeight: 900,
    multiLine: false,
  });
  assert.deepEqual(result, { top: 66, above: false, clamped: false });
});

test('多行选区下方空间不足时翻到上方', () => {
  const result = computeToolbarPlacement({
    top: 760,
    bottom: 860,
    toolbarHeight: 40,
    viewportHeight: 900,
    multiLine: true,
  });
  assert.deepEqual(result, { top: 710, above: true, clamped: false });
});

test('上下空间都不足时选择空间更大的一侧并限制在视口内', () => {
  // 上方空间 20，下方空间 40，下方更大
  const belowPreferred = computeToolbarPlacement({
    top: 38,
    bottom: 800,
    toolbarHeight: 80,
    viewportHeight: 900,
    multiLine: true,
  });
  assert.equal(belowPreferred.above, false);
  assert.equal(belowPreferred.top, 810);
  assert.equal(belowPreferred.clamped, false);

  // 选区占满视口，最终位置被限制在 padding 处
  const clamped = computeToolbarPlacement({
    top: 0,
    bottom: 900,
    toolbarHeight: 80,
    viewportHeight: 900,
    multiLine: false,
  });
  assert.equal(clamped.top, 8);
  assert.equal(clamped.clamped, true);
});
