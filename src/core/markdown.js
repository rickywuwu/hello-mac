/**
 * Markdown 导出：macOS 版本使用 Tauri 原生文件 API 写入本地目录；浏览器预览
 * 仍保留 Chrome File System Access API。内容不上传，不请求外部资源。
 */

import * as repo from '../data/repository.js';
import { todayKey } from './date.js';
import {
  chooseDirectoryPath,
  ensureDirectory,
  getDownloadsPath,
  isDesktopRuntime,
  writeBinaryFile,
} from './desktop.js';

export const MARKDOWN_DIRECTORY_SETTING = 'markdownDirectoryHandle';
export const MARKDOWN_DIRECTORY_NAME_SETTING = 'markdownDirectoryName';
export const MARKDOWN_DIRECTORY_PATH_SETTING = 'markdownDirectoryPath';
export const MARKDOWN_DEFAULT_DIRECTORY = 'hello_backup';

function pathName(path) {
  return String(path || '').split(/[\\/]/).filter(Boolean).pop() || MARKDOWN_DEFAULT_DIRECTORY;
}

async function contentToBytes(content) {
  if (content instanceof Blob) return new Uint8Array(await content.arrayBuffer());
  return new TextEncoder().encode(String(content || ''));
}

class TauriWritable {
  constructor(path) {
    this.path = path;
    this.content = null;
  }

  async write(content) {
    this.content = await contentToBytes(content);
  }

  async close() {
    await writeBinaryFile(this.path, this.content || new Uint8Array());
  }
}

class TauriFileHandle {
  constructor(path) {
    this.path = path;
  }

  async createWritable() {
    return new TauriWritable(this.path);
  }
}

class TauriDirectoryHandle {
  constructor(path) {
    this.path = path;
    this.name = pathName(path);
  }

  async getDirectoryHandle(name) {
    const path = `${this.path.replace(/[\\/]+$/, '')}/${name}`;
    await ensureDirectory(path);
    return new TauriDirectoryHandle(path);
  }

  async getFileHandle(name) {
    return new TauriFileHandle(`${this.path.replace(/[\\/]+$/, '')}/${name}`);
  }
}

function hasDirectoryPicker() {
  return typeof window !== 'undefined' && typeof window.showDirectoryPicker === 'function';
}

async function writeFile(directory, filename, content, type = 'text/plain') {
  const fileHandle = await directory.getFileHandle(filename, { create: true });
  const writable = await fileHandle.createWritable();
  try {
    await writable.write(typeof content === 'string' ? new Blob([content], { type }) : content);
  } finally {
    await writable.close();
  }
}

async function getSubdirectory(directory, ...parts) {
  let current = directory;
  for (const part of parts.filter(Boolean)) {
    current = await current.getDirectoryHandle(part, { create: true });
  }
  return current;
}

async function hasWritePermission(handle, request = false) {
  if (!handle) return false;
  try {
    const options = { mode: 'readwrite' };
    if (typeof handle.queryPermission === 'function' && (await handle.queryPermission(options)) === 'granted') return true;
    if (request && typeof handle.requestPermission === 'function') {
      return (await handle.requestPermission(options)) === 'granted';
    }
  } catch {
    // 句柄失效或权限被撤销时，交给调用方重新选择目录。
  }
  return false;
}

