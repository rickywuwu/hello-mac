/**
 * 标签页工作台：分组、关闭、稍后阅读与视觉反馈
 */

import {
  groupOpenTabs,
  getStableDomainId,
  getChipLabel,
  friendlyDomain,
  isRealTabUrl,
  HOME_GROUP_LABEL,
} from './grouping.js';
import * as repo from '../../data/repository.js';
import {
  queryAllTabs,
  removeTabs,
  activateTab,
  focusWindow,
  getCurrentWindow,
  getOwnPageUrl,
  getFaviconUrl,
  isExtensionRuntime,
} from '../../core/chrome.js';
import { escapeHtml } from '../../core/utils.js';
import { ICONS, showToast } from '../../core/dom.js';
import { relativeTime, formatChineseDate } from '../../core/date.js';

/** 根据当前时间与称呼生成问候语 */
function getGreeting(displayName) {
  const hour = new Date().getHours();
  let base = '晚上好';
  if (hour < 5) base = '夜深了';
  else if (hour < 12) base = '早上好';
  else if (hour < 14) base = '中午好';
  else if (hour < 18) base = '下午好';
  const name = String(displayName || '').trim();
  return name ? `${base}，${name}` : base;
}

/** 仅允许安全协议的链接 */
function safeHref(url) {
  return /^(https?:|file:)/i.test(url || '') ? escapeHtml(url) : '#';
}

/** 判断是否为 Hello 自身的标签页（忽略 hash 与查询参数） */
function isOwnPageUrl(url, ownUrl) {
  if (!url || !ownUrl) return false;
  if (url === 'chrome://newtab/') return true;
  const clean = url.split('#')[0].split('?')[0];
  return clean === ownUrl;
}

/** 渲染本地 favicon 与首字母兜底 */
function faviconMarkup(url) {
  let letter = '·';
  try {
    const hostname = new URL(url).hostname.replace(/^www\./, '');
    if (hostname) letter = hostname.charAt(0).toUpperCase();
  } catch {
    letter = '·';
  }
  const src = getFaviconUrl(url);
  return `<span class="favicon-wrap"><span class="favicon-fallback">${escapeHtml(letter)}</span>${
    src ? `<img class="favicon-img" src="${escapeHtml(src)}" alt="" loading="lazy">` : ''
  }</span>`;
}

/**
 * 播放关闭标签页的“嗖”声（Web Audio 合成，无音频文件）
 */
function playCloseSound() {
  try {
    const AudioCtx = window.AudioContext || window.webkitAudioContext;
    if (!AudioCtx) return;
    const ctx = new AudioCtx();
    const start = ctx.currentTime;
    const duration = 0.25;
    const buffer = ctx.createBuffer(1, ctx.sampleRate * duration, ctx.sampleRate);
    const data = buffer.getChannelData(0);

    for (let i = 0; i < data.length; i += 1) {
      const pos = i / data.length;
      const env = pos < 0.1 ? pos / 0.1 : Math.pow(1 - (pos - 0.1) / 0.9, 1.5);
      data[i] = (Math.random() * 2 - 1) * env;
    }

    const source = ctx.createBufferSource();
    source.buffer = buffer;

    const filter = ctx.createBiquadFilter();
    filter.type = 'bandpass';
    filter.Q.value = 2.0;
    filter.frequency.setValueAtTime(4000, start);
    filter.frequency.exponentialRampToValueAtTime(400, start + duration);

    const gain = ctx.createGain();
    gain.gain.setValueAtTime(0.15, start);
    gain.gain.exponentialRampToValueAtTime(0.001, start + duration);

    source.connect(filter).connect(gain).connect(ctx.destination);
    source.start(start);
    setTimeout(() => ctx.close(), 500);
  } catch {
    // 音频不可用时静默失败
  }
}

/**
 * 在指定屏幕坐标喷射彩带粒子
 * @param {number} x 横坐标
 * @param {number} y 纵坐标
 */
