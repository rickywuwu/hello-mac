/**
 * 工作笔记光标/选区记忆（localStorage 轻量持久化）
 * 按笔记 ID 分别记录各自的光标/选区（纯文本起止偏移），并记录最后打开的笔记 ID。
 * 兼容旧版单笔记格式 { noteId, anchor, focus }，读取时自动迁移。
 */

export const NOTE_SELECTION_STORAGE_KEY = 'hello-note-selection-v1';

function resolveStorage(storage) {
  if (storage) return storage;
  try {
    return globalThis.localStorage || null;
  } catch {
    return null;
  }
}

function createEmptyState() {
  return { lastNoteId: '', selections: {} };
}

function normalizeEntry(entry) {
  if (!entry || typeof entry !== 'object') return null;
  const { anchor, focus } = entry;
  if (!Number.isInteger(anchor) || !Number.isInteger(focus) || anchor < 0 || focus < 0) return null;
  return { anchor, focus };
}

/**
 * 读取全部笔记的光标记忆状态
 * @param {Storage} [storage] 可注入的存储实现（默认 localStorage）
 * @returns {{ lastNoteId: string, selections: Record<string, { anchor: number, focus: number }> }}
 */
export function readNoteSelection(storage) {
  const store = resolveStorage(storage);
  if (!store) return createEmptyState();
  try {
    const raw = store.getItem(NOTE_SELECTION_STORAGE_KEY);
    if (!raw) return createEmptyState();
    const parsed = JSON.parse(raw);
    if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) return createEmptyState();

    // 兼容旧版单笔记格式：{ noteId, anchor, focus }
    if (typeof parsed.noteId === 'string' && !parsed.selections) {
      const state = createEmptyState();
      state.lastNoteId = parsed.noteId;
      const entry = normalizeEntry(parsed);
      if (parsed.noteId && entry) state.selections[parsed.noteId] = entry;
      return state;
    }

    const state = createEmptyState();
    state.lastNoteId = typeof parsed.lastNoteId === 'string' ? parsed.lastNoteId : '';
    const rawSelections =
      parsed.selections && typeof parsed.selections === 'object' && !Array.isArray(parsed.selections)
        ? parsed.selections
        : {};
    for (const [noteId, entry] of Object.entries(rawSelections)) {
      if (!noteId) continue;
      const normalized = normalizeEntry(entry);
      if (normalized) state.selections[noteId] = normalized;
    }
    return state;
  } catch {
    return createEmptyState();
  }
}

/**
 * 写入全部光标记忆状态
 * @param {{ lastNoteId?: string, selections?: Record<string, { anchor: number, focus: number }> }} state 状态
 * @param {Storage} [storage] 可注入的存储实现
 */
export function writeNoteSelection(state, storage) {
  const store = resolveStorage(storage);
  if (!store) return;
  try {
    const lastNoteId = typeof state?.lastNoteId === 'string' ? state.lastNoteId : '';
    const selections = {};
    const rawSelections =
      state?.selections && typeof state.selections === 'object' && !Array.isArray(state.selections)
        ? state.selections
        : {};
    for (const [noteId, entry] of Object.entries(rawSelections)) {
      if (!noteId) continue;
      const normalized = normalizeEntry(entry);
      if (normalized) selections[noteId] = normalized;
    }
    if (!lastNoteId && Object.keys(selections).length === 0) {
      store.removeItem(NOTE_SELECTION_STORAGE_KEY);
      return;
    }
    store.setItem(NOTE_SELECTION_STORAGE_KEY, JSON.stringify({ lastNoteId, selections }));
  } catch {
    // 忽略存储配额或隐私模式异常
  }
}

/**
 * 保存某条笔记的光标/选区，并把它设为最后打开的笔记（其他笔记记忆保持不变）
 * @param {string} noteId 笔记 ID
 * @param {number|null} anchor 选区锚点纯文本偏移
 * @param {number|null} focus 选区焦点纯文本偏移
 * @param {Storage} [storage] 可注入的存储实现
 * @returns {{ lastNoteId: string, selections: Record<string, { anchor: number, focus: number }> }}
 */
export function saveNoteSelection(noteId, anchor, focus, storage) {
  const state = readNoteSelection(storage);
  const id = String(noteId || '');
  if (!id) return state;
  state.lastNoteId = id;
  const entry = normalizeEntry({ anchor, focus });
  if (entry) state.selections[id] = entry;
  writeNoteSelection(state, storage);
  return state;
}

/**
 * 只更新最后打开的笔记 ID，保留所有笔记已有的光标记忆
 * @param {string} noteId 笔记 ID
 * @param {Storage} [storage] 可注入的存储实现
 * @returns {{ lastNoteId: string, selections: Record<string, { anchor: number, focus: number }> }}
 */
export function markLastNoteId(noteId, storage) {
  const state = readNoteSelection(storage);
  state.lastNoteId = String(noteId || '');
  writeNoteSelection(state, storage);
  return state;
}

/**
 * 获取某条笔记的光标/选区记忆
 * @param {string} noteId 笔记 ID
 * @param {Storage} [storage] 可注入的存储实现
 * @returns {{ anchor: number, focus: number }|null}
 */
export function getNoteSelection(noteId, storage) {
  const id = String(noteId || '');
  if (!id) return null;
  const state = readNoteSelection(storage);
  return state.selections[id] || null;
}

/**
 * 移除某条笔记的光标记忆（删除笔记时调用）
 * @param {string} noteId 笔记 ID
 * @param {Storage} [storage] 可注入的存储实现
 */
export function removeNoteSelection(noteId, storage) {
  const id = String(noteId || '');
  if (!id) return;
  const state = readNoteSelection(storage);
  delete state.selections[id];
  if (state.lastNoteId === id) state.lastNoteId = '';
  writeNoteSelection(state, storage);
}

/**
 * 清理已不存在笔记的光标记忆
 * @param {Iterable<string>|Set<string>} validNoteIds 仍存在的笔记 ID 集合
 * @param {Storage} [storage] 可注入的存储实现
 * @returns {{ lastNoteId: string, selections: Record<string, { anchor: number, focus: number }> }}
 */
export function pruneNoteSelections(validNoteIds, storage) {
  const keep = validNoteIds instanceof Set ? validNoteIds : new Set(Array.from(validNoteIds || []));
  const state = readNoteSelection(storage);
  let changed = false;
  for (const id of Object.keys(state.selections)) {
    if (!keep.has(id)) {
      delete state.selections[id];
      changed = true;
    }
  }
  if (state.lastNoteId && !keep.has(state.lastNoteId)) {
    state.lastNoteId = '';
    changed = true;
  }
  if (changed) writeNoteSelection(state, storage);
  return state;
}

/**
 * 清除所有光标记忆
 * @param {Storage} [storage] 可注入的存储实现
 */
export function clearNoteSelection(storage) {
  writeNoteSelection(createEmptyState(), storage);
}