/** 获取已保存的目录；没有权限时要求用户重新选择。 */
export async function getMarkdownDirectory({ forceChoose = false } = {}) {
  if (isDesktopRuntime()) {
    const savedPath = await repo.getSetting(MARKDOWN_DIRECTORY_PATH_SETTING, '');
    if (!forceChoose && savedPath) {
      await ensureDirectory(savedPath);
      return new TauriDirectoryHandle(savedPath);
    }

    const downloads = await getDownloadsPath();
    if (!forceChoose && downloads) {
      const defaultPath = `${downloads.replace(/[\\/]+$/, '')}/${MARKDOWN_DEFAULT_DIRECTORY}`;
      await ensureDirectory(defaultPath);
      await repo.setSetting(MARKDOWN_DIRECTORY_PATH_SETTING, defaultPath);
      await repo.setSetting(MARKDOWN_DIRECTORY_NAME_SETTING, MARKDOWN_DEFAULT_DIRECTORY);
      return new TauriDirectoryHandle(defaultPath);
    }
    const selectedPath = await chooseDirectoryPath();
    if (!selectedPath) {
      const error = new Error('已取消选择导出目录');
      error.name = 'AbortError';
      throw error;
    }
    const normalizedDownloads = downloads.replace(/[\\/]+$/, '');
    const normalizedSelected = selectedPath.replace(/[\\/]+$/, '');
    const directoryPath = normalizedSelected === normalizedDownloads
      ? `${normalizedDownloads}/${MARKDOWN_DEFAULT_DIRECTORY}`
      : normalizedSelected;
    await ensureDirectory(directoryPath);
    await repo.setSetting(MARKDOWN_DIRECTORY_PATH_SETTING, directoryPath);
    await repo.setSetting(MARKDOWN_DIRECTORY_NAME_SETTING, pathName(directoryPath));
    return new TauriDirectoryHandle(directoryPath);
  }

  if (!forceChoose) {
    const saved = await repo.getSetting(MARKDOWN_DIRECTORY_SETTING, null);
    if (await hasWritePermission(saved, true)) return saved;
  }
  if (!hasDirectoryPicker()) {
    throw new Error('当前 Chrome 不支持本地目录导出，请更新 Chrome 后重试');
  }
  // startIn 只能把选择器打开到 Downloads，最终目录仍需用户确认，这是浏览器的安全限制。
  const selectedDirectory = await window.showDirectoryPicker({
    id: 'hello-backup-directory',
    mode: 'readwrite',
    startIn: 'downloads',
  });
  // 选择 Downloads 根目录时，自动创建默认子目录；选择其他目录则尊重用户的自定义路径。
  const directory = ['Downloads', '下载', '下载内容'].includes(selectedDirectory.name)
    ? await selectedDirectory.getDirectoryHandle(MARKDOWN_DEFAULT_DIRECTORY, { create: true })
    : selectedDirectory;
  await repo.setSetting(MARKDOWN_DIRECTORY_SETTING, directory);
  await repo.setSetting(MARKDOWN_DIRECTORY_NAME_SETTING, directory.name || MARKDOWN_DEFAULT_DIRECTORY);
  return directory;
}

export async function getMarkdownDirectoryName() {
  if (isDesktopRuntime()) {
    const path = await repo.getSetting(MARKDOWN_DIRECTORY_PATH_SETTING, '');
    if (path) return pathName(path);
  }
  const handle = await repo.getSetting(MARKDOWN_DIRECTORY_SETTING, null);
  if (handle?.name) return handle.name;
  return repo.getSetting(MARKDOWN_DIRECTORY_NAME_SETTING, MARKDOWN_DEFAULT_DIRECTORY);
}

function safeSegment(value, fallback = '未命名') {
  const text = String(value || '').trim().replace(/[\\/:*?"<>|\u0000-\u001f]/g, '_');
  return text.slice(0, 80) || fallback;
}

function safeUrl(value) {
  const url = String(value || '').trim();
  if (/^(https?:|mailto:|chrome:|file:)/i.test(url)) return url;
  return '';
}

function dataUrlToBlob(dataUrl) {
  const match = String(dataUrl || '').match(/^data:([^;,]+)?(;base64)?,(.*)$/s);
  if (!match) return null;
  const mime = match[1] || 'application/octet-stream';
  if (match[2]) {
    const raw = atob(match[3]);
    const bytes = new Uint8Array(raw.length);
    for (let index = 0; index < raw.length; index += 1) bytes[index] = raw.charCodeAt(index);
    return new Blob([bytes], { type: mime });
  }
  return new Blob([decodeURIComponent(match[3])], { type: mime });
}

function extensionFromMime(mime) {
  const normalized = String(mime || '').toLowerCase();
  return normalized.includes('png') ? 'png' : normalized.includes('gif') ? 'gif' : normalized.includes('webp') ? 'webp' : 'jpg';
}

function inlineText(node) {
  return String(node?.textContent ?? node ?? '').replace(/\s+/g, ' ').trim();
}

async function convertImage(node, state) {
  const src = String(node.getAttribute('src') || '');
  const alt = inlineText(node.getAttribute('alt') || '图片');
  let blob = null;
  if (src.startsWith('hello-asset://')) {
    const assetId = src.slice('hello-asset://'.length);
    const asset = state.imagesById?.get(assetId);
    if (asset?.blob) blob = asset.blob;
    else if (asset?.dataUrl) blob = dataUrlToBlob(asset.dataUrl);
  } else if (src.startsWith('data:')) {
    blob = dataUrlToBlob(src);
  }
  if (blob) {
    const filename = `${safeSegment(state.noteId, 'note')}-${state.imageIndex++}.${extensionFromMime(blob.type)}`;
    await writeFile(state.attachmentsDirectory, filename, blob, blob.type);
    return `![${alt}](${state.attachmentPrefix}/${filename})`;
  }
  if (src.startsWith('blob:')) return `[图片：${alt}（当前页面临时图片未导出）]`;
  const url = safeUrl(src);
  return url ? `[图片：${alt}（原图地址：${url}）]` : `[图片：${alt}]`;
}

async function inlineMarkdown(node, state) {
  if (node.nodeType === Node.TEXT_NODE) return node.nodeValue || '';
  if (node.nodeType !== Node.ELEMENT_NODE) return '';
  const tag = node.tagName.toLowerCase();
  if (tag === 'br') return '\n';
  if (tag === 'img') return convertImage(node, state);
  const children = async () => {
    const parts = [];
    for (const child of node.childNodes) parts.push(await inlineMarkdown(child, state));
    return parts.join('');
  };
  const content = await children();
  if (tag === 'strong' || tag === 'b') return `**${content.trim()}**`;
  if (tag === 'em' || tag === 'i') return `*${content.trim()}*`;
  if (tag === 's' || tag === 'del' || tag === 'strike') return `~~${content.trim()}~~`;
  if (tag === 'code') return `\`${content.replace(/`/g, '\\`').trim()}\``;
  if (tag === 'a') {
    const url = safeUrl(node.getAttribute('href'));
    return url ? `[${content.trim() || url}](${url})` : content;
  }
  return content;
}

