/**
 * 主题管理：跟随系统 / 浅色 / 深色，以及多套深色配色
 * - 首屏同步读取 localStorage 缓存，避免闪烁
 * - 以 IndexedDB 中的设置为最终数据源
 * - 系统模式监听 prefers-color-scheme，实时切换无需刷新
 */

import { getSetting, setSetting } from '../data/repository.js';

export const THEME_MODES = ['system', 'light', 'dark'];
export const THEME_LABELS = {
  system: '跟随系统',
  light: '浅色模式',
  dark: '深色模式',
};

/** 深色配色元数据：colors 用于设置面板预览（背景 / 面板 / 文字） */
export const DARK_PALETTES = [
  {
    id: 'dark-plus',
    label: 'Dark+（默认）',
    description: 'VS Code 默认深色 · #1E1E1E',
    colors: ['#1e1e1e', '#252526', '#d4d4d4'],
  },
  {
    id: 'one-dark-pro',
    label: 'One Dark Pro',
    description: '柔和蓝灰 · #282C34',
    colors: ['#282c34', '#30353f', '#abb2bf'],
  },
  {
    id: 'tokyo-night',
    label: 'Tokyo Night',
    description: '蓝紫暗调 · #1A1B27',
    colors: ['#1a1b27', '#24283b', '#c0caf5'],
  },
  {
    id: 'tokyo-night-storm',
    label: 'Tokyo Night Storm',
    description: 'Storm 变体 · #16161E',
    colors: ['#16161e', '#1f2335', '#c0caf5'],
  },
  {
    id: 'nord',
    label: 'Nord',
    description: '日间蓝灰 · #2E3440',
    colors: ['#2e3440', '#3b4252', '#eceff4'],
  },
  {
    id: 'dark-islands',
    label: 'Dark Islands',
    description: '极深黑紫 · #131217',
    colors: ['#131217', '#1b1a21', '#e4e2ea'],
  },
];

export const DARK_PALETTE_IDS = DARK_PALETTES.map((palette) => palette.id);
export const DEFAULT_DARK_PALETTE = 'dark-plus';

const STORAGE_KEY = 'hello-theme';
const PALETTE_STORAGE_KEY = 'hello-dark-palette';
const mediaQuery =
  typeof window !== 'undefined' && typeof window.matchMedia === 'function'
    ? window.matchMedia('(prefers-color-scheme: dark)')
    : null;

let currentMode = 'system';
let currentPalette = DEFAULT_DARK_PALETTE;
let systemListenerBound = false;

/** 规范化主题模式 */
function normalizeMode(mode) {
  return THEME_MODES.includes(mode) ? mode : 'system';
}

/**
 * 规范化深色配色 ID，非法值回退到 Dark+
 * @param {unknown} palette 配色 ID
 * @returns {string}
 */
export function normalizeDarkPalette(palette) {
  return DARK_PALETTE_IDS.includes(palette) ? palette : DEFAULT_DARK_PALETTE;
}

/**
 * 获取深色配色元数据
 * @param {unknown} palette 配色 ID
 * @returns {{ id: string, label: string, description: string, colors: string[] }}
 */
export function getDarkPaletteMeta(palette) {
  const id = normalizeDarkPalette(palette);
  return DARK_PALETTES.find((item) => item.id === id) || DARK_PALETTES[0];
}

/** 计算实际生效的明暗主题 */
function resolveTheme(mode) {
  if (mode === 'light' || mode === 'dark') return mode;
  return mediaQuery?.matches ? 'dark' : 'light';
}

/** 将当前模式与深色配色写入 DOM */
function applyTheme() {
  const resolved = resolveTheme(currentMode);
  const root = document.documentElement;
  root.dataset.theme = resolved;
  root.dataset.themeMode = currentMode;
  root.dataset.darkPalette = currentPalette;
}

/** 同步写入 localStorage 缓存 */
function mirrorCache() {
  try {
    localStorage.setItem(STORAGE_KEY, currentMode);
    localStorage.setItem(PALETTE_STORAGE_KEY, currentPalette);
  } catch {
    // localStorage 不可用时忽略
  }
}

/** 获取当前主题模式 */
export function getThemeMode() {
  return currentMode;
}

/** 获取当前深色配色 ID */
export function getDarkPalette() {
  return currentPalette;
}

/** 获取当前实际生效的明暗主题 */
export function getResolvedTheme() {
  return resolveTheme(currentMode);
}

/**
 * 同步应用缓存主题（在页面渲染前调用）
 */
export function applyCachedTheme() {
  let cachedMode = 'system';
  let cachedPalette = DEFAULT_DARK_PALETTE;
  try {
    cachedMode = normalizeMode(localStorage.getItem(STORAGE_KEY) || 'system');
    cachedPalette = normalizeDarkPalette(localStorage.getItem(PALETTE_STORAGE_KEY) || DEFAULT_DARK_PALETTE);
  } catch {
    cachedMode = 'system';
    cachedPalette = DEFAULT_DARK_PALETTE;
  }
  currentMode = cachedMode;
  currentPalette = cachedPalette;
  applyTheme();
}

/**
 * 初始化主题：应用缓存、绑定系统主题监听、与数据库对齐
 * @returns {Promise<string>} 当前模式
 */
export async function initTheme() {
  applyCachedTheme();

  if (!systemListenerBound && mediaQuery) {
    mediaQuery.addEventListener('change', () => {
      if (currentMode === 'system') applyTheme();
    });
    systemListenerBound = true;
  }

  try {
    const [storedMode, storedPalette] = await Promise.all([
      getSetting('theme', null),
      getSetting('darkPalette', null),
    ]);
    let changed = false;
    if (THEME_MODES.includes(storedMode)) {
      currentMode = storedMode;
      changed = true;
    }
    if (DARK_PALETTE_IDS.includes(storedPalette)) {
      currentPalette = storedPalette;
      changed = true;
    }
    if (changed) {
      mirrorCache();
      applyTheme();
    }
  } catch {
    // 数据库不可用时沿用缓存
  }
  return currentMode;
}

/**
 * 从数据库重新加载主题与深色配色（备份恢复后调用）
 */
export async function reloadThemeFromDb() {
  try {
    const [storedMode, storedPalette] = await Promise.all([
      getSetting('theme', 'system'),
      getSetting('darkPalette', DEFAULT_DARK_PALETTE),
    ]);
    currentMode = normalizeMode(storedMode);
    currentPalette = normalizeDarkPalette(storedPalette);
  } catch {
    currentMode = 'system';
    currentPalette = DEFAULT_DARK_PALETTE;
  }
  mirrorCache();
  applyTheme();
  return currentMode;
}

/**
 * 设置主题模式并持久化
 * @param {'system'|'light'|'dark'} mode 主题模式
 */
export async function setThemeMode(mode) {
  currentMode = normalizeMode(mode);
  mirrorCache();
  applyTheme();
  try {
    await setSetting('theme', currentMode);
  } catch {
    // 持久化失败时仍保留本次会话内的主题切换
  }
  return currentMode;
}

/**
 * 设置深色配色并持久化
 * @param {string} palette 配色 ID
 * @returns {Promise<string>} 实际生效的配色 ID
 */
export async function setDarkPalette(palette) {
  currentPalette = normalizeDarkPalette(palette);
  mirrorCache();
  applyTheme();
  try {
    await setSetting('darkPalette', currentPalette);
  } catch {
    // 持久化失败时仍保留本次会话内的配色切换
  }
  return currentPalette;
}
