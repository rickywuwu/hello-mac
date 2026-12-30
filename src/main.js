/**
 * Hello 应用入口：导航壳、视图切换、主题与设置上下文
 */

import './styles/index.css';
import {
  applyCachedTheme,
  initTheme,
  reloadThemeFromDb,
  getThemeMode,
  setThemeMode,
  THEME_LABELS,
  THEME_MODES,
} from './core/theme.js';
import * as repo from './data/repository.js';
import { requestPersistentStorage } from './core/chrome.js';
import { ICONS, showToast } from './core/dom.js';
import { createLogsView } from './features/logs/logs.js';
import { createNotesView } from './features/notes/notes.js';
import { createTodosView } from './features/todos/todos.js';
import { openSettingsModal } from './features/settings/settings.js';

// 页面渲染前先应用缓存主题，避免深浅色闪烁
applyCachedTheme();

const VIEW_DEFS = {
  logs: { label: '工作日志', icon: 'logs', create: (ctx) => createLogsView(ctx) },
  notes: { label: '工作笔记', icon: 'notes', create: () => createNotesView() },
  todos: { label: '待办', icon: 'todos', create: () => createTodosView() },
};

const VIEW_ORDER = ['logs', 'notes', 'todos'];

let settings = { ...repo.DEFAULT_SETTINGS };
let currentViewId = null;
let currentView = null;
let viewRoot = null;
let navEl = null;
let themeBtn = null;