async function convertList(node, state, ordered = false) {
  const lines = [];
  const items = [...node.children].filter((child) => child.tagName.toLowerCase() === 'li');
  for (let index = 0; index < items.length; index += 1) {
    const item = items[index];
    const nested = [...item.children].find((child) => ['ul', 'ol'].includes(child.tagName.toLowerCase()));
    const fragments = [];
    for (const child of item.childNodes) {
      if (child === nested) continue;
      fragments.push(await inlineMarkdown(child, state));
    }
    lines.push(`${ordered ? `${index + 1}.` : '-'} ${fragments.join('').replace(/\s+/g, ' ').trim()}`);
    if (nested) lines.push(await convertList(nested, state, nested.tagName.toLowerCase() === 'ol'));
  }
  return lines.join('\n');
}

async function convertTable(node, state) {
  const rows = [...node.querySelectorAll('tr')];
  if (rows.length === 0) return '';
  const values = rows.map((row) =>
    [...row.children].map((cell) => inlineText(cell).replace(/\|/g, '\\|').replace(/\n/g, ' ')),
  );
  const width = Math.max(...values.map((row) => row.length), 1);
  const normalized = values.map((row) => [...row, ...Array(width - row.length).fill('')]);
  const lines = [`| ${normalized[0].join(' | ')} |`, `| ${normalized[0].map(() => '---').join(' | ')} |`];
  for (const row of normalized.slice(1)) lines.push(`| ${row.join(' | ')} |`);
  return lines.join('\n');
}

async function blockMarkdown(node, state) {
  if (node.nodeType === Node.TEXT_NODE) return node.nodeValue?.trim() || '';
  if (node.nodeType !== Node.ELEMENT_NODE) return '';
  const tag = node.tagName.toLowerCase();
  if (/^h[1-6]$/.test(tag)) return `${'#'.repeat(Number(tag.slice(1)))} ${(await inlineMarkdown(node, state)).trim()}`;
  if (tag === 'pre') {
    const code = node.textContent || '';
    return `\`\`\`\n${code.replace(/\n+$/g, '')}\n\`\`\``;
  }
  if (tag === 'ul' || tag === 'ol') return convertList(node, state, tag === 'ol');
  if (tag === 'table') return convertTable(node, state);
  if (tag === 'blockquote') {
    const content = (await inlineMarkdown(node, state)).trim();
    return content.split('\n').map((line) => `> ${line}`).join('\n');
  }
  const content = (await inlineMarkdown(node, state)).trim();
  return content;
}

async function htmlToMarkdown(html, state) {
  if (typeof DOMParser === 'undefined') return String(html || '').replace(/<[^>]+>/g, '').trim();
  const document = new DOMParser().parseFromString(String(html || ''), 'text/html');
  const blocks = [];
  for (const child of document.body.childNodes) {
    const converted = await blockMarkdown(child, state);
    if (converted) blocks.push(converted);
  }
  return blocks.join('\n\n').replace(/\n{3,}/g, '\n\n').trim();
}

