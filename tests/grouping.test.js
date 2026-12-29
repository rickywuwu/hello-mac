import test from 'node:test';
import assert from 'node:assert/strict';
import {
  isRealTabUrl,
  friendlyDomain,
  stripTitleNoise,
  cleanTitle,
  smartTitle,
  getChipLabel,
  groupOpenTabs,
  isLandingPage,
  getStableDomainId,
} from '../src/features/tabs/grouping.js';

test('isRealTabUrl 过滤浏览器内部页面', () => {
  assert.equal(isRealTabUrl('https://example.com'), true);
  assert.equal(isRealTabUrl('file:///tmp/a.html'), true);
  assert.equal(isRealTabUrl('chrome://extensions'), false);
  assert.equal(isRealTabUrl('chrome-extension://abc/index.html'), false);
  assert.equal(isRealTabUrl('about:blank'), false);
  assert.equal(isRealTabUrl(''), false);
});

test('friendlyDomain 返回友好域名', () => {
  assert.equal(friendlyDomain('github.com'), 'GitHub');
  assert.equal(friendlyDomain('www.youtube.com'), 'YouTube');
  assert.equal(friendlyDomain('local-files'), '本地文件');
  assert.equal(friendlyDomain('docs.example.com'), 'Docs Example');
  assert.equal(friendlyDomain('alice.substack.com'), 'Alice 的 Substack');
  assert.equal(friendlyDomain('foo.github.io'), 'Foo（GitHub Pages）');
});

test('stripTitleNoise 清理通知数量与邮箱', () => {
  assert.equal(stripTitleNoise('(3) 收件箱 - a@b.com'), '收件箱');
  assert.equal(stripTitleNoise('Inbox (16,359) - Gmail'), 'Inbox - Gmail');
  assert.equal(stripTitleNoise('Post on X: hello / X'), 'Post: hello');
});

test('cleanTitle 去掉重复站点后缀', () => {
  assert.equal(cleanTitle('Hello 项目说明 - GitHub', 'github.com'), 'Hello 项目说明');
  assert.equal(cleanTitle('Deep Work | YouTube', 'www.youtube.com'), 'Deep Work');
  assert.equal(cleanTitle('Hi - GitHub', 'github.com'), 'Hi - GitHub');
  assert.equal(cleanTitle('Short - GitHub', 'github.com'), 'Short');
});

test('smartTitle 识别 GitHub / YouTube / X / Reddit 路径', () => {
  assert.equal(
    smartTitle('https://github.com/foo/bar/pull/12', 'https://github.com/foo/bar/pull/12'),
    'foo/bar PR #12',
  );
  assert.equal(
    smartTitle('https://github.com/foo/bar/issues/3', 'https://github.com/foo/bar/issues/3'),
    'foo/bar Issue #3',
  );
  assert.equal(
    smartTitle('https://www.youtube.com/watch?v=1', 'https://www.youtube.com/watch?v=1'),
    'YouTube 视频',
  );
  assert.equal(
    smartTitle('https://x.com/alice/status/1', 'https://x.com/alice/status/1'),
    '@alice 的帖子',
  );
  assert.equal(
    smartTitle('https://www.reddit.com/r/programming/comments/abc/title', 'https://www.reddit.com/r/programming/comments/abc/title'),
    'r/programming 帖子',
  );
  assert.equal(smartTitle('Example', 'https://example.com/'), 'Example');
});

test('getChipLabel 为 localhost 添加端口号', () => {
  assert.equal(
    getChipLabel({ url: 'http://localhost:5173/', title: 'Vite App' }, 'localhost'),
    '5173 Vite App',
  );
  assert.equal(getChipLabel({ url: 'https://example.com/a', title: '' }, 'example.com'), 'example.com');
  assert.equal(getChipLabel({ url: 'http://localhost:3000/page', title: '' }, 'localhost'), '3000 localhost');
});

test('isLandingPage 识别主页类页面', () => {
  assert.equal(isLandingPage('https://github.com/'), true);
  assert.equal(isLandingPage('https://github.com/foo/bar'), false);
  assert.equal(isLandingPage('https://www.youtube.com/'), true);
  assert.equal(isLandingPage('https://www.youtube.com/watch?v=1'), false);
  assert.equal(isLandingPage('https://x.com/home'), true);
  assert.equal(isLandingPage('https://x.com/alice'), false);
  assert.equal(isLandingPage('https://mail.google.com/mail/u/0/'), true);
  assert.equal(isLandingPage('https://mail.google.com/mail/u/0/#inbox/abc'), false);
});

test('groupOpenTabs 分组、排序并统计重复项', () => {
  const tabs = [
    { id: 1, url: 'chrome://extensions', title: 'Extensions' },
    { id: 2, url: 'https://github.com/', title: 'GitHub' },
    { id: 3, url: 'https://github.com/foo/bar', title: 'foo/bar - GitHub' },
    { id: 4, url: 'https://github.com/foo/bar', title: 'foo/bar - GitHub' },
    { id: 5, url: 'https://github.com/foo/baz', title: 'foo/baz - GitHub' },
    { id: 6, url: 'https://example.com/a', title: 'Example A' },
    { id: 7, url: 'https://example.com/b', title: 'Example B' },
    { id: 8, url: 'https://docs.example.com/', title: 'Docs' },
    { id: 9, url: 'file:///Users/test/a.html', title: 'Local file' },
  ];

  const groups = groupOpenTabs(tabs);
  const names = groups.map((group) => group.domain);

  assert.equal(names[0], '__landing-pages__');
  assert.equal(groups[0].tabs.length, 1);
  // github.com 属于主页规则中的优先域名，排在普通域名之前
  assert.equal(names[1], 'github.com');
  // 排除 chrome:// 页面
  assert.equal(groups.some((group) => group.domain === 'chrome--' || group.domain.includes('chrome://')), false);

  const github = groups.find((group) => group.domain === 'github.com');
  assert.equal(github.tabs.length, 3);
  assert.equal(github.uniqueTabs.length, 2);
  assert.equal(github.hasDupes, true);
  assert.equal(github.totalExtras, 1);
  assert.deepEqual(github.dupeUrls, [['https://github.com/foo/bar', 2]]);

  const example = groups.find((group) => group.domain === 'example.com');
  assert.equal(example.tabs.length, 2);
  assert.equal(example.hasDupes, false);

  assert.ok(groups.some((group) => group.domain === 'local-files'));
});

test('groupOpenTabs 处理空列表', () => {
  assert.deepEqual(groupOpenTabs([]), []);
  assert.deepEqual(groupOpenTabs(null), []);
});

test('getStableDomainId 生成稳定 DOM ID', () => {
  assert.equal(getStableDomainId('__landing-pages__'), 'domain---landing-pages--');
  assert.equal(getStableDomainId('docs.example.com'), 'domain-docs-example-com');
});
