import test from 'node:test';
import assert from 'node:assert/strict';
import {
  stripHtml,
  getNoteSnippet,
  buildNoteIndex,
  extractNoteAssetIds,
  replaceNoteAssetRefs,
  dataUrlToBlob,
  blobToDataUrl,
  extractEmbeddedImageDataUrls,
  NOTE_ASSET_PREFIX,
} from '../src/core/note-content.js';

test('buildNoteIndex 生成摘要与纯文本索引，不包含 HTML 与图片 Base64', () => {
  const content =
    '<h2>周报</h2><p>本周完成了 <strong>图片存储优化</strong>，内存占用明显下降。</p><img src="hello-asset://img-1" alt="图">';
  const { summary, searchText } = buildNoteIndex({
    title: '第 48 周复盘',
    category: '工作',
    tags: ['性能', 'IndexedDB'],
    content,
  });
  assert.match(summary, /周报 本周完成了 图片存储优化/);
  assert.ok(!summary.includes('<'));
  assert.ok(searchText.includes('第 48 周复盘'));
  assert.ok(searchText.includes('工作'));
  assert.ok(searchText.includes('indexeddb'));
  assert.ok(searchText.includes('图片存储优化'));
  assert.ok(!searchText.includes('hello-asset'));
  assert.ok(!searchText.includes('<p>'));
});

test('getNoteSnippet 截断长摘要', () => {
  const html = `<p>${'笔记内容'.repeat(60)}</p>`;
  const snippet = getNoteSnippet(html, 20);
  assert.equal(snippet.length, 21);
  assert.ok(snippet.endsWith('…'));
});

test('extractNoteAssetIds 与 replaceNoteAssetRefs 处理 Blob 图片引用', () => {
  const html =
    '<p>示例</p><img src="hello-asset://abc-123"><img src="hello-asset://def_456"><p>hello-asset://abc-123</p>';
  const ids = extractNoteAssetIds(html);
  assert.deepEqual([...ids].sort(), ['abc-123', 'def_456']);
  const replaced = replaceNoteAssetRefs(html, (id) => `blob:test-${id}`);
  assert.ok(replaced.includes('src="blob:test-abc-123"'));
  assert.ok(replaced.includes('blob:test-def_456'));
  assert.ok(!replaced.includes(NOTE_ASSET_PREFIX));
  // 未匹配时保留原引用
  const kept = replaceNoteAssetRefs(html, () => undefined);
  assert.equal(kept, html);
});

test('extractEmbeddedImageDataUrls 提取旧笔记内联 Base64 图片', () => {
  const dataUrl = 'data:image/png;base64,iVBORw0KGgo=';
  const html = `<p>旧笔记</p><img src="${dataUrl}" alt="旧图"><img src='data:image/jpeg;base64,/9j/4A=='>`;
  assert.deepEqual(extractEmbeddedImageDataUrls(html), [dataUrl, 'data:image/jpeg;base64,/9j/4A==']);
  assert.deepEqual(extractEmbeddedImageDataUrls('<p>纯文字</p>'), []);
});

test('dataUrlToBlob 与 blobToDataUrl 往返转换', async () => {
  const original = 'data:image/png;base64,aGVsbG8taGVsbG8=';
  const blob = dataUrlToBlob(original);
  assert.ok(blob instanceof Blob);
  assert.equal(blob.type, 'image/png');
  assert.equal(await blob.text(), 'hello-hello');
  assert.equal(await blobToDataUrl(blob), original);
  assert.equal(dataUrlToBlob('not-a-data-url'), null);
});

test('stripHtml 压缩空白并还原常用实体', () => {
  assert.equal(stripHtml('<p>a&nbsp;&amp;&nbsp;b</p><p>c</p>'), 'a & b c');
});
