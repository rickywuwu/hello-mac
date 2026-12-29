/**
 * 标签页分组与标题清理（纯函数，便于单元测试）
 */

export const HOME_GROUP_LABEL = '主页';

/** 已知域名到友好显示名的映射 */
export const FRIENDLY_DOMAINS = {
  'github.com': 'GitHub',
  'www.github.com': 'GitHub',
  'gist.github.com': 'GitHub Gist',
  'youtube.com': 'YouTube',
  'www.youtube.com': 'YouTube',
  'music.youtube.com': 'YouTube Music',
  'x.com': 'X',
  'www.x.com': 'X',
  'twitter.com': 'X',
  'www.twitter.com': 'X',
  'reddit.com': 'Reddit',
  'www.reddit.com': 'Reddit',
  'old.reddit.com': 'Reddit',
  'substack.com': 'Substack',
  'www.substack.com': 'Substack',
  'medium.com': 'Medium',
  'www.medium.com': 'Medium',
  'linkedin.com': 'LinkedIn',
  'www.linkedin.com': 'LinkedIn',
  'stackoverflow.com': 'Stack Overflow',
  'www.stackoverflow.com': 'Stack Overflow',
  'news.ycombinator.com': 'Hacker News',
  'google.com': 'Google',
  'www.google.com': 'Google',
  'mail.google.com': 'Gmail',
  'docs.google.com': 'Google Docs',
  'drive.google.com': 'Google Drive',
  'calendar.google.com': 'Google Calendar',
  'meet.google.com': 'Google Meet',
  'gemini.google.com': 'Gemini',
  'chatgpt.com': 'ChatGPT',
  'www.chatgpt.com': 'ChatGPT',
  'chat.openai.com': 'ChatGPT',
  'claude.ai': 'Claude',
  'www.claude.ai': 'Claude',
  'code.claude.com': 'Claude Code',
  'notion.so': 'Notion',
  'www.notion.so': 'Notion',
  'figma.com': 'Figma',
  'www.figma.com': 'Figma',
  'slack.com': 'Slack',
  'app.slack.com': 'Slack',
  'discord.com': 'Discord',
  'www.discord.com': 'Discord',
  'wikipedia.org': 'Wikipedia',
  'en.wikipedia.org': 'Wikipedia',
  'amazon.com': 'Amazon',
  'www.amazon.com': 'Amazon',
  'netflix.com': 'Netflix',
  'www.netflix.com': 'Netflix',
  'spotify.com': 'Spotify',
  'open.spotify.com': 'Spotify',
  'vercel.com': 'Vercel',
  'www.vercel.com': 'Vercel',
  'npmjs.com': 'npm',
  'www.npmjs.com': 'npm',
  'developer.mozilla.org': 'MDN',
  'arxiv.org': 'arXiv',
  'www.arxiv.org': 'arXiv',
  'huggingface.co': 'Hugging Face',
  'www.huggingface.co': 'Hugging Face',
  'producthunt.com': 'Product Hunt',
  'www.producthunt.com': 'Product Hunt',
  'xiaohongshu.com': 'RedNote',
  'www.xiaohongshu.com': 'RedNote',
  'local-files': '本地文件',
};

/** 主页类标签页规则 */
export const DEFAULT_LANDING_PAGE_PATTERNS = [
  {
    hostname: 'mail.google.com',
    test: (pathname, url) =>
      !String(url).includes('#inbox/') && !String(url).includes('#sent/') && !String(url).includes('#search/'),
  },
  { hostname: 'x.com', pathExact: ['/home'] },
  { hostname: 'www.linkedin.com', pathExact: ['/'] },
  { hostname: 'github.com', pathExact: ['/'] },
  { hostname: 'www.youtube.com', pathExact: ['/'] },
];

/** 首字母大写 */
export function capitalize(text) {
  if (!text) return '';
  return text.charAt(0).toUpperCase() + text.slice(1);
}

/** 判断是否为真实网页标签（过滤浏览器内部页面） */
export function isRealTabUrl(url) {
  const value = url || '';
  return Boolean(value) && ![
    'chrome://',
    'chrome-extension://',
    'about:',
    'edge://',
    'brave://',
  ].some((prefix) => value.startsWith(prefix));
}

/**
 * 将域名转换为友好显示名
 * @param {string} hostname 主机名
 * @returns {string}
 */
export function friendlyDomain(hostname) {
  if (!hostname) return '';
  if (FRIENDLY_DOMAINS[hostname]) return FRIENDLY_DOMAINS[hostname];

  if (hostname.endsWith('.substack.com') && hostname !== 'substack.com') {
    return `${capitalize(hostname.replace('.substack.com', ''))} 的 Substack`;
  }
  if (hostname.endsWith('.github.io')) {
    return `${capitalize(hostname.replace('.github.io', ''))}（GitHub Pages）`;
  }

  const clean = hostname
    .replace(/^www\./, '')
    .replace(/\.(com|org|net|io|co|ai|dev|app|so|me|xyz|info|us|uk|co\.uk|co\.jp)$/, '');

  return clean
    .split('.')
    .filter(Boolean)
    .map((part) => capitalize(part))
    .join(' ');
}

