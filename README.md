# Hello macOS

Hello macOS 是 Hello 工作台的独立 Tauri macOS 应用，和 Chrome 插件完全分开维护。
它不依赖 Chrome、浏览器扩展权限或后端服务，适合团队内部离线使用。

## 三个仓库的边界

| 仓库 | 用途 | 产物 |
| --- | --- | --- |
| [hello](https://github.com/rickywuwu/hello) | Chrome 插件源码、普通网页版源码 | `hello/extension/` |
| [hello-extension](https://github.com/rickywuwu/hello-extension) | 可直接加载的 Chrome 扩展包 | 解压后加载到 `chrome://extensions` |
| [hello-mac](https://github.com/rickywuwu/hello-mac) | 独立 Tauri macOS 应用 | DMG |

Chrome 端和 Mac 端只共享产品设计与 JSON 备份格式，不共享运行时数据库。需要迁移数据时，
在一端导出 JSON，再在另一端导入恢复。

## 特性

- 工作日志：按日期记录、历史日志、日历切换、自动保存
- 工作笔记：目录、标签、搜索、wangEditor 富文本、图片、表格、代码块、列表
- TodoList：完成状态、优先级、重要程度、截止日期和快捷截止时间
- SQLite 本地持久化：日志、笔记、笔记索引、图片 BLOB、待办、设置均落盘
- JSON 完整备份/恢复，Markdown 导出到本地目录
- 跟随 macOS 系统、浅色、深色三种主题
- Tauri 原生窗口与 DMG 安装包

## 数据位置与迁移

主数据库默认位于：

```text
~/Library/Application Support/com.rickywuwu.hello/hello.sqlite3
```

数据库使用 WAL 日志和事务写入，笔记图片以 SQLite BLOB 保存。首次启动新版时，若发现旧版
`hello-workbench` IndexedDB 且 SQLite 为空，会自动迁移一次；迁移完成后会写入 SQLite 元信息，
不会因为后续清空数据而重复导入。仍建议升级前先导出 JSON。

当前 SQLite 文件未加密。团队使用时应配合 macOS 登录账户、FileVault 和权限管理；JSON 备份
同样是未加密文件。

## 开发

```bash
npm install
npm test
npm run dev
```

普通 Vite 页面只用于检查构建，不提供 SQLite IPC。完整功能请使用：

```bash
npm run tauri:dev
```

Rust 侧检查：

```bash
cd src-tauri
cargo fmt --check
cargo check
```

## 构建 DMG

```bash
npm run tauri:build
```

构建当前机器架构。团队分发可构建 Universal DMG：

```bash
rustup target add x86_64-apple-darwin aarch64-apple-darwin
npm run tauri:build:universal
```

构建产物位于：

```text
src-tauri/target/*/release/bundle/dmg/
```

当前工程未配置 Apple Developer ID 签名和公证，适合内部传递。正式分发前再补充签名、
公证和自动更新。
