import test from 'node:test';
import assert from 'node:assert/strict';
import {
  NOTE_SELECTION_STORAGE_KEY,
  readNoteSelection,
  writeNoteSelection,
  saveNoteSelection,
  markLastNoteId,
  getNoteSelection,
  removeNoteSelection,
  pruneNoteSelections,
  clearNoteSelection,
} from '../src/features/notes/note-selection.js';

function createStorage() {
  const map = new Map();
  return {
    getItem: (key) => (map.has(key) ? map.get(key) : null),
    setItem: (key, value) => map.set(key, String(value)),
    removeItem: (key) => map.delete(key),
  };
}

test('按笔记 ID 分别保存各自的光标/选区', () => {
  const storage = createStorage();
  saveNoteSelection('note-1', 3, 3, storage);
  saveNoteSelection('note-2', 10, 15, storage);
  const state = readNoteSelection(storage);
  assert.equal(state.lastNoteId, 'note-2');
  assert.deepEqual(state.selections['note-1'], { anchor: 3, focus: 3 });
  assert.deepEqual(state.selections['note-2'], { anchor: 10, focus: 15 });
  assert.deepEqual(getNoteSelection('note-1', storage), { anchor: 3, focus: 3 });
  assert.equal(getNoteSelection('missing', storage), null);
});

test('markLastNoteId 只更新最后笔记，不清空任何笔记的光标记忆', () => {
  const storage = createStorage();
  saveNoteSelection('note-1', 2, 8, storage);
  saveNoteSelection('note-2', 5, 5, storage);
  markLastNoteId('note-1', storage);
  const state = readNoteSelection(storage);
  assert.equal(state.lastNoteId, 'note-1');
  assert.deepEqual(state.selections['note-1'], { anchor: 2, focus: 8 });
  assert.deepEqual(state.selections['note-2'], { anchor: 5, focus: 5 });
});

test('兼容旧版单笔记 { noteId, anchor, focus } 存储格式', () => {
  const storage = createStorage();
  storage.setItem(
    NOTE_SELECTION_STORAGE_KEY,
    JSON.stringify({ noteId: 'legacy-note', anchor: 4, focus: 4 }),
  );
  const state = readNoteSelection(storage);
  assert.equal(state.lastNoteId, 'legacy-note');
  assert.deepEqual(state.selections['legacy-note'], { anchor: 4, focus: 4 });
  // 写入新笔记后旧笔记记忆仍保留
  saveNoteSelection('note-new', 1, 2, storage);
  assert.deepEqual(getNoteSelection('legacy-note', storage), { anchor: 4, focus: 4 });
  assert.equal(readNoteSelection(storage).lastNoteId, 'note-new');
});

test('非法或损坏的存储内容安全降级', () => {
  const storage = createStorage();
  assert.deepEqual(readNoteSelection(storage), { lastNoteId: '', selections: {} });
  storage.setItem(NOTE_SELECTION_STORAGE_KEY, 'not-json');
  assert.deepEqual(readNoteSelection(storage), { lastNoteId: '', selections: {} });
  storage.setItem(
    NOTE_SELECTION_STORAGE_KEY,
    JSON.stringify({
      lastNoteId: 'n1',
      selections: { n1: { anchor: -1, focus: 'x' }, n2: { anchor: 1, focus: 2 }, n3: null },
    }),
  );
  assert.deepEqual(readNoteSelection(storage), {
    lastNoteId: 'n1',
    selections: { n2: { anchor: 1, focus: 2 } },
  });
});

test('删除笔记时只移除该笔记记忆并清理最后笔记指针', () => {
  const storage = createStorage();
  saveNoteSelection('note-1', 1, 1, storage);
  saveNoteSelection('note-2', 4, 6, storage);
  removeNoteSelection('note-2', storage);
  const state = readNoteSelection(storage);
  assert.equal(state.lastNoteId, '');
  assert.deepEqual(state.selections, { 'note-1': { anchor: 1, focus: 1 } });
});

test('pruneNoteSelections 清理不存在笔记的记忆与无效 lastNoteId', () => {
  const storage = createStorage();
  saveNoteSelection('keep', 2, 2, storage);
  saveNoteSelection('gone', 5, 5, storage);
  const state = pruneNoteSelections(['keep'], storage);
  assert.equal(state.lastNoteId, '');
  assert.deepEqual(Object.keys(state.selections), ['keep']);
  assert.deepEqual(readNoteSelection(storage).selections, { keep: { anchor: 2, focus: 2 } });
});

test('clearNoteSelection 清除全部记忆', () => {
  const storage = createStorage();
  saveNoteSelection('note-1', 0, 0, storage);
  clearNoteSelection(storage);
  assert.deepEqual(readNoteSelection(storage), { lastNoteId: '', selections: {} });
  assert.equal(storage.getItem(NOTE_SELECTION_STORAGE_KEY), null);
});
