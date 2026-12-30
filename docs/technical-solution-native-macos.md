# Hello macOS 原生化技术方案与可行性评审

版本：V0.1 设计评审

日期：2026-12-30

## 1. 结论

当前方案可行，推荐采用：

```text
SwiftUI / AppKit 原生应用外壳
├── 工作日志
├── 日历
├── Todo
├── 快捷链接浮层
├── 工作笔记列表
├── 设置、备份、菜单栏驻留
└── 全局快捷键

单个本地 WKWebView
└── 仅承载 wangEditor 富文本正文编辑器

SQLite / GRDB
└── 所有工作数据、图片和配置
```

这不是“把 Tauri 页面换一套 CSS”，而是把产品外壳真正迁移到 SwiftUI。WKWebView 只保留编辑器能力，因此用户看到的窗口、导航、日历、Todo、快捷链接和设置都是原生 Mac UI；富文本区域继续复用成熟的 HTML 编辑能力。

综合评估：

| 维度 | 结论 | 主要风险 |
|---|---|---|
| 性能 | 可达到稳定、低后台负载 | WKWebView 编辑器的内存和消息桥接需要限制 |
| 数据持久性 | 高可行性 | 迁移、恢复和图片资源读取必须做原子化处理 |
| UI 原生质感 | 明显优于当前 Tauri | 编辑器内部仍保留 Web 编辑器风格 |
| 功能完整性 | 可覆盖当前需求 | 重复日程例外、周视图暂不做 |
| 工程复杂度 | 中高 | 需要 SwiftUI、AppKit、WKWebView、SQLite 四层协作 |
| 迁移风险 | 可控 | 必须先读取旧数据库并完成备份验证，再删除 Tauri |

建议继续推进，但按“先数据层和原生壳，再接编辑器，最后移除 Tauri”的顺序执行。

## 2. 当前工程现状

当前 `hello-mac` 仍然是 Tauri 工程：

- 前端入口是 `src/main.js`，由 Vite 构建。
- Rust/Tauri 层在 `src-tauri/src/lib.rs` 提供 SQLite IPC。
- SQLite 文件位于：
  `~/Library/Application Support/com.rickywuwu.hello/hello.sqlite3`
- 数据主要保存在通用 `hello_records` 表中，图片保存在 `hello_note_images` BLOB 表中。
- 当前已具备日志、笔记、Todo、稍后阅读、主题、Markdown 导出和 JSON 备份恢复。
- SQLite 已启用 WAL，代码中使用 `synchronous = FULL`，对数据持久性较有利。
- 当前测试为 67 个 JavaScript 单元测试，Tauri 构建链路仍依赖 Node、Vite 和 Rust。

这意味着现有数据不是废弃重做，而是可以被原生 Swift 版本直接读取。真正需要重写的是 UI、IPC、文件访问、窗口生命周期和构建链路。

## 3. 性能评估

### 3.1 SwiftUI 原生壳性能

SwiftUI 负责列表、日历、设置和导航，适合当前数据规模。需要遵守以下原则：

- 根模型使用一个 `AppModel`，功能页使用明确的子模型，不把所有数据放进一个巨型可观察对象。
- 列表使用稳定 ID，不用数组索引作为身份。
- 日历只展开当前月份或当前日期范围，不预生成无限重复事件。
- 快捷链接使用搜索过滤后的轻量数组，链接页面不加载浏览器网页内容。
- 设置、日历表单和快捷链接编辑使用 sheet，不在主视图中堆叠多个状态布尔值。
- 数据读取和迁移在 `.task` 或服务层异步执行，不在 SwiftUI `body` 中读数据库。

预期效果：原生日历和快捷链接页面不需要额外 WebView，后台只保留一个进程和一个轻量提醒计时器，性能明显优于“每个页面一个 WebView”的方案。

### 3.2 WKWebView 编辑器性能

WKWebView 是整个应用内存的主要变量，但只保留一个实例是可控的：

- 进入笔记编辑页时创建或复用一个 WKWebView。
- 离开笔记列表、日志、日历和 Todo 页面时不创建新 WebView。
- 编辑器内容按当前笔记加载，不把所有笔记正文一次性注入页面。
- 笔记列表只读摘要、标题、标签和纯文本索引，不加载正文和图片。
- 图片继续使用 SQLite BLOB，通过自定义 `hello-asset` URL Scheme 按需读取，避免把所有图片转成 Base64 常驻内存。
- Swift 与 JS 的消息只传递标题、HTML 变更、保存状态和编辑器命令，不传递整库数据。
- 自动保存采用防抖，切换笔记前执行一次显式 flush。

性能风险主要来自超大单篇笔记，而不是笔记数量。建议建立目标值并通过真实数据验证：

