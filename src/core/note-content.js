/**
 * 笔记内容纯逻辑：HTML 纯文本化、摘要与搜索索引、图片资源引用、DataURL/Blob 转换
 */

export const NOTE_ASSET_PREFIX = 'hello-asset://';
const ASSET_REF_REGEX = /hello-asset:\/\/([A-Za-z0-9_-]+)/g;

/**
 * 去除 HTML 标签并还原常见实体，得到纯文本
 * @param {string} html HTML 字符串
 * @returns {string}
 */
export function stripHtml(html) {
  return String(html || '')
    .replace(/<(script|style)[^>]*>[\s\S]*?<\/\1>/gi, ' ')
    .replace(/<(br|\/p|\/div|\/li|\/h[1-6]|\/tr|\/blockquote|\/pre)[^>]*>/gi, ' ')
    .replace(/<[^>]+>/g, ' ')
    .replace(/&nbsp;/gi, ' ')
    .replace(/&lt;/gi, '<')
    .replace(/&gt;/gi, '>')
    .replace(/&quot;/gi, '"')
    .replace(/&#39;|&apos;/gi, "'")
    .replace(/&amp;/gi, '&')
    .replace(/\s+/g, ' ')
    .trim();
}

/**
 * 生成笔记摘要
 * @param {string} html 笔记 HTML
 * @param {number} [maxLength=80] 最大长度
 * @returns {string}
 */
export function getNoteSnippet(html, maxLength = 80) {
  const text = stripHtml(html);
  if (text.length <= maxLength) return text;
  return `${text.slice(0, maxLength).trim()}…`;
}

/**
 * 构建列表摘要与纯文本搜索索引
 * - summary：列表卡片展示的短摘要（纯文本）
 * - searchText：小写纯文本索引，含标题、分类、标签与正文，不包含 HTML 标签与图片 Base64
 * @param {{ title?: string, category?: string, tags?: string[], content?: string }} note 笔记字段
 * @param {{ summaryLength?: number }} [options] 配置
 * @returns {{ summary: string, searchText: string }}
 */
export function buildNoteIndex({ title = '', category = '', tags = [], content = '' } = {}, { summaryLength = 90 } = {}) {
  const plainText = stripHtml(content);
  const summary =
    plainText.length > summaryLength ? `${plainText.slice(0, summaryLength).trim()}…` : plainText;
  const tagText = Array.isArray(tags) ? tags.join(' ') : String(tags || '');
  const searchText = [title, category, tagText, plainText]
    .join(' ')
    .toLowerCase()
    .replace(/\s+/g, ' ')
    .trim();
  return { summary, searchText };
}

/**
 * 提取 HTML 中引用的笔记图片资源 ID
 * @param {string} html 笔记 HTML
 * @returns {Set<string>}
 */
export function extractNoteAssetIds(html) {
  const ids = new Set();
  const text = String(html || '');
  ASSET_REF_REGEX.lastIndex = 0;
  let match = ASSET_REF_REGEX.exec(text);
  while (match) {
    ids.add(match[1]);
    match = ASSET_REF_REGEX.exec(text);
  }
  ASSET_REF_REGEX.lastIndex = 0;
  return ids;
}

/**
 * 替换 HTML 中的笔记图片资源引用
 * @param {string} html 笔记 HTML
 * @param {(assetId: string) => string|undefined} replacer 返回替换文本，返回 undefined 保留原引用
 * @returns {string}
 */
export function replaceNoteAssetRefs(html, replacer) {
  return String(html || '').replace(ASSET_REF_REGEX, (match, assetId) => {
    const replacement = replacer(assetId);
    return typeof replacement === 'string' ? replacement : match;
  });
}

/**
 * 将 DataURL 转为 Blob（用于旧笔记内联图片迁移）
 * @param {string} dataUrl data:image/...;base64,... 或 URL 编码形式
 * @returns {Blob|null}
 */
export function dataUrlToBlob(dataUrl) {
  const match = String(dataUrl || '').match(/^data:([^;,]+)?(;base64)?,(.*)$/s);
  if (!match) return null;
  const mime = match[1] || 'application/octet-stream';
  try {
    if (match[2]) {
      const binary = atob(match[3]);
      const bytes = new Uint8Array(binary.length);
      for (let index = 0; index < binary.length; index += 1) bytes[index] = binary.charCodeAt(index);
      return new Blob([bytes], { type: mime });
    }
    return new Blob([decodeURIComponent(match[3])], { type: mime });
  } catch {
    return null;
  }
}

/**
 * 将 Blob 转为 DataURL（用于 JSON 备份导出）
 * @param {Blob} blob Blob 对象
 * @returns {Promise<string>}
 */
export async function blobToDataUrl(blob) {
  if (typeof FileReader !== 'undefined') {
    return new Promise((resolve, reject) => {
      const reader = new FileReader();
      reader.onload = () => resolve(String(reader.result || ''));
      reader.onerror = () => reject(reader.error || new Error('读取图片失败'));
      reader.readAsDataURL(blob);
    });
  }
  const buffer = await blob.arrayBuffer();
  const bytes = new Uint8Array(buffer);
  let binary = '';
  const chunkSize = 0x8000;
  for (let offset = 0; offset < bytes.length; offset += chunkSize) {
    binary += String.fromCharCode(...bytes.subarray(offset, offset + chunkSize));
  }
  const base64 = typeof btoa === 'function' ? btoa(binary) : '';
  return `data:${blob.type || 'application/octet-stream'};base64,${base64}`;
}

/**
 * 从 HTML 中提取内联 data:image 图片地址
 * @param {string} html HTML 内容
 * @returns {string[]}
 */
export function extractEmbeddedImageDataUrls(html) {
  const urls = new Set();
  const text = String(html || '');
  const regex = /src=(?:"|')(data:image\/[^"']+)(?:"|')/gi;
  let match = regex.exec(text);
  while (match) {
    urls.add(match[1]);
    match = regex.exec(text);
  }
  return [...urls];
}