/** 从 URL Hash 读取当前视图 */
function readViewFromHash() {
  const raw = location.hash.replace(/^#\/?/, '');
  return VIEW_DEFS[raw] ? raw : 'logs';
}

/** 更新导航高亮 */
function updateNav(id) {
  if (!navEl) return;
  navEl.querySelectorAll('[data-view]').forEach((button) => {
    const active = button.dataset.view === id;
    button.classList.toggle('is-active', active);
    if (active) button.setAttribute('aria-current', 'page');
    else button.removeAttribute('aria-current');
  });
}

/** 更新右上角主题按钮的图标与提示 */
function updateThemeButton() {
  if (!themeBtn) return;
  const mode = getThemeMode();
  themeBtn.innerHTML = mode === 'system' ? ICONS.monitor : mode === 'light' ? ICONS.sun : ICONS.moon;
  themeBtn.title = `主题：${THEME_LABELS[mode]}（点击切换）`;
  themeBtn.dataset.mode = mode;
}

/** 循环切换主题：跟随系统 → 浅色 → 深色 */
async function handleThemeCycle() {
  const mode = getThemeMode();
  const next = THEME_MODES[(THEME_MODES.indexOf(mode) + 1) % THEME_MODES.length];
  await setThemeMode(next);
  settings = { ...settings, theme: next };
  updateThemeButton();
  showToast(`主题：${THEME_LABELS[next]}`);
}

/** 切换视图（Hash 导航） */
function navigate(id) {
  if (!VIEW_DEFS[id]) id = 'logs';
  const targetHash = `#/${id}`;
  if (location.hash === targetHash || (!location.hash && id === 'logs')) {
    if (currentViewId !== id || !currentView) void switchView(id);
    return;
  }
  location.hash = targetHash;
}

/** 销毁旧视图并挂载新视图 */
async function switchView(id, { force = false } = {}) {
  if (!VIEW_DEFS[id]) id = 'logs';
  if (!force && id === currentViewId && currentView) return;

  if (currentView) {
    try {
      const flushed = await currentView.flushPendingChanges?.();
      if (flushed === false) {
        showToast('数据保存冲突，请刷新当前页面后重试', 'error');
        if (currentViewId) location.hash = `#/${currentViewId}`;
        return;
      }
      await currentView.destroy({ flush: false });
    } catch (error) {
      console.warn('[hello] 销毁视图失败:', error);
      showToast('数据保存失败，请重试', 'error');
      return;
    }
    currentView = null;
  }

  currentViewId = id;
  updateNav(id);

  if (viewRoot) {
    viewRoot.innerHTML = '';
    viewRoot.scrollTop = 0;
  }

  try {
    const view = VIEW_DEFS[id].create(ctx);
    currentView = view;
    await view.mount(viewRoot);
  } catch (error) {
    console.error('[hello] 视图渲染失败:', error);
    if (viewRoot && currentViewId === id) {
      viewRoot.innerHTML = '<div class="view-error">页面加载失败，请刷新重试。</div>';
    }
  }
}

/** 应用上下文：供各视图读取配置、切换页面与恢复后刷新 */
const ctx = {
  getSettings: () => settings,
  patchSettings(partial) {
    settings = { ...settings, ...partial };
    if (partial.noteTags) currentView?.setTagOptions?.(partial.noteTags);
  },
  navigate,
  updateThemeButton,
  async flushPendingChanges() {
    if (!currentView?.flushPendingChanges) return true;
    return currentView.flushPendingChanges();
  },
  async reloadAll() {
    try {
      settings = await repo.getAllSettings();
    } catch {
      settings = { ...repo.DEFAULT_SETTINGS };
    }
    await reloadThemeFromDb();
    updateThemeButton();
    // 备份恢复/清空数据后重建当前视图，并丢弃旧视图中尚未落盘的草稿
    if (currentView) {
      try {
        await currentView.destroy({ flush: false });
      } catch (error) {
        console.warn('[hello] 销毁旧视图失败:', error);
      }
      currentView = null;
    }
    if (viewRoot) viewRoot.innerHTML = '';
    await switchView(currentViewId || 'logs', { force: true });
  },
};

/** 打开设置弹窗 */
function openSettings() {
  void openSettingsModal(ctx);
}

/** 渲染应用外壳 */
function renderShell() {
  const app = document.getElementById('app');
  if (!app) return;
  app.innerHTML = `
    <header class="app-header">
      <div class="app-header-inner">
        <a class="brand" href="#/logs" aria-label="Hello 工作台">
          <span class="brand-name">Hello</span><span class="brand-mark"></span>
        </a>
        <span class="app-context">个人工作台</span>
        <span class="app-header-divider" aria-hidden="true"></span>
        <nav class="app-nav" id="appNav" aria-label="主导航">
          ${VIEW_ORDER.map(
            (id) =>
              `<button class="nav-item" type="button" data-view="${id}">${ICONS[VIEW_DEFS[id].icon]}<span>${VIEW_DEFS[id].label}</span></button>`,
          ).join('')}
        </nav>
        <div class="app-actions">
          <span class="local-status" title="数据只保存在本机 SQLite 数据库中"><span class="local-status-dot"></span>本机</span>
          <button class="icon-btn" id="themeBtn" type="button" aria-label="切换主题"></button>
          <button class="icon-btn" id="settingsBtn" type="button" title="应用设置" aria-label="应用设置">${ICONS.settings}</button>
        </div>
      </div>
    </header>
    <main class="app-main" id="viewRoot"></main>`;

  viewRoot = document.getElementById('viewRoot');
  navEl = document.getElementById('appNav');
  themeBtn = document.getElementById('themeBtn');

  navEl.addEventListener('click', (event) => {
    const button = event.target.closest('[data-view]');
    if (button) navigate(button.dataset.view);
  });

  app.querySelector('.brand')?.addEventListener('click', (event) => {
    event.preventDefault();
    navigate('logs');
  });

  document.getElementById('settingsBtn')?.addEventListener('click', openSettings);
  themeBtn?.addEventListener('click', () => {
    void handleThemeCycle();
  });
}

/** 应用启动 */
async function boot() {
  renderShell();
  await initTheme();
  // 尽力请求持久化存储，避免设备压力下本地工作数据被浏览器回收
  await requestPersistentStorage();

  try {
    settings = await repo.getAllSettings();
  } catch (error) {
    console.warn('[hello] 读取设置失败:', error);
    settings = { ...repo.DEFAULT_SETTINGS };
  }
  updateThemeButton();

  // 迁移旧版 chrome.storage.local 中的稍后阅读数据
  try {
    const migrated = await repo.migrateLegacyDeferred();
    if (migrated > 0) console.info(`[hello] 已迁移 ${migrated} 条旧版稍后阅读数据`);
  } catch (error) {
    console.warn('[hello] 迁移稍后阅读数据失败:', error);
  }

  // 迁移笔记存储：补齐摘要/纯文本索引，并将历史 Base64 图片转为 SQLite BLOB
  try {
    const noteMigrated = await repo.migrateNoteStorage();
    if (noteMigrated) console.info('[hello] 已完成笔记存储 v2 迁移');
  } catch (error) {
    console.warn('[hello] 迁移笔记存储失败:', error);
  }

  window.addEventListener('hashchange', () => {
    const id = readViewFromHash();
    if (id !== currentViewId || !currentView) void switchView(id);
  });
  document.addEventListener('visibilitychange', () => {
    if (document.hidden) void ctx.flushPendingChanges();
  });

  await switchView(readViewFromHash(), { force: true });
}

boot().catch((error) => {
  console.error('[hello] 启动失败:', error);
  const app = document.getElementById('app');
  if (app) app.innerHTML = '<div class="view-error">Hello 启动失败，请刷新页面重试。</div>';
});