| 场景 | V0.1 目标 |
|---|---|
| 1000 条笔记列表 | 滚动无明显卡顿，正文不被批量加载 |
| 5 万字单篇笔记 | 输入、查找、替换可用，无持续性 UI 卡顿 |
| 100 张笔记图片 | 列表不加载图片，正文按需加载 |
| 视图切换 | 不重复创建 WebView，不出现明显白屏 |
| 后台驻留 | 不持续刷新 UI，不轮询数据库全表 |

### 3.3 日历和重复规则性能

不要把每个重复事项展开后写回数据库。数据库只存“规则源”，显示时按当前月份或选中日期计算 occurrence：

- 月历最多计算 42 个日期格。
- 当日 agenda 只计算当天范围。
- 每条规则设置展开上限，避免异常规则造成无限循环。
- 日历查询优先读取开始日期范围；新建的 `calendar_events` 表建立 `start_date` 索引。
- Todo 旧数据在首版可按已有记录读取并在内存中筛选；数据量变大后再迁移为带索引的 typed Todo 表。

## 4. 数据保存持久性评估

### 4.1 数据库选型

继续使用 SQLite 是正确选择。原生版本建议使用 GRDB.swift 作为 SQLite 访问层，而不是在每个 Swift 文件中直接调用 C API：

- GRDB 不是 UI 框架，依赖边界小。
- 能减少手写绑定、事务、迁移和线程使用错误。
- 支持数据库队列、事务和迁移，适合本地单用户工作数据。
- 运行时不需要网络，依赖在构建时打包进应用。

如果团队坚持零第三方依赖，可以使用系统 `SQLite3`，但必须额外实现连接队列、参数绑定、事务、迁移、BLOB 流式读取和错误恢复；这会把“依赖更少”换成“业务代码更多、数据风险更高”。本项目优先保证数据不丢失，建议使用 GRDB。

### 4.2 数据库结构建议

保留旧表以保证兼容：

```text
hello_records
hello_note_images
hello_meta
```

新增结构化表：

```text
calendar_events
quick_links
schema_migrations
```

理由：日志、旧笔记和旧 Todo 需要兼容当前 JSON 结构；日历和快捷链接会频繁按日期、排序和名称查询，应该使用明确字段和索引。

`calendar_events` 至少包含：

```text
id TEXT PRIMARY KEY
title TEXT NOT NULL
start_date TEXT NOT NULL
start_time TEXT
end_date TEXT
end_time TEXT
all_day INTEGER NOT NULL DEFAULT 0
reminder_minutes INTEGER
recurrence_json TEXT NOT NULL DEFAULT '{}'
notes TEXT NOT NULL DEFAULT ''
created_at TEXT NOT NULL
updated_at TEXT NOT NULL
reminder_notified_key TEXT NOT NULL DEFAULT ''
```

`quick_links` 至少包含：

```text
id TEXT PRIMARY KEY
name TEXT NOT NULL
url TEXT NOT NULL
group_name TEXT NOT NULL DEFAULT ''
sort_order INTEGER NOT NULL DEFAULT 0
last_opened_at TEXT
created_at TEXT NOT NULL
updated_at TEXT NOT NULL
```

### 4.3 写入可靠性

所有数据写入必须经过 `Repository`，并满足：

1. 使用单一数据库队列，避免多个线程同时写同一个连接。
2. 多表变更使用事务，例如删除笔记和删除图片必须原子完成。
3. 开启 WAL、外键和合理的 busy timeout。
4. 关键写入完成后再更新 UI 的“已保存”状态。
5. 启动时检查 schema version 和 `PRAGMA integrity_check`；失败时进入只读保护状态，不自动清空数据。
6. 应用退出或窗口隐藏不触发清库；隐藏只改变窗口可见性。
7. 通过单实例机制避免两个 Hello 进程同时迁移或写数据库。

### 4.4 迁移策略

迁移顺序必须是：

```text
保留当前 Tauri 版本
      ↓
读取 SQLite 文件并生成一次完整备份
      ↓
Swift 只读打开并验证旧数据
      ↓
创建 schema_migrations 和新表
      ↓
原子迁移/写入新字段
      ↓
验证日志、笔记、图片、Todo 数量和内容
      ↓
Swift 版本正常读写后，才删除 Tauri 源码
```

不得用“启动时清空后重建”的方式迁移。迁移失败时保留旧库并给出恢复路径。

### 4.5 备份和恢复

需要保留两种备份：

- 完整 JSON + 图片附件：适合跨版本恢复和人工检查。
- Markdown 导出：适合长期归档和在本地文件夹查看。

恢复流程：