function shootConfetti(x, y) {
  const colors = [
    '#c8713a', '#e8a070', '#5a7a62', '#8aaa92',
    '#5a6b7a', '#8a9baa', '#d4b896', '#b35a5a',
  ];
  const particleCount = 17;

  for (let i = 0; i < particleCount; i += 1) {
    const el = document.createElement('div');
    const isCircle = Math.random() > 0.5;
    const size = 5 + Math.random() * 6;
    const color = colors[Math.floor(Math.random() * colors.length)];

    el.style.cssText = `
      position: fixed;
      left: ${x}px;
      top: ${y}px;
      width: ${size}px;
      height: ${size}px;
      background: ${color};
      border-radius: ${isCircle ? '50%' : '2px'};
      pointer-events: none;
      z-index: 9999;
      transform: translate(-50%, -50%);
      opacity: 1;
    `;
    document.body.appendChild(el);

    const angle = Math.random() * Math.PI * 2;
    const speed = 60 + Math.random() * 120;
    const vx = Math.cos(angle) * speed;
    const vy = Math.sin(angle) * speed - 80;
    const gravity = 200;
    const startTime = performance.now();
    const duration = 700 + Math.random() * 200;

    function frame(now) {
      const elapsed = (now - startTime) / 1000;
      const progress = elapsed / (duration / 1000);
      if (progress >= 1) {
        el.remove();
        return;
      }
      const px = vx * elapsed;
      const py = vy * elapsed + 0.5 * gravity * elapsed * elapsed;
      const opacity = progress < 0.5 ? 1 : 1 - (progress - 0.5) * 2;
      const rotate = elapsed * 200 * (isCircle ? 0 : 1);
      el.style.transform = `translate(calc(-50% + ${px}px), calc(-50% + ${py}px)) rotate(${rotate}deg)`;
      el.style.opacity = opacity;
      requestAnimationFrame(frame);
    }
    requestAnimationFrame(frame);
  }
}

/** 生成单个标签页行 */
function renderChip(tab, group, urlCounts) {
  const label = getChipLabel(tab, group.domain);
  const count = urlCounts[tab.url] || 1;
  const safeUrl = escapeHtml(tab.url);
  const safeTitle = escapeHtml(label);
  const dupeTag = count > 1 ? ` <span class="chip-dupe-badge">(${count}x)</span>` : '';
  const chipClass = count > 1 ? ' chip-has-dupes' : '';
  return `<div class="page-chip clickable${chipClass}" data-action="focus-tab" data-tab-url="${safeUrl}" title="${safeTitle}">
    ${faviconMarkup(tab.url)}
    <span class="chip-text">${escapeHtml(label)}</span>${dupeTag}
    <div class="chip-actions">
      <button class="chip-action chip-save" type="button" data-action="defer-single-tab" data-tab-url="${safeUrl}" data-tab-title="${safeTitle}" title="稍后阅读">${ICONS.bookmark}</button>
      <button class="chip-action chip-close" type="button" data-action="close-single-tab" data-tab-url="${safeUrl}" title="关闭标签页">${ICONS.close}</button>
    </div>
  </div>`;
}

/** 渲染超出 8 个之后隐藏的标签页 */
function buildOverflowChips(hiddenTabs, group, urlCounts) {
  const hiddenChips = hiddenTabs.map((tab) => renderChip(tab, group, urlCounts)).join('');
  return `
    <div class="page-chips-overflow">${hiddenChips}</div>
    <div class="page-chip page-chip-overflow clickable" data-action="expand-chips">
      <span class="chip-text">+${hiddenTabs.length} 更多</span>
    </div>`;
}

