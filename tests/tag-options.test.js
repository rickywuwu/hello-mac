import test from 'node:test';
import assert from 'node:assert/strict';
import { availableTags } from '../src/features/notes/note-utils.js';

test('未配置标签时汇总旧笔记，移除后不重新加入', () => {
  const notes = [{ tags: ['项目', 'API'] }, { tags: ['api', '复盘'] }];
  assert.deepEqual(availableTags(null, notes), ['项目', 'API', '复盘']);
  assert.deepEqual(availableTags([], notes), []);
  assert.deepEqual(availableTags(['方案'], notes), ['方案']);
});

test('标签库不会在第 20 个标签后截断', () => {
  const tags = Array.from({ length: 32 }, (_, i) => '项目' + i);
  assert.deepEqual(availableTags(tags, []), tags);
});