1. 选择备份文件夹或 JSON。
2. 在内存中完成格式和主键校验。
3. 生成当前数据库快照。
4. 在一个 SQLite 事务中恢复记录。
5. 恢复图片 BLOB，并校验 noteId 关联。
6. 重新构建笔记索引。
7. 提交后重新加载 UI；失败则回滚事务并保留原数据。

备份文件缺少 `calendarEvents` 或 `quickLinks` 时按空集合兼容，不得因为旧备份没有新字段而拒绝恢复。

## 5. UI 和交互评估

### 5.1 原生工作台结构

使用 `NavigationSplitView` 作为主框架：

```text
┌──────────────────────────────────────────────────────────┐
│ Hello       工作日志  日历  工作笔记  待办  快捷链接  设置 │
├──────────────┬──────────────────────────┬────────────────┤
│ 侧栏导航      │ 主内容区                 │ 可选检查器      │
│ 月历/笔记列表 │ 日历、日志、Todo、笔记正文 │ 当日事项/属性    │
└──────────────┴──────────────────────────┴────────────────┘
```

原生质感来自窗口行为、侧栏层级、系统字体、键盘导航、菜单、焦点和动画，而不是单纯使用圆角和阴影。颜色使用语义 Token，浅色和深色主题共同设计。

### 5.2 日历

V0.1 使用“月历 + 当日事项”布局：

- 左侧或顶部显示月份导航。
- 中间显示 42 格月历。
- 右侧显示选中日期的日志、Todo 和日程事件。
- 主操作只有一个：`新建事项`。
- 新建事项使用一个枚举驱动的 sheet，类型为 Todo 或日程事件。
- 日程事件显示时间范围、提醒和重复摘要。
- Todo 显示完成状态、优先级和截止时间。
- 工作日志显示日期标记，点击后回到对应日志编辑。

不在 V0.1 同时加入月/周/日三个复杂编辑器，否则会增加交互密度和测试成本。周视图可在日历数据层稳定后再增加。

### 5.3 快捷链接

快捷链接页面负责管理，浮层负责快速打开：

- 页面支持分组、搜索、新建、编辑、删除和排序。
- 浮层类似 Spotlight/uTools 命令面板，默认聚焦搜索框。
- 支持上下键选择、Enter 打开、Escape 关闭。
- 仅显示名称、分组和最近使用时间，不加载目标网页。
- URL 只允许 `http` 和 `https`。
- 点击后使用 `NSWorkspace.shared.open`，交给系统默认浏览器。

快捷键策略：

- Hello 前台：双击 Command，350ms 内第二次按下时打开浮层。
- Hello 后台：使用原生全局热键 `⌘⇧K` 唤起窗口和浮层。
- 不实现全局双击 Command，避免和 macOS 或其他应用冲突，也避免不必要的辅助功能权限。

### 5.4 窗口和后台驻留

- 点击红色关闭按钮时隐藏主窗口，不退出进程。
- `MenuBarExtra` 提供“显示 Hello”和“退出 Hello”。
- 退出操作显式关闭数据库、移除全局快捷键和提醒计时器。
- 快捷链接浮层使用 AppKit `NSPanel` 或独立轻量 Window，确保从后台唤起时能成为 key window。
- 设置和编辑表单使用 SwiftUI sheet，避免网页浮层在原生窗口中产生割裂感。

## 6. WKWebView 编辑器技术边界

### 6.1 资源加载

wangEditor 的 JS/CSS 必须作为本地资源随应用打包，不从网络加载。Node/Vite 可以保留为“编辑器资源构建工具”，但不再参与应用运行时，也不再提供 Tauri 页面。

建议目录：

```text
HelloMac/Resources/Editor/index.html
HelloMac/Resources/Editor/editor.js
HelloMac/Resources/Editor/editor.css
```

### 6.2 Swift/JavaScript 通信

使用 `WKScriptMessageHandler`：

- Swift → JS：加载笔记 HTML、标题、主题和编辑器命令。
- JS → Swift：标题变化、HTML 变化、选区变化、图片上传请求、编辑器就绪状态。
- Swift 负责防抖保存和冲突检测。
- Web 编辑器不直接访问 SQLite。

图片使用 `WKURLSchemeHandler` 处理 `hello-asset://<id>`，按需从 SQLite 读取 BLOB。删除笔记时在同一事务中删除图片记录。

### 6.3 主要风险

| 风险 | 影响 | 缓解措施 |
|---|---|---|
| WKWebView 与 SwiftUI 生命周期不一致 | 重复创建或丢失编辑状态 | 单一 EditorCoordinator，明确 mount/load/flush/destroy |
| JS 消息频繁传输大 HTML | 输入卡顿 | 只传防抖后的内容，批量操作使用命令，不传整库 |
| 图片 scheme 加载失败 | 正文出现空图 | URL Scheme 单元测试 + 离线集成测试 |
| 深色主题不同步 | 编辑器局部白底 | Swift 主题变化时发送 editor theme 命令，并测试浅/深主题 |
| 旧 HTML 不兼容 | 笔记内容变化 | 保留原 HTML，迁移只补索引，不重写正文 |

