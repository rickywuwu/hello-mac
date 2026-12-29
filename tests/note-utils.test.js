import test from 'node:test';
import assert from 'node:assert/strict';
import {
  stripHtml,
  getNoteSnippet,
  parseTags,
  formatTags,
  filterNotes,
  collectCategories,
  getDisplayTitle,
} from '../src/features/notes/note-utils.js';

test('stripHtml 去除标签并还原实体', () => {
  assert.equal(stripHtml('<p>Hello <strong>World</strong></p><p>第二行&nbsp;&amp;更多</p>'), 'Hello World 第二行 &更多');
  assert.equal(stripHtml('<script>alert(1)</script><p>安全文本</p>'), '安全文本');
  assert.equal(stripHtml(''), '');
  assert.equal(stripHtml(null), '');
});

test('getNoteSnippet 截断过长正文', () => {
  assert.equal(getNoteSnippet('<p>短内容</p>', 10), '短内容');
  const long = getNoteSnippet(`<p>${'字'.repeat(100)}</p>`, 20);
  assert.equal(long.endsWith('…'), true);
  assert.equal(long.length, 21);
});

test('parseTags 去重并支持中英文分隔符', () => {
  assert.deepEqual(parseTags('方案, 复盘，方案；#标签\n重点'), ['方案', '复盘', '标签', '重点']);
  assert.deepEqual(parseTags(['a', 'A', ' b ']), ['a', 'b']);
  assert.deepEqual(parseTags(''), []);
});

test('formatTags 与 getDisplayTitle', () => {
  assert.equal(formatTags(['工作', '复盘']), '工作, 复盘');
  assert.equal(formatTags(null), '');
  assert.equal(getDisplayTitle({ title: '  ' }), '未命名笔记');
  assert.equal(getDisplayTitle({ title: '项目方案' }), '项目方案');
});

test('filterNotes 支持关键字、分类与排序', () => {
  const notes = [
    {
      id: '1',
      title: '周报模板',
      content: '<p>本周完成登录模块</p>',
      category: '工作',
      tags: ['周报'],
      updatedAt: '2026-12-26T10:00:00.000Z',
      createdAt: '2026-12-20T10:00:00.000Z',
    },
    {
      id: '2',
      title: 'Vue 学习',
      content: '<p>Composition API 笔记</p>',
      category: '学习',
      tags: ['前端', 'Vue'],
      updatedAt: '2026-12-28T10:00:00.000Z',
      createdAt: '2026-12-21T10:00:00.000Z',
    },
    {
      id: '3',
      title: '灵感',
      content: '<p>做一个离线工作台</p>',
      category: '',
      tags: [],
      updatedAt: '2026-12-27T10:00:00.000Z',
      createdAt: '2026-12-22T10:00:00.000Z',
    },
  ];

  assert.deepEqual(filterNotes(notes).map((note) => note.id), ['2', '3', '1']);
  assert.deepEqual(filterNotes(notes, { query: '登录' }).map((note) => note.id), ['1']);
  assert.deepEqual(filterNotes(notes, { query: 'vue' }).map((note) => note.id), ['2']);
  assert.deepEqual(filterNotes(notes, { category: '学习' }).map((note) => note.id), ['2']);
  assert.deepEqual(filterNotes(notes, { category: '' }).map((note) => note.id), ['3']);
  assert.deepEqual(filterNotes(notes, { query: '不存在' }), []);
});

test('collectCategories 去重排序', () => {
  const notes = [{ category: '工作' }, { category: '学习' }, { category: '工作' }, { category: '' }];
  assert.deepEqual(collectCategories(notes), ['工作', '学习']);
  assert.deepEqual(collectCategories(null), []);
});
