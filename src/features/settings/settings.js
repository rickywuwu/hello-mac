/**
 * 插件设置：主题切换、基础配置、数据备份与恢复
 */

import * as repo from '../../data/repository.js';
import { availableTags, parseTags } from '../notes/note-utils.js';
import { validateBackup } from '../../core/backup.js';
import {
  THEME_LABELS,
  DARK_PALETTES,
  getThemeMode,
  setThemeMode,
  getDarkPalette,
  getDarkPaletteMeta,
  setDarkPalette,
} from '../../core/theme.js';
import { showModal, confirmDialog } from '../../core/modal.js';
import { ICONS, showToast } from '../../core/dom.js';
import { escapeHtml, debounce } from '../../core/utils.js';
import { todayKey } from '../../core/date.js';
import {
  exportMarkdown,
  getMarkdownDirectory,
  getMarkdownDirectoryName,
  MARKDOWN_DEFAULT_DIRECTORY,
} from '../../core/markdown.js';
import { isDesktopRuntime, saveBackupJson } from '../../core/desktop.js';

/**
 * 打开设置弹窗
 * @param {{ patchSettings: (partial: object) => void, updateThemeButton: () => void, reloadAll: () => Promise<void> }} ctx 应用上下文
 */
export async function openSettingsModal(ctx) {
  let settings;
  let counts;
  let tags;
  try {
    [settings, counts] = await Promise.all([repo.getAllSettings(), repo.getDataCounts()]);
    tags = availableTags(settings.noteTags, Array.isArray(settings.noteTags) ? [] : await repo.listNoteSummaries());
  } catch (error) {
    console.error('[hello] 读取设置失败:', error);
    showToast('读取设置失败，请重试', 'error');
    return;
  }

  const content = `
    <div class="settings">
      <section class="settings-section">
        <div class="settings-section-head">
          <h4>主题</h4>
          <p class="settings-hint">跟随系统会随 macOS 的深色 / 浅色自动切换，无需刷新。</p>
        </div>
        <div class="segmented" role="radiogroup" aria-label="主题模式">
          <button class="segmented-item" type="button" role="radio" data-theme-option="system">${ICONS.monitor}<span>跟随系统</span></button>
          <button class="segmented-item" type="button" role="radio" data-theme-option="light">${ICONS.sun}<span>浅色模式</span></button>
          <button class="segmented-item" type="button" role="radio" data-theme-option="dark">${ICONS.moon}<span>深色模式</span></button>
        </div>
        <div class="field-row palette-row">
          <label class="field-label" for="settingDarkPalette">深色配色</label>
          <span class="palette-control">
            <span class="palette-preview" id="palettePreview" aria-hidden="true"></span>
            <select id="settingDarkPalette" aria-label="深色配色">
              ${DARK_PALETTES.map(
                (palette) =>
                  `<option value="${palette.id}"${palette.id === getDarkPalette() ? ' selected' : ''}>${escapeHtml(palette.label)}</option>`,
              ).join('')}
            </select>
          </span>
        </div>
        <p class="settings-hint" id="paletteHint">在深色模式或系统深色下生效；当前：${escapeHtml(getDarkPaletteMeta(getDarkPalette()).description)}</p>
      </section>

      <section class="settings-section">
        <h4>基础配置</h4>
        <label class="field-row">
          <span class="field-label">问候语称呼</span>
          <input id="settingDisplayName" type="text" maxlength="20" placeholder="可选，例如：Ricky" value="${escapeHtml(settings.displayName || '')}" autocomplete="off">
        </label>
      </section>

      <section class="settings-section">
        <h4>笔记标签</h4>
        <form class="tag-form">
          <input type="text" aria-label="新标签" placeholder="输入标签名称，按回车添加" autocomplete="off">
          <button class="btn btn-sm" type="submit">添加</button>
        </form>
        <div class="tag-choices" id="settingTags"></div>
        <p class="settings-hint">在笔记中点击标签即可多选。这里移除标签会保留已有笔记上的标记。</p>
      </section>

      <section class="settings-section">
        <h4>数据备份</h4>
        <p class="settings-hint">所有数据仅保存在本机 SQLite 文件中。JSON 可用于完整恢复，Markdown 便于阅读和长期归档。</p>
        <div class="backup-actions">
          <button class="btn ghost btn-sm" id="btnExport" type="button">${ICONS.archive}<span>导出备份</span></button>
          <button class="btn ghost btn-sm" id="btnExportMarkdown" type="button">${ICONS.archive}<span>导出 Markdown</span></button>
          <button class="btn ghost btn-sm" id="btnImport" type="button">${ICONS.refresh}<span>导入恢复</span></button>
          <button class="btn danger-ghost btn-sm" id="btnReset" type="button">${ICONS.trash}<span>清空数据</span></button>
          <input type="file" id="importFile" accept="application/json,.json" hidden>
        </div>
        <div class="export-directory-row">
          <span class="settings-hint" id="markdownDirectoryName">默认目录：~/Downloads/${MARKDOWN_DEFAULT_DIRECTORY}</span>
          <button class="link-btn" id="btnChooseMarkdownDirectory" type="button">选择 / 更换目录</button>
        </div>
        <div class="settings-hint">数据库默认位于 ~/Library/Application Support/com.rickywuwu.hello/hello.sqlite3；备份默认导出到 ~/Downloads/hello_backup，也可以选择团队共享的本地目录。</div>
        <div class="data-counts" id="dataCounts">当前数据：日志 ${counts.logs} 篇 · 笔记 ${counts.notes} 条 · 图片 ${counts.noteImages || 0} 张 · 待办 ${counts.todos} 项 · 稍后阅读 ${counts.deferred} 条</div>
      </section>

      <p class="settings-about">Hello V0.1.0 · 纯本地、离线可用的 macOS 工作台</p>
    </div>`;

  const footer = '<button class="btn primary" type="button" data-modal-close data-modal-value="done">完成</button>';

  await showModal({
    title: '应用设置',
    content,
    footer,
    className: 'modal-lg',
    onMount(modal, close) {
      const form = modal.querySelector('.tag-form');
      const input = form.querySelector('input');
      const list = modal.querySelector('#settingTags');
      function drawTags() {
        list.innerHTML = tags.map((tag, i) =>
          `<button type="button" class="tag-choice" data-index="${i}" aria-label="移除标签 ${escapeHtml(tag)}">${escapeHtml(tag)} ×</button>`
        ).join('');
      }
      drawTags();
      async function saveTags(next, adding) {
        if (input.disabled) return;
        input.disabled = true;
        try {
          await repo.setSetting('noteTags', next);
          tags = next;
          ctx.patchSettings({ noteTags: tags });
          drawTags();
          if (adding) input.value = '';
        } catch {
          showToast('标签保存失败，请重试', 'error');
        } finally {
          input.disabled = false;
          if (adding && input.isConnected) input.focus();
        }
      }
      form.addEventListener('submit', (event) => {
        event.preventDefault();
        const additions = parseTags(input.value, Infinity);
        if (!additions.length) return showToast('请输入标签名称');
        const next = parseTags([...tags, ...additions], Infinity);
        if (next.length === tags.length) return showToast('标签已存在');
        void saveTags(next, true);
      });
      list.addEventListener('click', (event) => {
        const button = event.target.closest('[data-index]');
        if (button) void saveTags(tags.filter((_, i) => i !== Number(button.dataset.index)), false);
      });
      const markTheme = (mode) => {
        modal.querySelectorAll('[data-theme-option]').forEach((button) => {
          const active = button.dataset.themeOption === mode;
          button.classList.toggle('is-active', active);
          button.setAttribute('aria-checked', String(active));
        });
      };
      markTheme(getThemeMode());

      const directoryLabel = modal.querySelector('#markdownDirectoryName');
      getMarkdownDirectoryName()
        .then((name) => {
          if (directoryLabel && name) directoryLabel.textContent = `Markdown 目录：${name}`;
        })
        .catch(() => {});

      // 主题切换
      modal.querySelectorAll('[data-theme-option]').forEach((button) => {
        button.addEventListener('click', async () => {
          const mode = button.dataset.themeOption;
          await setThemeMode(mode);
          markTheme(getThemeMode());
          ctx.patchSettings({ theme: getThemeMode() });
          ctx.updateThemeButton();
          showToast(`主题已切换为${THEME_LABELS[mode]}`);
        });
      });

      // 深色配色选择
      const paletteSelect = modal.querySelector('#settingDarkPalette');
      const palettePreview = modal.querySelector('#palettePreview');
      const paletteHint = modal.querySelector('#paletteHint');
      const renderPalettePreview = (palette) => {
        const meta = getDarkPaletteMeta(palette);
        if (palettePreview) {
          palettePreview.replaceChildren(
            ...meta.colors.map((color) => {
              const swatch = document.createElement('span');
              swatch.className = 'palette-swatch';
              swatch.style.backgroundColor = color;
              return swatch;
            }),
          );
          palettePreview.title = meta.label;
        }
        if (paletteHint) {
          paletteHint.textContent = `在深色模式或系统深色下生效；当前：${meta.description}`;
        }
      };
      renderPalettePreview(paletteSelect.value);
      paletteSelect.addEventListener('change', async () => {
        await setDarkPalette(paletteSelect.value);
        const applied = getDarkPalette();
        paletteSelect.value = applied;
        renderPalettePreview(applied);
        ctx.patchSettings({ darkPalette: applied });
        showToast(`深色配色已切换为 ${getDarkPaletteMeta(applied).label}`);
      });

      // 问候语称呼
      const nameInput = modal.querySelector('#settingDisplayName');
      const saveName = debounce(async () => {
        const value = String(nameInput.value || '').trim();
        try {
          await repo.setSetting('displayName', value);
          ctx.patchSettings({ displayName: value });
        } catch (error) {
          console.error('[hello] 保存称呼失败:', error);
        }
      }, 400);
      nameInput.addEventListener('input', () => saveName());
      nameInput.addEventListener('blur', () => saveName.flush());
      nameInput.addEventListener('keydown', (event) => {
        if (event.key === 'Enter') {
          saveName.flush();
          nameInput.blur();
        }
      });

      // 导出备份
      const exportBtn = modal.querySelector('#btnExport');
      exportBtn.addEventListener('click', async () => {
        exportBtn.disabled = true;
        try {
          if (!(await ctx.flushPendingChanges())) return;
          const payload = await repo.exportBackup();
          if (isDesktopRuntime()) {
            const result = await saveBackupJson(payload);
            showToast(`备份已导出到 ${result.directoryName}`);
          } else {
            const blob = new Blob([JSON.stringify(payload, null, 2)], { type: 'application/json' });
            const url = URL.createObjectURL(blob);
            const anchor = document.createElement('a');
            anchor.href = url;
            anchor.download = `hello-backup-${todayKey()}.json`;
            document.body.appendChild(anchor);
            anchor.click();
            anchor.remove();
            setTimeout(() => URL.revokeObjectURL(url), 1000);
            showToast('备份已导出');
          }
        } catch (error) {
          console.error('[hello] 导出备份失败:', error);
          showToast('导出失败，请重试', 'error');
        } finally {
          exportBtn.disabled = false;
        }
      });

      // Markdown 导出：目录句柄只保存在本机设置中，不会进入 JSON 备份。
      const markdownBtn = modal.querySelector('#btnExportMarkdown');
      const chooseDirectoryBtn = modal.querySelector('#btnChooseMarkdownDirectory');
      const runMarkdownExport = async (forceChoose = false) => {
        markdownBtn.disabled = true;
        chooseDirectoryBtn.disabled = true;
        try {
          if (!(await ctx.flushPendingChanges())) return;
          const result = await exportMarkdown({ forceChoose });
          if (directoryLabel) directoryLabel.textContent = `Markdown 目录：${result.directoryName}`;
          showToast('Markdown 已导出到本地目录');
        } catch (error) {
          if (error?.name !== 'AbortError') {
            console.error('[hello] 导出 Markdown 失败:', error);
            showToast(error?.message || 'Markdown 导出失败，请重试', 'error');
          }
        } finally {
          markdownBtn.disabled = false;
          chooseDirectoryBtn.disabled = false;
        }
      };
      markdownBtn.addEventListener('click', () => void runMarkdownExport(false));
      chooseDirectoryBtn.addEventListener('click', () => void runMarkdownExport(true));

      // 导入恢复
      const importBtn = modal.querySelector('#btnImport');
      const fileInput = modal.querySelector('#importFile');
      importBtn.addEventListener('click', () => fileInput.click());
      fileInput.addEventListener('change', async () => {
        const file = fileInput.files?.[0];
        fileInput.value = '';
        if (!file) return;

        let payload;
        try {
          payload = JSON.parse(await file.text());
        } catch {
          showToast('备份文件不是有效的 JSON', 'error');
          return;
        }
        const check = validateBackup(payload);
        if (!check.ok) {
          showToast(check.error || '备份文件格式不正确', 'error');
          return;
        }
        const summary = check.summary;
        const confirmed = await confirmDialog({
          title: '导入并恢复备份',
          message: `将恢复：日志 ${summary.logs} 篇、笔记 ${summary.notes} 条${summary.noteImages !== undefined ? `（含图片 ${summary.noteImages} 张）` : ''}、待办 ${summary.todos} 项、稍后阅读 ${summary.deferred} 条、设置 ${summary.settings} 项。导入会覆盖当前全部数据，确定继续吗？`,
          confirmText: '覆盖并恢复',
          cancelText: '取消',
          danger: true,
        });
        if (!confirmed) return;

        try {
          await repo.restoreBackup(payload);
          close('restored');
          await ctx.reloadAll();
          showToast('备份已恢复');
        } catch (error) {
          console.error('[hello] 恢复备份失败:', error);
          showToast('恢复失败，请重试', 'error');
        }
      });

      // 清空数据
      const resetBtn = modal.querySelector('#btnReset');
      resetBtn.addEventListener('click', async () => {
        const confirmed = await confirmDialog({
          title: '清空数据',
          message: '确定清空日志、笔记、待办和稍后阅读吗？设置与主题会保留，此操作不可恢复，建议先导出备份。',
          confirmText: '清空',
          cancelText: '取消',
          danger: true,
        });
        if (!confirmed) return;
        try {
          await repo.resetWorkData();
          close('reset');
          await ctx.reloadAll();
          showToast('数据已清空');
        } catch (error) {
          console.error('[hello] 清空数据失败:', error);
          showToast('清空失败，请重试', 'error');
        }
      });
    },
  });
}