## 7. 工程和发布方案

### 7.1 推荐工程结构

```text
hello-mac/
├── HelloMac.xcodeproj
├── HelloMac/
│   ├── App/
│   ├── Models/
│   ├── Data/
│   ├── Features/
│   ├── Services/
│   └── Resources/Editor/
├── HelloMacTests/
├── Scripts/
│   ├── build-editor-assets.sh
│   └── package-dmg.sh
├── docs/
└── README.md
```

推荐 Xcode 工程而不是继续把 SwiftUI 作为网页项目包装，原因是：原生资源、应用菜单、签名、entitlements、测试、Preview 和 DMG 发布都更直接。

### 7.2 Tauri 删除边界

只有在以下条件全部满足后才删除：

- Swift 版本可以打开旧 SQLite 文件。
- 日志、笔记、图片、Todo 和设置读取通过验证。
- 新日历和快捷链接数据可以写入、重启后恢复。
- 备份恢复通过验证。
- WKWebView 可以编辑并保存一篇包含图片、列表和代码块的笔记。
- Swift 原生 App 可以隐藏、后台快捷键唤起、菜单栏退出。
- DMG 构建通过。

验证完成后移除：

- `src/`
- `src-tauri/`
- Vite/Tauri 依赖和构建脚本
- Tauri 专用配置和权限

保留：

- `docs/`
- 迁移说明
- 备份格式说明
- 编辑器资源构建脚本或已构建资源

## 8. 测试策略

### 单元测试

- 日期键、本地时区和月份网格。
- 日历重复规则：每日、每周、每月、工作日、截止日边界。
- 月末不存在日期的钳制规则。
- Todo 旧 `dueDate/dueTime` 到日历字段的兼容映射。
- URL 校验，仅接受 HTTP(S)。
- 快捷链接搜索、分组、排序和最近使用排序。
- 备份格式兼容，旧备份缺失新仓库时可恢复。
- SQLite 迁移版本和重复执行幂等性。

### 集成测试

- 打开旧数据库并验证所有旧数据数量和正文内容。
- 图片 BLOB 读取和 `hello-asset` scheme 展示。
- 创建事件、重启应用、再次读取。
- 创建重复事件并检查目标月份无重复 occurrence。
- 快捷键唤起后台窗口并打开浮层。
- 点击快捷链接调用系统浏览器 opener。
- 删除笔记时图片和正文事务一致。

### 发布验收

- `xcodebuild test`
- `xcodebuild build`
- 生成 `.app`
- 生成 DMG
- 在干净用户账户中首次启动
- 在已有 Tauri 数据账户中迁移启动
- 浅色/深色主题
- 关闭窗口、菜单栏恢复、退出应用
- 大笔记和含图片笔记编辑

## 9. 风险等级和实施顺序

| 阶段 | 内容 | 风险 |
|---|---|---|
| 1 | 创建 SwiftUI 原生工程和窗口壳 | 低 |
| 2 | SQLite/GRDB 只读打开旧数据 | 中 |
| 3 | 迁移、备份、恢复和新表 | 高 |
| 4 | 原生日历、Todo、快捷链接 | 中 |
| 5 | WKWebView 编辑器桥接和图片 scheme | 高 |
| 6 | 全局快捷键、菜单栏驻留、后台唤起 | 中高 |
| 7 | 删除 Tauri、发布 DMG、真实数据验收 | 中 |

最关键的策略是：先让原生应用可靠读写数据，再接 UI；先接一个笔记编辑器，再推广到所有笔记；最后才删除 Tauri。这样任何阶段失败都不会损坏原始数据库。

## 10. 最终建议

方案值得继续，且不建议回到 Tauri。SwiftUI 原生化能真正解决窗口、导航、后台唤起、菜单栏、日历和快捷链接的 Mac 质感问题；WKWebView 只承担富文本编辑器，不会把整个应用变成网页。

推荐的关键决策：

1. 使用 SwiftUI/AppKit + 单个 WKWebView。
2. 使用 GRDB 作为本地 SQLite 访问层，优先保证事务和迁移可靠性。
3. 新日历事件和快捷链接使用结构化表，旧数据保留兼容读取。
4. Reminder 只承诺 Hello 进程运行期间，后台隐藏仍然有效。
5. 使用菜单栏驻留保证窗口隐藏后仍可恢复和退出。
6. 迁移完成并通过真实数据验收后，再删除 Tauri。

当前结论：技术上可行，工程复杂度中高，最高风险是编辑器桥接和迁移验证；没有阻止立项的硬性障碍。
