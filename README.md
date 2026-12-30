# Hello macOS 原生版

Hello macOS 是 Hello 工作台的独立原生应用，使用 Swift + SwiftUI + AppKit 编写，富文本笔记使用单个 WKWebView + wangEditor 5，数据保存在本机系统 SQLite3。原 Tauri 版本已完全移除，旧源码可从 Git 历史找回，不再迁移旧版数据。

- 版本：V0.1.0
- 作者：Ricky
- 最低系统：macOS 13+
- 仓库：[rickywuwu/hello-mac](https://github.com/rickywuwu/hello-mac)

## 三个仓库的边界

| 仓库 | 用途 | 产物 |
| --- | --- | --- |
| [hello](https://github.com/rickywuwu/hello) | Chrome 插件、普通网页版源码 | `hello/extension/`、`web/` |
| [hello-extension](https://github.com/rickywuwu/hello-extension) | 可直接加载的 Chrome 扩展包 | 解压后加载到 `chrome://extensions` |
| [hello-mac](https://github.com/rickywuwu/hello-mac) | 原生 macOS 应用 | `Hello.app`、DMG |

Mac 原生版与 Chrome 端不共享运行时数据库，也不做历史数据迁移。

## 功能

- 工作日志：按日期记录、历史日志、回到今天、为选中日期添加待办、自动保存
- 日历：周一起始的 42 格月历、当日列表、日志跳转、待办与日程、重复规则（每日 / 工作日 / 每周 / 每月）、提醒
- 工作笔记：目录、标签、搜索分页、单个 WKWebView + wangEditor 5 富文本编辑器、图片（SQLite BLOB，`hello-asset://` 引用）、粘贴/插入图片、保存版本冲突保护
- 待办：优先级（低/中/高）、重要程度（普通/重要/紧急）、快捷截止时间、完成状态与重复发生完成记录
- 快捷链接：管理、分组、搜索、打开校验（仅 HTTP/HTTPS）、全局快捷键（默认 ⌘⇧K）与独立 NSPanel 浮层、前台双击 Command 唤起
- 设置：主题跟随系统/浅色/深色、问候语称呼、快捷键、通知权限指引、SQLite 快照备份与恢复、Markdown 归档导出
- 窗口与驻留：关闭主窗口保留进程，菜单栏可恢复窗口、打开快捷链接、退出；⌘Q 退出前等待保存

## 性能说明：单段超长文本（方案 A）

Spike 实测（[spikes/editor-perf](spikes/editor-perf)）：5 万字多段笔记输入到下一帧 P95 约 19ms，但单段 5 万字 P95 约 178ms，超过 100ms 目标。

因此编辑器加载笔记、粘贴超长纯文本时执行**方案 A**：单段超过 2,000 字按句末标点拆成多个段落（不修改文字内容），保存后持久化分段结构；正常多段笔记不受影响。

## 构建与安装

需要 Xcode Command Line Tools（Swift 5.9+）。

```bash
cd /Users/ricky/workplace/java_place/outproject/hello-mac
swift test                     # 运行核心单元测试
./Scripts/build-dmg.sh         # 构建 Release App 并生成 DMG
```

构建产物：

```text
build/Hello.app
build/Hello-0.1.0.dmg
```

安装：

1. 双击打开 `build/Hello-0.1.0.dmg`。
2. 将 `Hello.app` 拖入 `Applications`。
3. 首次打开如果系统提示未验证开发者（当前为 ad-hoc 签名，未配置 Developer ID 与公证），请在 Finder 中右键 `Hello.app` → 打开。正式分发前需补充 Developer ID 签名和公证。

也可以直接运行：

```bash
open build/Hello.app
```

## 数据位置

```text
~/Library/Application Support/com.rickywuwu.hello.native/Hello.sqlite3
```

- SQLite 开启 WAL、`synchronous=FULL`、`foreign_keys=ON` 和事务写入。
- 图片保存在 `note_assets` BLOB 表，笔记正文只保存 `hello-asset://<id>`。
- 现有 Chrome/Tauri 旧库不会被读取、覆盖或删除；原生版从空库开始。
- 数据库和导出文件默认未加密，请配合 FileVault 与本地权限管理使用。

## 目录结构

```text
hello-mac/
├── Package.swift                 # SwiftPM 原生工程定义
├── Sources/
│   ├── HelloMacCore/             # 模型、SQLite、Repository、循环规则、备份、Markdown 导出
│   └── HelloMac/                 # AppKit/SwiftUI 界面、编辑器桥接、快捷面板、提醒服务
├── Tests/HelloMacTests/          # 核心单元测试
├── Resources/editor/             # 打包进 App 的 wangEditor 5 资源
├── Packaging/Info.plist          # App Bundle 配置
├── Scripts/build-dmg.sh          # Release 构建与 DMG 打包
├── docs/                         # 原生技术方案与功能规格
└── spikes/editor-perf/           # WKWebView + wangEditor 性能验证 Spike
```