/** 渲染一个域名分组卡片 */
function renderDomainCard(group) {
  const tabs = group.tabs || [];
  const tabCount = tabs.length;
  const isHome = group.domain === '__landing-pages__';
  const stableId = getStableDomainId(group.domain);
  const visibleTabs = group.uniqueTabs.slice(0, 8);
  const hiddenTabs = group.uniqueTabs.slice(8);

  const chips =
    visibleTabs.map((tab) => renderChip(tab, group, group.urlCounts)).join('') +
    (hiddenTabs.length > 0 ? buildOverflowChips(hiddenTabs, group, group.urlCounts) : '');

  const tabBadge = `<span class="open-tabs-badge">${ICONS.tabs}${tabCount} 个标签页</span>`;
  const dupeBadge = group.hasDupes
    ? `<span class="open-tabs-badge dupe-badge">${group.totalExtras} 个重复项</span>`
    : '';

  let actionsHtml = `
    <button class="action-btn close-tabs" type="button" data-action="close-domain-tabs" data-domain-id="${stableId}">
      ${ICONS.close}<span>关闭全部 ${tabCount} 个</span>
    </button>`;

  if (group.hasDupes) {
    const dupeUrlsEncoded = group.dupeUrls.map(([url]) => encodeURIComponent(url)).join(',');
    actionsHtml += `
      <button class="action-btn" type="button" data-action="dedup-keep-one" data-dupe-urls="${escapeHtml(dupeUrlsEncoded)}">
        <span>关闭 ${group.totalExtras} 个重复项</span>
      </button>`;
  }

  const name = isHome ? HOME_GROUP_LABEL : friendlyDomain(group.domain);

  return `
    <div class="mission-card domain-card ${group.hasDupes ? 'has-amber-bar' : 'has-neutral-bar'}" data-domain-id="${stableId}">
      <div class="mission-content">
        <div class="mission-top">
          <span class="mission-name">${escapeHtml(name)}</span>
          ${tabBadge}
          ${dupeBadge}
        </div>
        <div class="mission-pages">${chips}</div>
        <div class="actions">${actionsHtml}</div>
      </div>
    </div>`;
}

/** 渲染空标签页状态 */
function renderEmptyTabsState() {
  const inExtension = isExtensionRuntime();
  return `
    <div class="missions-empty-state">
      <div class="empty-checkmark">${ICONS.check}</div>
      <div class="empty-title">${inExtension ? '标签页清零，清爽一下。' : '浏览器预览模式'}</div>
      <div class="empty-subtitle">${
        inExtension
          ? '没有需要整理的网页标签。'
          : '在 Chrome 中加载为插件后，这里会列出所有打开的标签页。'
      }</div>
    </div>`;
}

/** 渲染稍后阅读中的一个活跃条目 */
function renderDeferredItem(item) {
  let domain = '';
  try {
    domain = new URL(item.url).hostname.replace(/^www\./, '');
  } catch {
    domain = '';
  }
  const title = item.title || item.url;
  const id = escapeHtml(item.id);
  return `
    <div class="deferred-item" data-deferred-id="${id}">
      <input type="checkbox" class="deferred-checkbox" data-action="check-deferred" data-deferred-id="${id}" aria-label="标记为已读">
      <div class="deferred-info">
        <a href="${safeHref(item.url)}" target="_blank" rel="noopener noreferrer" class="deferred-title" title="${escapeHtml(title)}">
          ${faviconMarkup(item.url)}<span class="deferred-title-text">${escapeHtml(title)}</span>
        </a>
        <div class="deferred-meta">
          <span>${escapeHtml(domain || '本地文件')}</span>
          <span>${escapeHtml(relativeTime(item.savedAt))}</span>
        </div>
      </div>
      <button class="deferred-dismiss" type="button" data-action="dismiss-deferred" data-deferred-id="${id}" title="移除">${ICONS.close}</button>
    </div>`;
}

/** 渲染归档条目 */
function renderArchivedItem(item) {
  const title = item.title || item.url;
  const ago = relativeTime(item.completedAt || item.savedAt);
  return `
    <div class="archive-item">
      <a href="${safeHref(item.url)}" target="_blank" rel="noopener noreferrer" class="archive-item-title" title="${escapeHtml(title)}">${escapeHtml(title)}</a>
      <span class="archive-item-date">${escapeHtml(ago)}</span>
    </div>`;
}

/**
 * 创建标签页视图
 * @param {{ getSettings: () => object }} ctx 应用上下文
 */
