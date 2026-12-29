/**
 * Tauri macOS 适配：仅处理本地文件路径与原生目录选择。
 * Chrome 插件工程不引用此文件，两个运行环境保持独立。
 */

import { invoke } from '@tauri-apps/api/core';
import { downloadDir } from '@tauri-apps/api/path';
import { open } from '@tauri-apps/plugin-dialog';

export function isDesktopRuntime() {
  return typeof window !== 'undefined' && Boolean(window.__TAURI_INTERNALS__);
}

export async function getDownloadsPath() {
  if (!isDesktopRuntime()) return '';
  return downloadDir();
}

export async function chooseDirectoryPath() {
  if (!isDesktopRuntime()) return null;
  const selected = await open({
    directory: true,
    multiple: false,
    title: '选择 Hello 数据导出目录',
  });
  if (Array.isArray(selected)) return selected[0] || null;
  return selected || null;
}

export async function ensureDirectory(path) {
  if (!isDesktopRuntime() || !path) return;
  await invoke('ensure_directory', { path });
}

export async function writeBinaryFile(path, bytes) {
  if (!isDesktopRuntime()) throw new Error('当前不是 Hello macOS 应用');
  const data = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes);
  let binary = '';
  const chunkSize = 0x8000;
  for (let index = 0; index < data.length; index += chunkSize) {
    binary += String.fromCharCode(...data.subarray(index, Math.min(index + chunkSize, data.length)));
  }
  await invoke('write_file', { path, dataBase64: btoa(binary) });
}

export async function saveBackupJson(payload) {
  const downloads = await getDownloadsPath();
  const directory = `${downloads.replace(/[\\/]+$/, '')}/hello_backup`;
  await ensureDirectory(directory);
  const filePath = `${directory}/hello-backup-${new Date().toISOString().replace(/[:.]/g, '-')}.json`;
  const bytes = new TextEncoder().encode(JSON.stringify(payload, null, 2));
  await writeBinaryFile(filePath, bytes);
  return { directoryName: 'hello_backup', filePath };
}