/**
 * 清理标题中的通知数量、邮箱等噪音
 * @param {string} title 原始标题
 * @returns {string}
 */
export function stripTitleNoise(title) {
  if (!title) return '';
  let result = title;
  result = result.replace(/^\(\d+\+?\)\s*/, '');
  result = result.replace(/\s*\([\d,]+\+?\)\s*/g, ' ');
  result = result.replace(/\s*[\-\u2010-\u2015]\s*[a-zA-Z0-9._%+\-]+@[a-zA-Z0-9.\-]+\.[a-zA-Z]{2,}/g, '');
  result = result.replace(/[a-zA-Z0-9._%+\-]+@[a-zA-Z0-9.\-]+\.[a-zA-Z]{2,}/g, '');
  result = result.replace(/\s+on X:\s*/, ': ');
  result = result.replace(/\s*\/\s*X\s*$/, '');
  return result.trim();
}

/**
 * 去掉标题末尾重复的站点名
 * @param {string} title 标题
 * @param {string} hostname 主机名
 * @returns {string}
 */
export function cleanTitle(title, hostname) {
  if (!title || !hostname) return title || '';
  const friendly = friendlyDomain(hostname);
  const domain = hostname.replace(/^www\./, '');
  const separators = [' - ', ' | ', ' — ', ' · ', ' – '];

  for (const separator of separators) {
    const index = title.lastIndexOf(separator);
    if (index === -1) continue;
    const suffix = title.slice(index + separator.length).trim();
    const suffixLower = suffix.toLowerCase();
    if (
      suffixLower === domain.toLowerCase() ||
      suffixLower === friendly.toLowerCase() ||
      suffixLower === domain.replace(/\.\w+$/, '').toLowerCase() ||
      domain.toLowerCase().includes(suffixLower) ||
      friendly.toLowerCase().includes(suffixLower)
    ) {
      const cleaned = title.slice(0, index).trim();
      if (cleaned.length >= 5) return cleaned;
    }
  }
  return title;
}

/**
 * 针对 X / GitHub / YouTube / Reddit 等站点生成更聪明的标题
 * @param {string} title 原始标题
 * @param {string} url 页面地址
 * @returns {string}
 */
export function smartTitle(title, url) {
  if (!url) return title || '';
  let pathname = '';
  let hostname = '';
  try {
    const parsed = new URL(url);
    pathname = parsed.pathname;
    hostname = parsed.hostname;
  } catch {
    return title || '';
  }

  const titleIsUrl = !title || title === url || title.startsWith(hostname) || title.startsWith('http');

  if ((hostname === 'x.com' || hostname === 'twitter.com' || hostname === 'www.x.com') && pathname.includes('/status/')) {
    const username = pathname.split('/')[1];
    if (username) return titleIsUrl ? `@${username} 的帖子` : title;
  }

  if (hostname === 'github.com' || hostname === 'www.github.com') {
    const parts = pathname.split('/').filter(Boolean);
    if (parts.length >= 2) {
      const [owner, repo, ...rest] = parts;
      if (rest[0] === 'issues' && rest[1]) return `${owner}/${repo} Issue #${rest[1]}`;
      if (rest[0] === 'pull' && rest[1]) return `${owner}/${repo} PR #${rest[1]}`;
      if (rest[0] === 'blob' || rest[0] === 'tree') return `${owner}/${repo} — ${rest.slice(2).join('/')}`;
      if (titleIsUrl) return `${owner}/${repo}`;
    }
  }

  if ((hostname === 'www.youtube.com' || hostname === 'youtube.com') && pathname === '/watch') {
    if (titleIsUrl) return 'YouTube 视频';
  }

  if ((hostname === 'www.reddit.com' || hostname === 'reddit.com' || hostname === 'old.reddit.com') && pathname.includes('/comments/')) {
    const parts = pathname.split('/').filter(Boolean);
    const subIndex = parts.indexOf('r');
    if (subIndex !== -1 && parts[subIndex + 1] && titleIsUrl) {
      return `r/${parts[subIndex + 1]} 帖子`;
    }
  }

  return title || url;
}

/**
 * 获取单个标签页的展示标题（localhost 附带端口号）
 * @param {{ url: string, title?: string }} tab 标签页
 * @param {string} [groupDomain] 分组域名
 * @returns {string}
 */
