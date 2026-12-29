import test from 'node:test';
import assert from 'node:assert/strict';
import { validateBackup } from '../src/core/backup.js';

test('validateBackup 接受合法备份并统计数量', () => {
  const result = validateBackup({
    app: 'hello',
    version: '0.1.0',
    exportedAt: '2026-12-29T00:00:00.000Z',
    data: {
      logs: [{ date: '2026-12-28', content: '今日进展', updatedAt: '2026-12-28T10:00:00.000Z' }],
      notes: [{ id: 'n1', title: '笔记' }],
      todos: [{ id: 't1', title: '待办' }],
      deferred: [{ id: 'd1', url: 'https://example.com' }],
      settings: [{ key: 'theme', value: 'dark' }],
    },
  });
  assert.equal(result.ok, true);
  assert.deepEqual(result.summary, { logs: 1, notes: 1, todos: 1, deferred: 1, settings: 1 });
});

test('validateBackup 拒绝缺少仓库，避免恢复时误清空其他数据', () => {
  const result = validateBackup({ app: 'hello', data: { logs: [] } });
  assert.equal(result.ok, false);
});

test('validateBackup 拒绝非对象与错误的 app 标识', () => {
  assert.equal(validateBackup(null).ok, false);
  assert.equal(validateBackup([]).ok, false);
  assert.equal(validateBackup({ app: 'other', data: {} }).ok, false);
  assert.equal(validateBackup({ app: 'hello' }).ok, false);
  assert.equal(validateBackup({ app: 'hello', data: [] }).ok, false);
});

test('validateBackup 拒绝格式错误的仓库数据', () => {
  assert.equal(validateBackup({ app: 'hello', data: { logs: 'bad' } }).ok, false);
  assert.equal(validateBackup({ app: 'hello', data: { logs: [{ date: 'bad-date' }] } }).ok, false);
  assert.equal(validateBackup({ app: 'hello', data: { notes: [{ title: '缺少 id' }] } }).ok, false);
  assert.equal(validateBackup({ app: 'hello', data: { todos: [{ id: '' }] } }).ok, false);
  assert.equal(validateBackup({ app: 'hello', data: { logs: [], notes: [], todos: [], deferred: [{ id: 'd1' }], settings: [] } }).ok, true);
  assert.equal(validateBackup({ app: 'hello', data: { logs: [], notes: [], todos: [], deferred: [{ url: 'https://example.com' }], settings: [] } }).ok, false);
  assert.equal(validateBackup({ app: 'hello', data: { settings: [{ value: 'x' }] } }).ok, false);
  assert.equal(validateBackup({
    app: 'hello',
    data: {
      logs: [],
      notes: [{ id: 'n1' }, { id: 'n1' }],
      todos: [],
      deferred: [],
      settings: [],
    },
  }).ok, false);
});

function makeBackup(extra = {}) {
  return {
    app: 'hello',
    version: '0.1.0',
    exportedAt: '2026-12-29T00:00:00.000Z',
    data: {
      logs: [],
      notes: [{ id: 'n1', title: '笔记' }],
      todos: [],
      deferred: [],
      settings: [],
      ...extra,
    },
  };
}

test('备份校验兼容缺少 noteImages 的旧备份', () => {
  const result = validateBackup(makeBackup());
  assert.equal(result.ok, true);
  assert.equal(result.summary.noteImages, undefined);
});

test('备份校验支持 v2 的 noteImages 图片数据', () => {
  const payload = makeBackup({
    noteImages: [
      {
        id: 'img-1',
        noteId: 'n1',
        name: 'demo.png',
        mime: 'image/png',
        size: 5,
        dataUrl: 'data:image/png;base64,aGVsbG8=',
      },
    ],
  });
  const result = validateBackup(payload);
  assert.equal(result.ok, true);
  assert.equal(result.summary.noteImages, 1);

  const bad = validateBackup(makeBackup({ noteImages: [{ id: 'img-1', noteId: 'n1', dataUrl: 'oops' }] }));
  assert.equal(bad.ok, false);
});