export function createTabsView(ctx) {
  let rootEl = null;
  let controller = null;
  let visibilityHandler = null;
  let refs = {};
  let openTabs = [];
  let domainGroups = [];
  let archiveExpanded = false;
  let archiveQuery = '';
  let renderSeq = 0;

  const settings = () => ctx.getSettings() || {};
  const soundEnabled = () => settings().soundEnabled !== false;
  const confettiEnabled = () => settings().confettiEnabled !== false;

  /** 拉取当前所有标签页 */
  async function fetchOpenTabs() {
    const ownUrl = getOwnPageUrl();
    const rawTabs = await queryAllTabs();
    openTabs = rawTabs.map((tab) => ({
      id: tab.id,
      url: tab.url || '',
      title: tab.title || '',
      windowId: tab.windowId,
      active: Boolean(tab.active),
      isOwn: isOwnPageUrl(tab.url || '', ownUrl),
    }));
  }

  /** 按 hostname 关闭标签页（file:// 精确匹配） */
  async function closeTabsByUrls(urls) {
    if (!urls || urls.length === 0) return;
    const targetHostnames = new Set();
    const exactUrls = new Set();
    for (const url of urls) {
      if (url.startsWith('file://')) {
        exactUrls.add(url);
      } else {
        try {
          targetHostnames.add(new URL(url).hostname);
        } catch {
          // 跳过无法解析的地址
        }
      }
    }
    const allTabs = await queryAllTabs();
    const ids = allTabs
      .filter((tab) => {
        const tabUrl = tab.url || '';
        if (tabUrl.startsWith('file://') && exactUrls.has(tabUrl)) return true;
        try {
          const hostname = new URL(tabUrl).hostname;
          return Boolean(hostname) && targetHostnames.has(hostname) && isRealTabUrl(tabUrl);
        } catch {
          return false;
        }
      })
      .map((tab) => tab.id)
      .filter((id) => id != null);
    await removeTabs(ids);
    await fetchOpenTabs();
  }

  /** 按精确 URL 关闭标签页（主页分组使用） */
  async function closeTabsExact(urls) {
    if (!urls || urls.length === 0) return;
    const urlSet = new Set(urls);
    const allTabs = await queryAllTabs();
    const ids = allTabs.filter((tab) => urlSet.has(tab.url)).map((tab) => tab.id).filter((id) => id != null);
    await removeTabs(ids);
    await fetchOpenTabs();
  }

  /** 跳转到指定 URL 的标签页 */
  async function focusTab(url) {
    if (!url) return;
    const allTabs = await queryAllTabs();
    const currentWindow = await getCurrentWindow();
    let matches = allTabs.filter((tab) => tab.url === url);

    if (matches.length === 0) {
      try {
        const targetHost = new URL(url).hostname;
        matches = allTabs.filter((tab) => {
          try {
            return new URL(tab.url || '').hostname === targetHost;
          } catch {
            return false;
          }
        });
      } catch {
        matches = [];
      }
    }

    if (matches.length === 0) {
      showToast('该标签页已经关闭', 'error');
      await renderAll();
      return;
    }

    const match = matches.find((tab) => tab.windowId !== currentWindow?.id) || matches[0];
    await activateTab(match.id);
    await focusWindow(match.windowId);
  }

  /** 关闭重复标签页 */
  async function closeDuplicateTabs(urls, keepOne = true) {
    const allTabs = await queryAllTabs();
    const toClose = [];
    for (const url of urls) {
      const matching = allTabs.filter((tab) => tab.url === url);
      if (keepOne) {
        const keep = matching.find((tab) => tab.active) || matching[0];
        if (!keep) continue;
        for (const tab of matching) {
          if (tab.id !== keep.id) toClose.push(tab.id);
        }
      } else {
        for (const tab of matching) toClose.push(tab.id);
      }
    }
    await removeTabs(toClose);
    await fetchOpenTabs();
  }

  /** 只保留当前 Hello 标签页，关闭其余 Hello 标签页 */
  async function closeHelloDupes() {
    const ownUrl = getOwnPageUrl();
    const allTabs = await queryAllTabs();
    const ownTabs = allTabs.filter((tab) => isOwnPageUrl(tab.url || '', ownUrl));
    if (ownTabs.length <= 1) return;
    const currentWindow = await getCurrentWindow();
    const keep =
      ownTabs.find((tab) => tab.active && tab.windowId === currentWindow?.id) ||
      ownTabs.find((tab) => tab.active) ||
      ownTabs[0];
    const ids = ownTabs.filter((tab) => tab.id !== keep.id).map((tab) => tab.id);
    await removeTabs(ids);
    await fetchOpenTabs();
  }

  /** 卡片关闭动画 */
  function animateCardOut(card) {
    if (!card) return;
    card.classList.add('closing');
    setTimeout(() => {
      card.remove();
    }, 300);
  }

  /** 更新重复 Hello 标签页提示条 */
  function renderHelloDupeBanner() {
    const count = openTabs.filter((tab) => tab.isOwn).length;
    if (!refs.dupeBanner) return;
    if (count > 1) {
      refs.dupeCount.textContent = String(count);
      refs.dupeBanner.hidden = false;
      refs.dupeBanner.style.display = 'flex';
    } else {
      refs.dupeBanner.hidden = true;
      refs.dupeBanner.style.display = 'none';
    }
  }

  /** 渲染打开的标签页区域 */
  function renderOpenTabsSection() {
    const realTabs = openTabs.filter((tab) => isRealTabUrl(tab.url));
    if (domainGroups.length === 0) {
      refs.openTabsSectionCount.textContent = '0 个分组';
      refs.openTabsMissions.innerHTML = renderEmptyTabsState();
      return;
    }
    refs.openTabsSectionCount.innerHTML = `${domainGroups.length} 个分组 &nbsp;·&nbsp; <button class="action-btn close-tabs action-btn-inline" type="button" data-action="close-all-tabs">${ICONS.close}<span>关闭全部 ${realTabs.length} 个</span></button>`;
    refs.openTabsMissions.innerHTML = domainGroups.map((group) => renderDomainCard(group)).join('');
  }

  /** 渲染归档列表（按搜索关键字过滤） */
  function renderArchiveList(archived) {
    if (!refs.archiveList) return;
    const query = archiveQuery.trim().toLowerCase();
    const results = query
      ? archived.filter(
          (item) =>
            String(item.title || '').toLowerCase().includes(query) ||
            String(item.url || '').toLowerCase().includes(query),
        )
      : archived;
    refs.archiveList.innerHTML = results.length
      ? results.map((item) => renderArchivedItem(item)).join('')
      : '<div class="archive-empty">没有匹配的归档标签页</div>';
  }

  /** 渲染稍后阅读侧栏 */
  async function renderDeferredColumn() {
    if (!rootEl || !refs.deferredColumn) return;
    try {
      const { active, archived } = await repo.getDeferredSections();
      if (!rootEl) return;

      if (active.length === 0 && archived.length === 0) {
        refs.deferredColumn.hidden = true;
        return;
      }
      refs.deferredColumn.hidden = false;
      refs.deferredCount.textContent = active.length > 0 ? `${active.length} 项` : '';

      if (active.length > 0) {
        refs.deferredList.innerHTML = active.map((item) => renderDeferredItem(item)).join('');
        refs.deferredList.hidden = false;
        refs.deferredEmpty.hidden = true;
      } else {
        refs.deferredList.hidden = true;
        refs.deferredEmpty.hidden = false;
      }

      if (archived.length > 0) {
        refs.deferredArchive.hidden = false;
        refs.archiveCount.textContent = `(${archived.length})`;
        refs.archiveToggle.classList.toggle('open', archiveExpanded);
        refs.archiveBody.hidden = !archiveExpanded;
        refs.archiveSearch.value = archiveQuery;
        renderArchiveList(archived);
      } else {
        refs.deferredArchive.hidden = true;
        archiveExpanded = false;
        archiveQuery = '';
      }
    } catch (error) {
      console.warn('[hello] 加载稍后阅读失败:', error);
      refs.deferredColumn.hidden = true;
    }
  }

  /** 刷新底部统计 */
  function updateFooter() {
    const realCount = openTabs.filter((tab) => isRealTabUrl(tab.url)).length;
    if (refs.statTabs) refs.statTabs.textContent = String(realCount);
  }

  /** 重新查询标签页并渲染整个视图 */
  async function renderAll() {
    if (!rootEl) return;
    const seq = ++renderSeq;
    const currentSettings = settings();

    if (refs.greeting) refs.greeting.textContent = getGreeting(currentSettings.displayName);
    if (refs.tabDate) refs.tabDate.textContent = formatChineseDate(new Date());

    await fetchOpenTabs();
    if (!rootEl || seq !== renderSeq) return;

    domainGroups = groupOpenTabs(openTabs);
    renderHelloDupeBanner();
    renderOpenTabsSection();
    updateFooter();
    await renderDeferredColumn();
  }

  /** 渲染视图骨架 */
  function renderShell() {
    rootEl = document.createElement('div');
    rootEl.className = 'tabs-view';
    rootEl.innerHTML = `
      <section class="page-head tabs-head">
        <div>
          <h1 class="greeting" id="greeting"></h1>
          <div class="page-date" id="tabDate"></div>
        </div>
        <button class="btn ghost btn-sm" type="button" data-action="refresh-tabs" title="刷新标签页">
          ${ICONS.refresh}<span>刷新</span>
        </button>
      </section>

      <div class="tab-cleanup-banner" id="helloDupeBanner" hidden>
        <div class="tab-cleanup-left">
          <div class="tab-cleanup-icon">${ICONS.tabs}</div>
          <div class="tab-cleanup-text">你有 <strong id="helloDupeCount"></strong> 个 Hello 标签页打开，只保留当前这个？</div>
        </div>
        <button class="tab-cleanup-btn" type="button" data-action="close-hello-dupes">关闭多余的</button>
      </div>

      <div class="dashboard-columns" id="dashboardColumns">
        <section class="active-section" id="openTabsSection">
          <div class="section-header">
            <h2>打开的标签页</h2>
            <div class="section-line"></div>
            <div class="section-count" id="openTabsSectionCount"></div>
          </div>
          <div class="missions" id="openTabsMissions"></div>
        </section>

        <aside class="deferred-column" id="deferredColumn" hidden>
          <div class="section-header">
            <h2>稍后阅读</h2>
            <div class="section-line"></div>
            <div class="section-count" id="deferredCount"></div>
          </div>
          <div class="deferred-list" id="deferredList"></div>
          <div class="deferred-empty" id="deferredEmpty" hidden>当前没有待阅读的标签页。</div>
          <div class="deferred-archive" id="deferredArchive" hidden>
            <button class="archive-toggle" id="archiveToggle" type="button" data-action="toggle-archive">
              <span class="archive-chevron">${ICONS.chevronDown}</span>
              <span>归档</span>
              <span class="archive-count" id="archiveCount"></span>
            </button>
            <div class="archive-body" id="archiveBody" hidden>
              <input type="text" class="archive-search" id="archiveSearch" placeholder="搜索归档标签页…" autocomplete="off">
              <div class="archive-list" id="archiveList"></div>
            </div>
          </div>
        </aside>
      </div>

      <footer class="tabs-footer">
        <div class="footer-stats">
          <div class="stat">
            <div class="stat-num" id="statTabs">0</div>
            <div class="stat-label">打开的标签页</div>
          </div>
        </div>
        <div class="tabs-footer-note">Hello V0.1.0 · 数据仅保存在本机</div>
      </footer>`;

    refs = {
      greeting: rootEl.querySelector('#greeting'),
      tabDate: rootEl.querySelector('#tabDate'),
      dupeBanner: rootEl.querySelector('#helloDupeBanner'),
      dupeCount: rootEl.querySelector('#helloDupeCount'),
      openTabsSectionCount: rootEl.querySelector('#openTabsSectionCount'),
      openTabsMissions: rootEl.querySelector('#openTabsMissions'),
      deferredColumn: rootEl.querySelector('#deferredColumn'),
      deferredCount: rootEl.querySelector('#deferredCount'),
      deferredList: rootEl.querySelector('#deferredList'),
      deferredEmpty: rootEl.querySelector('#deferredEmpty'),
      deferredArchive: rootEl.querySelector('#deferredArchive'),
      archiveToggle: rootEl.querySelector('#archiveToggle'),
      archiveBody: rootEl.querySelector('#archiveBody'),
      archiveCount: rootEl.querySelector('#archiveCount'),
      archiveSearch: rootEl.querySelector('#archiveSearch'),
      archiveList: rootEl.querySelector('#archiveList'),
      statTabs: rootEl.querySelector('#statTabs'),
    };
  }

  /** 统一事件处理 */
  async function handleClick(event) {
    const actionEl = event.target.closest('[data-action]');
    if (!actionEl || !rootEl?.contains(actionEl)) return;
    const action = actionEl.dataset.action;

    if (action === 'refresh-tabs') {
      await renderAll();
      return;
    }

    if (action === 'close-hello-dupes') {
      await closeHelloDupes();
      if (soundEnabled()) playCloseSound();
      await renderAll();
      showToast('已关闭多余的 Hello 标签页');
      return;
    }

    if (action === 'toggle-archive') {
      archiveExpanded = !archiveExpanded;
      refs.archiveToggle.classList.toggle('open', archiveExpanded);
      refs.archiveBody.hidden = !archiveExpanded;
      return;
    }

    if (action === 'expand-chips') {
      const overflowContainer = actionEl.parentElement?.querySelector('.page-chips-overflow');
      if (overflowContainer) overflowContainer.classList.add('is-expanded');
      actionEl.remove();
      return;
    }

    if (action === 'focus-tab') {
      await focusTab(actionEl.dataset.tabUrl);
      return;
    }

    if (action === 'close-single-tab') {
      event.stopPropagation();
      const tabUrl = actionEl.dataset.tabUrl;
      if (!tabUrl) return;
      const allTabs = await queryAllTabs();
      const match = allTabs.find((tab) => tab.url === tabUrl);
      if (match) await removeTabs([match.id]);
      await fetchOpenTabs();

      if (soundEnabled()) playCloseSound();
      const chip = actionEl.closest('.page-chip');
      if (chip) {
        const rect = chip.getBoundingClientRect();
        if (confettiEnabled()) shootConfetti(rect.left + rect.width / 2, rect.top + rect.height / 2);
        chip.style.transition = 'opacity 0.2s, transform 0.2s';
        chip.style.opacity = '0';
        chip.style.transform = 'scale(0.85)';
      }
      updateFooter();
      showToast('已关闭标签页');
      setTimeout(() => {
        if (rootEl) renderAll();
      }, 200);
      return;
    }

    if (action === 'defer-single-tab') {
      event.stopPropagation();
      const tabUrl = actionEl.dataset.tabUrl;
      const tabTitle = actionEl.dataset.tabTitle || tabUrl;
      if (!tabUrl) return;
      try {
        await repo.saveDeferred({ url: tabUrl, title: tabTitle });
      } catch (error) {
        console.error('[hello] 保存稍后阅读失败:', error);
        showToast('保存失败，请重试', 'error');
        return;
      }

      const allTabs = await queryAllTabs();
      const match = allTabs.find((tab) => tab.url === tabUrl);
      if (match) await removeTabs([match.id]);
      await fetchOpenTabs();

      const chip = actionEl.closest('.page-chip');
      if (chip) {
        chip.style.transition = 'opacity 0.2s, transform 0.2s';
        chip.style.opacity = '0';
        chip.style.transform = 'scale(0.85)';
      }
      updateFooter();
      showToast('已保存到稍后阅读');
      setTimeout(() => {
        if (rootEl) renderAll();
      }, 200);
      return;
    }

    if (action === 'check-deferred') {
      const id = actionEl.dataset.deferredId;
      if (!id) return;
      await repo.completeDeferred(id);
      const item = actionEl.closest('.deferred-item');
      if (item) {
        item.classList.add('checked');
        setTimeout(() => {
          item.classList.add('removing');
          setTimeout(() => {
            if (rootEl) renderDeferredColumn();
          }, 260);
        }, 360);
      } else if (rootEl) {
        await renderDeferredColumn();
      }
      showToast('已移入归档');
      return;
    }

    if (action === 'dismiss-deferred') {
      const id = actionEl.dataset.deferredId;
      if (!id) return;
      await repo.dismissDeferred(id);
      const item = actionEl.closest('.deferred-item');
      if (item) {
        item.classList.add('removing');
        setTimeout(() => {
          if (rootEl) renderDeferredColumn();
        }, 260);
      } else if (rootEl) {
        await renderDeferredColumn();
      }
      return;
    }

    if (action === 'close-domain-tabs') {
      const domainId = actionEl.dataset.domainId;
      const group = domainGroups.find((item) => getStableDomainId(item.domain) === domainId);
      if (!group) return;
      // 关闭当前分组实际展示的标签页 ID，避免同域但未出现在分组中的标签页被误关。
      const tabIds = group.tabs.map((tab) => tab.id).filter((id) => id != null);
      await removeTabs(tabIds);
      await fetchOpenTabs();

      const card = actionEl.closest('.mission-card');
      if (soundEnabled()) playCloseSound();
      if (card) {
        if (confettiEnabled()) {
          const rect = card.getBoundingClientRect();
          shootConfetti(rect.left + rect.width / 2, rect.top + rect.height / 2);
        }
        animateCardOut(card);
      }
      updateFooter();
      const groupLabel = group.domain === '__landing-pages__' ? HOME_GROUP_LABEL : friendlyDomain(group.domain);
      showToast(`已关闭 ${groupLabel} 的 ${tabIds.length} 个标签页`);
      setTimeout(() => {
        if (rootEl) renderAll();
      }, 320);
      return;
    }

    if (action === 'dedup-keep-one') {
      const encoded = actionEl.dataset.dupeUrls || '';
      const urls = encoded
        .split(',')
        .map((value) => {
          try {
            return decodeURIComponent(value);
          } catch {
            return '';
          }
        })
        .filter(Boolean);
      if (urls.length === 0) return;
      await closeDuplicateTabs(urls, true);
      if (soundEnabled()) playCloseSound();
      showToast('已关闭重复标签页，每个保留一个');
      await renderAll();
      return;
    }

    if (action === 'close-all-tabs') {
      const realTabIds = openTabs.filter((tab) => isRealTabUrl(tab.url) && tab.id != null).map((tab) => tab.id);
      if (realTabIds.length === 0) return;
      await removeTabs(realTabIds);
      await fetchOpenTabs();
      if (soundEnabled()) playCloseSound();
      rootEl.querySelectorAll('#openTabsMissions .mission-card').forEach((card) => {
        if (confettiEnabled()) {
          const rect = card.getBoundingClientRect();
          shootConfetti(rect.left + rect.width / 2, rect.top + rect.height / 2);
        }
        animateCardOut(card);
      });
      updateFooter();
      showToast(`已关闭全部 ${realTabIds.length} 个标签页`);
      setTimeout(() => {
        if (rootEl) renderAll();
      }, 320);
    }
  }

  /** 处理归档搜索输入 */
  async function handleInput(event) {
    if (event.target.id !== 'archiveSearch') return;
    archiveQuery = event.target.value;
    try {
      const { archived } = await repo.getDeferredSections();
      if (rootEl) renderArchiveList(archived);
    } catch {
      // 忽略
    }
  }

  return {
    async mount(container) {
      controller = new AbortController();
      const { signal } = controller;
      renderShell();
      container.replaceChildren(rootEl);

      rootEl.addEventListener('click', handleClick, { signal });
      rootEl.addEventListener('input', handleInput, { signal });
      // 图片加载失败时隐藏图片，露出首字母兜底（避免内联 onerror 触发 CSP）
      rootEl.addEventListener(
        'error',
        (event) => {
          if (event.target instanceof HTMLImageElement) {
            event.target.classList.add('is-broken');
          }
        },
        { signal, capture: true },
      );

      visibilityHandler = () => {
        if (!document.hidden && rootEl) renderAll();
      };
      document.addEventListener('visibilitychange', visibilityHandler);

      await renderAll();
    },

    destroy() {
      if (controller) {
        controller.abort();
        controller = null;
      }
      if (visibilityHandler) {
        document.removeEventListener('visibilitychange', visibilityHandler);
        visibilityHandler = null;
      }
      rootEl = null;
      refs = {};
      openTabs = [];
      domainGroups = [];
    },
  };
}
