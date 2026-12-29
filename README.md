# Hello macOS

Hello macOS 是 Hello 工作台的独立 Tauri 版本，面向团队内部使用。它与
`../hello` Chrome 插件是两个独立工程：Chrome 插件继续负责浏览器标签页管理，
本项目只提供工作日志、工作笔记、TodoList 和本地备份。

## 特性

- 工作日志：按日期记录、历史日志、日历切换、自动保存
- 工作笔记：目录、标签、搜索、富文本、图片、表格、代码块、列表
- TodoList：完成状态、优先级、重要程度、截止日期和快捷截止时间
- IndexedDB 本地持久化，无后端、无联网数据同步
- JSON 完整备份与恢复
- Markdown 导出到本地目录，默认 `~/Downloads/hello_backup`
- 跟随 macOS / 手动浅色 / 手动深色三种主题
- Tauri 原生 macOS 窗口与 DMG 安装包

## 开发

```bash
npm install
npm test
npm run tauri:dev
```

## 构建 DMG

```bash
npm run tauri:build
```

默认构建当前机器架构。团队分发建议构建 Universal DMG（需要安装两个 Rust
目标）：

```bash
rustup target add x86_64-apple-darwin aarch64-apple-darwin
npm run tauri:build:universal
```

Universal 产物：

```text
src-tauri/target/universal-apple-darwin/release/bundle/dmg/Hello_0.1.0_universal.dmg
```

当前已在 Intel Mac 上验证 Universal 二进制，包含 `x86_64` 与 `arm64` 两种架构。

## 数据与安全

数据只保存在本机 WebView 的 IndexedDB 中。导出时由 Tauri 原生层写入用户选择的
本地目录，不上传工作内容。Chrome 插件中的 IndexedDB 不会自动与本 App 共用；
首次使用另一端时，请通过设置中的 JSON 备份导入恢复数据。

当前 DMG 未配置 Apple Developer ID 签名和公证，适合团队内部传递。首次打开时
如果 macOS 出现安全提示，可在“系统设置 → 隐私与安全性”中允许打开。正式对外
分发前再补充签名、公证和自动更新即可。
