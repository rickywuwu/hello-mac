/**
 * 当前笔记的轻量查找/替换工具。
 *
 * 查找使用纯文本偏移，替换全部只改文本节点，不会破坏已有的粗体、列表、表格等标签。
 */

/**
 * 统计非重叠匹配数量。
 * @param {string} text
 * @param {string} query
 * @param {{ caseSensitive?: boolean }} [options]
 */
export function countOccurrences(text, query, { caseSensitive = false } = {}) {
  const source = String(text || '');
  const keyword = String(query || '');
  if (!keyword) return 0;
  const haystack = caseSensitive ? source : source.toLocaleLowerCase();
  const needle = caseSensitive ? keyword : keyword.toLocaleLowerCase();
  let count = 0;
  let offset = 0;
  while (offset <= haystack.length - needle.length) {
    const index = haystack.indexOf(needle, offset);
    if (index < 0) break;
    count += 1;
    offset = index + needle.length;
  }
  return count;
}

/**
 * 获取所有非重叠匹配的 UTF-16 偏移，便于恢复 DOM 选区。
 * @param {string} text
 * @param {string} query
 * @param {{ caseSensitive?: boolean }} [options]
 */
export function findOccurrences(text, query, { caseSensitive = false } = {}) {
  const source = String(text || '');
  const keyword = String(query || '');
  if (!keyword) return [];
  const haystack = caseSensitive ? source : source.toLocaleLowerCase();
  const needle = caseSensitive ? keyword : keyword.toLocaleLowerCase();
  const matches = [];
  let offset = 0;
  while (offset <= haystack.length - needle.length) {
    const index = haystack.indexOf(needle, offset);
    if (index < 0) break;
    matches.push({ start: index, end: index + keyword.length });
    offset = index + needle.length;
  }
  return matches;
}

/**
 * 在单个纯文本节点中替换文本。
 * @param {string} text
 * @param {string} query
 * @param {string} replacement
 * @param {{ caseSensitive?: boolean }} [options]
 */
export function replacePlainText(text, query, replacement, { caseSensitive = false } = {}) {
  const source = String(text || '');
  const keyword = String(query || '');
  if (!keyword) return { text: source, count: 0 };
  const flags = caseSensitive ? 'g' : 'gi';
  const pattern = new RegExp(escapeRegExp(keyword), flags);
  let count = 0;
  const next = source.replace(pattern, () => {
    count += 1;
    return String(replacement ?? '');
  });
  return { text: next, count };
}

/**
 * 在 HTML 的文本节点中替换全部匹配，保留原有格式标签。
 * 该函数只在浏览器/WebView 中调用，避免用正则直接改 HTML 标签和属性。
 */
export function replaceTextInHtml(html, query, replacement, { caseSensitive = false } = {}) {
  const source = String(html || '');
  const keyword = String(query || '');
  if (!keyword || typeof document === 'undefined') return { html: source, count: 0 };

  const template = document.createElement('template');
  template.innerHTML = source;
  const walker = document.createTreeWalker(template.content, NodeFilter.SHOW_TEXT);
  const textNodes = [];
  while (walker.nextNode()) textNodes.push(walker.currentNode);

  let count = 0;
  for (const node of textNodes) {
    if (node.parentElement?.closest('script,style')) continue;
    const result = replacePlainText(node.nodeValue || '', keyword, replacement, { caseSensitive });
    if (result.count > 0) {
      node.nodeValue = result.text;
      count += result.count;
    }
  }
  return { html: template.innerHTML, count };
}

function escapeRegExp(value) {
  return String(value).replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}
