/**
 * 工作笔记纯逻辑：HTML 摘要、标签解析、搜索筛选（便于单元测试）
 */

import { stripHtml, getNoteSnippet } from '../../core/note-content.js';

export { stripHtml, getNoteSnippet };

export const DEFAULT_CATEGORIES = ['工作', '学习', '灵感', '其他'];

/**
 * 解析标签输入（支持中英文逗号、分号、换行分隔）
 * @param {string|string[]} input 标签输入
 * @returns {string[]}
 */
export function parseTags(input, limit = 20) {
  const list = Array.isArray(input) ? input : String(input || '').split(/[,，;；\n]+/);
  const result = [];
  const seen = new Set();
  for (const raw of list) {
    const tag = String(raw || '').trim().replace(/^#+/, '').trim();
    if (!tag) continue;
    const key = tag.toLowerCase();
    if (seen.has(key)) continue;
    seen.add(key);
    result.push(tag);
    if (result.length >= limit) break;
  }
  return result;
}

export function availableTags(configured, notes) {
  const source = Array.isArray(configured) ? configured : notes.flatMap(note => note.tags || []);
  return parseTags(source, Infinity);
}

/** 将标签数组格式化为输入框显示文本 */
export function formatTags(tags) {
  return Array.isArray(tags) ? tags.join(', ') : '';
}

/** 获取笔记展示标题 */
export function getDisplayTitle(note) {
  const title = String(note?.title || '').trim();
  return title || '未命名笔记';
}

/**
 * 收集笔记中出现过的分类
 * @param {Array<object>} notes 笔记列表
 * @returns {string[]}
 */
export function collectCategories(notes) {
  const set = new Set();
  for (const note of notes || []) {
    const category = String(note?.category || '').trim();
    if (category) set.add(category);
  }
  return [...set].sort((a, b) => a.localeCompare(b, 'zh-CN'));
}

/**
 * 按关键字与分类筛选笔记，结果按更新时间倒序
 * - 笔记对象带 searchText（纯文本索引）时直接匹配 searchText，不解析 HTML
 * - 兼容仅带 content 的旧数据用于单元测试
 * @param {Array<object>} notes 笔记列表
 * @param {{ query?: string, category?: string }} [options] 筛选条件
 * @returns {Array<object>}
 */
export function filterNotes(notes, { query = '', category = 'all' } = {}) {
  const keyword = String(query || '').trim().toLowerCase();
  return [...(notes || [])]
    .filter((note) => {
      if (category !== 'all' && String(note.category || '') !== category) return false;
      if (!keyword) return true;
      const haystack =
        typeof note.searchText === 'string'
          ? note.searchText
          : [
              note.title || '',
              stripHtml(note.content),
              note.category || '',
              Array.isArray(note.tags) ? note.tags.join(' ') : '',
            ]
              .join(' ')
              .toLowerCase();
      return haystack.includes(keyword);
    })
    .sort((a, b) => {
      const diff = String(b.updatedAt || '').localeCompare(String(a.updatedAt || ''));
      return diff !== 0 ? diff : String(b.createdAt || '').localeCompare(String(a.createdAt || ''));
    });
}