function formatLog(log) {
  const content = String(log.content || '').trim();
  return `# 工作日志 · ${log.date}\n\n${content || '（无内容）'}\n`;
}

function formatNote(note, body) {
  const title = String(note.title || '').trim() || '未命名笔记';
  const meta = [
    note.category ? `分类：${note.category}` : '',
    Array.isArray(note.tags) && note.tags.length ? `标签：${note.tags.join('、')}` : '',
    note.updatedAt ? `更新时间：${note.updatedAt}` : '',
  ].filter(Boolean);
  return `# ${title}\n\n${meta.map((item) => `> ${item}`).join('\n')}${meta.length ? '\n\n' : ''}${body || '（无正文）'}\n`;
}

function formatTodos(todos) {
  const priority = { high: '高', medium: '中', low: '低' };
  const importance = { important: '重要', urgent: '紧急' };
  const sorted = [...todos].sort((a, b) => Number(a.completed) - Number(b.completed) || String(a.dueDate || '').localeCompare(String(b.dueDate || '')));
  const lines = ['# TodoList', ''];
  if (sorted.length === 0) lines.push('暂无待办。');
  for (const todo of sorted) {
    const due = todo.dueDate ? ` · 截止：${todo.dueDate}${todo.dueTime ? ` ${todo.dueTime}` : ''}` : '';
    const level = importance[todo.importance] ? ` · ${importance[todo.importance]}` : '';
    lines.push(`- [${todo.completed ? 'x' : ' '}] ${todo.title}（${priority[todo.priority] || '中'}优先级${level}${due}）`);
  }
  return `${lines.join('\n')}\n`;
}

function formatDeferred(items) {
  const lines = ['# 稍后阅读', ''];
  if (items.length === 0) lines.push('暂无稍后阅读。');
  for (const item of items) {
    const title = String(item.title || item.url || '未命名');
    const url = safeUrl(item.url);
    lines.push(url ? `- [${title}](${url})` : `- ${title}`);
  }
  return `${lines.join('\n')}\n`;
}

/** 将全部业务数据导出为可读的 Markdown 文件和一份 JSON 备份。 */
export async function exportMarkdown({ payload = null, forceChoose = false } = {}) {
  const data = payload || (await repo.exportBackup());
  const directory = await getMarkdownDirectory({ forceChoose });
  const attachmentsDirectory = await getSubdirectory(directory, 'attachments');

  for (const log of data.data.logs || []) {
    const monthDirectory = await getSubdirectory(directory, '工作日志', log.date.slice(0, 4), log.date.slice(5, 7));
    await writeFile(monthDirectory, `${log.date}.md`, formatLog(log));
  }

  const imagesById = new Map((data.data.noteImages || []).map((image) => [image.id, image]));
  for (const note of data.data.notes || []) {
    const category = safeSegment(note.category, '未分类');
    const noteDirectory = await getSubdirectory(directory, '工作笔记', category);
    const state = {
      noteId: note.id,
      imageIndex: 0,
      attachmentsDirectory,
      attachmentPrefix: '../../attachments',
      imagesById,
    };
    const body = await htmlToMarkdown(note.content, state);
    const filename = `${safeSegment(note.title, `note-${note.id}`)}-${String(note.id).slice(0, 8)}.md`;
    await writeFile(noteDirectory, filename, formatNote(note, body));
  }

  await writeFile(directory, 'TodoList.md', formatTodos(data.data.todos || []));
  await writeFile(directory, 'Bookmarks.md', formatDeferred(data.data.deferred || []));
  const backupDirectory = await getSubdirectory(directory, 'backups');
  const timestamp = new Date().toISOString().replace(/[:.]/g, '-');
  await writeFile(backupDirectory, `hello-backup-${timestamp}.json`, JSON.stringify(data, null, 2), 'application/json');
  await writeFile(
    directory,
    'README.md',
    `# Hello 工作数据\n\n导出日期：${todayKey()}\n\n- 工作日志：按年份和月份保存于「工作日志」\n- 工作笔记：按分类保存于「工作笔记」\n- 待办事项：TodoList.md\n- 稍后阅读：Bookmarks.md\n- 完整恢复备份：backups/\n- 富文本内的本地图片：attachments/\n`,
  );
  await repo.setSetting('markdownExportedAt', new Date().toISOString());
  return { directoryName: directory.name || MARKDOWN_DEFAULT_DIRECTORY, payload: data };
}