export function getChipLabel(tab, groupDomain = '') {
  const url = tab.url || '';
  let parsed = null;
  try {
    parsed = new URL(url);
  } catch {
    parsed = null;
  }

  const rawTitle = stripTitleNoise(tab.title || '');
  let label = rawTitle
    ? cleanTitle(smartTitle(rawTitle, url), groupDomain === '__landing-pages__' ? '' : groupDomain)
    : '';

  // 标题为空或直接等于 URL 时，使用域名兜底，避免出现冗长地址
  if (!label || label === url) {
    label = parsed ? parsed.hostname : url || '未命名页面';
  }

  if (parsed && parsed.hostname === 'localhost' && parsed.port) {
    label = `${parsed.port} ${label}`;
  }
  return label;
}

/**
 * 判断 URL 是否为主页类页面
 * @param {string} url 页面地址
 * @param {Array<object>} [patterns] 规则列表
 * @returns {boolean}
 */
export function isLandingPage(url, patterns = DEFAULT_LANDING_PAGE_PATTERNS) {
  try {
    const parsed = new URL(url);
    return patterns.some((pattern) => {
      const hostnameMatch = pattern.hostname
        ? parsed.hostname === pattern.hostname
        : pattern.hostnameEndsWith
          ? parsed.hostname.endsWith(pattern.hostnameEndsWith)
          : false;
      if (!hostnameMatch) return false;
      if (pattern.test) return pattern.test(parsed.pathname, url);
      if (pattern.pathPrefix) return parsed.pathname.startsWith(pattern.pathPrefix);
      if (pattern.pathExact) return pattern.pathExact.includes(parsed.pathname);
      return parsed.pathname === '/';
    });
  } catch {
    return false;
  }
}

/** 统计重复 URL、去重后的标签页列表等展示数据 */
function decorateGroup(group) {
  const tabs = group.tabs || [];
  const urlCounts = {};
  for (const tab of tabs) {
    urlCounts[tab.url] = (urlCounts[tab.url] || 0) + 1;
  }
  const seen = new Set();
  const uniqueTabs = [];
  for (const tab of tabs) {
    if (!seen.has(tab.url)) {
      seen.add(tab.url);
      uniqueTabs.push(tab);
    }
  }
  const dupeUrls = Object.entries(urlCounts).filter(([, count]) => count > 1);
  const totalExtras = dupeUrls.reduce((sum, [, count]) => sum + count - 1, 0);
  return {
    ...group,
    urlCounts,
    uniqueTabs,
    dupeUrls,
    totalExtras,
    hasDupes: dupeUrls.length > 0,
  };
}

/** 分组域名对应的稳定 DOM ID */
export function getStableDomainId(domain) {
  return `domain-${String(domain || '').replace(/[^a-z0-9]/g, '-')}`;
}

/**
 * 将标签页按域名分组，主页类标签页归入单独分组
 * @param {Array<{ url: string, title?: string, id?: number, windowId?: number, active?: boolean }>} tabs 标签页列表
 * @param {Array<object>} [patterns] 主页规则
 * @returns {Array<object>} 排序后的分组
 */
export function groupOpenTabs(tabs, patterns = DEFAULT_LANDING_PAGE_PATTERNS) {
  const groupMap = {};
  const landingTabs = [];

  for (const tab of tabs || []) {
    if (!tab || !isRealTabUrl(tab.url)) continue;
    try {
      if (isLandingPage(tab.url, patterns)) {
        landingTabs.push(tab);
        continue;
      }
      const hostname = tab.url.startsWith('file://') ? 'local-files' : new URL(tab.url).hostname;
      if (!hostname) continue;
      if (!groupMap[hostname]) groupMap[hostname] = { domain: hostname, tabs: [] };
      groupMap[hostname].tabs.push(tab);
    } catch {
      // 跳过无法解析的地址
    }
  }

  if (landingTabs.length > 0) {
    groupMap['__landing-pages__'] = { domain: '__landing-pages__', tabs: landingTabs };
  }

  const landingHostnames = new Set(patterns.map((pattern) => pattern.hostname).filter(Boolean));
  const landingSuffixes = patterns.map((pattern) => pattern.hostnameEndsWith).filter(Boolean);
  const isLandingDomain = (domain) =>
    landingHostnames.has(domain) || landingSuffixes.some((suffix) => domain.endsWith(suffix));

  return Object.values(groupMap)
    .map(decorateGroup)
    .sort((a, b) => {
      const aIsHome = a.domain === '__landing-pages__';
      const bIsHome = b.domain === '__landing-pages__';
      if (aIsHome !== bIsHome) return aIsHome ? -1 : 1;

      const aIsPriority = isLandingDomain(a.domain);
      const bIsPriority = isLandingDomain(b.domain);
      if (aIsPriority !== bIsPriority) return aIsPriority ? -1 : 1;

      if (b.tabs.length !== a.tabs.length) return b.tabs.length - a.tabs.length;
      return a.domain.localeCompare(b.domain);
    });
}
