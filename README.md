# Hello macOS 原生版

Hello macOS 是 Hello 工作台的独立原生应用，使用 Swift + SwiftUI + AppKit 编写，富文本笔记使用单个 WKWebView + wangEditor 5，数据保存在本机系统 SQLite3。原 Tauri 版本已完全移除，旧源码可从 Git 历史找回，不再迁移旧版数据。

- 版本：V1.0.3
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

- 工作日志：按日期记录、轻量富文本格式（加粗、斜体、下划线、删除线、行内代码、左/中/右对齐、项目列表、编号列表、待办列表、引用、分割线；正文 16pt、行高 28pt，插入光标 18pt 高、2pt 宽，空日志与输入后尺寸一致并与笔记统一；立即保存为无底色的小号线框软盘辅助图标；列表回车自动续行，编号自动递增，空项再次回车退出列表；纯文本无格式时继续只存纯文本，富文本另存 HTML 且旧日志自动兼容）、按设置间隔自动保存（默认 10 秒，可选 5 秒/30 秒/1 分钟）、顶部单一日期步进控件（显示日期与周几，左右切换前后一天，点击展开日历弹层选日期）、为选中日期添加待办；编辑器聚焦时自动隐藏占位提示避免与输入重叠；长期历史支持按月份与按周（ISO 自然周，周一至周日）两种分组，默认按月，可在侧栏顶部的小型分段控件一键切换；仅展开最近分组、每组预览最近 8 篇并可展开其余或折叠整组，支持搜索日志内容/日期、无结果引导与清除搜索；历史列表支持 `↑↓←→` 选择与 `↩` 切换日期，键盘导航会自动展开并滚动到对应分组和条目
- 日历：宽幅月历网格（周一起始的 42 格，占主内容区约 56%），日期格底部以「彩色圆点 + 数字」徽标显示当天待办与日程数量（仅显示数字，避免长标题撑乱日期格），今日蓝色圆标、底部图例，右侧当日详情、日志跳转、重复规则（每日 / 工作日 / 每周 / 每月）与定时提醒
- 工作笔记：目录、标签、搜索分页、单个 WKWebView + wangEditor 5 富文本编辑器、顶部固定格式工具栏（标题、加粗、斜体、下划线、删除线、行内代码、文字与背景颜色、链接、插入图片、项目/编号/待办列表、引用、代码块、分割线、表格、清除格式、撤销/重做）、图片（SQLite BLOB，`hello-asset://` 引用）、粘贴/插入图片、保存版本冲突保护；表格单元格可直接编辑，悬浮工具栏支持表头、宽度自适应、插入/删除行、插入/删除列与删除表格，并支持紧邻现有表格继续插入空白表格；正文与标题/目录/标签按设置间隔自动保存（默认 10 秒；切换笔记与退出前立即保存，切换页面时在后台保存不阻塞界面）；笔记列表支持 `↑↓←→` 选择、`↩` 打开编辑
- 界面风格：采用 macOS 原生质感的工作台视觉，大标题、宽松间距、分层侧栏与卡片；工作日志、日历、工作笔记、待办、网页快开列表与设置页统一字号层级；按钮、列表项、开关、日期与日历日期格等操作区域悬停统一使用手形光标
- 待办：优先级（低/中/高）、重要程度（普通/重要/紧急）、快捷截止时间、自定义日期时间截止、「到期提醒」开关（新建待办默认开启，截止时间到达时提醒）、完成状态与重复发生完成记录；待办列表按每批 40 条分页展示并支持「加载更多」，键盘导航到分页外条目时自动展开；支持 `↑↓←→` 选择、`↩` 打开编辑；截止日期与时间在同一个「截止时间」控件与弹出面板中设置
- 日期时间组件：项目内自研 `HelloMonthCalendar` 与 `HelloDateTimePanel` 大尺寸日期时间组件（无第三方依赖），统一用于日志日期选择、新建/编辑待办截止时间、新建/编辑日程开始与结束时间、重复结束日期：410pt 宽幅弹出面板、20pt 月份标题、38pt 日期圆格、今日描边与选中蓝底、日志日期圆点标记、快捷日期胶囊、24 小时与分钟选择（5 分钟步进）以及 09:00/12:00/18:00/22:00 时间预设；所有待办与日程日期时间入口均已替换为统一的大尺寸卡片与弹层
- 快速打开 / 网页快开：管理网站分类、启用/停用、URL 校验（仅 HTTP/HTTPS）、分类一键启动；网页快开列表按每批 40 条分页展示并支持「加载更多」，键盘导航自动展开；快捷链接唤起统一为双击修饰键（默认双击 Option，可在设置中改为 Command/Control/Shift，前台后台共用同一判定）打开搜索浮层，统一搜索**日志、待办、笔记、网站**，选中后跳转对应页面或直接打开浏览器；浮层网格/列表、网页快开列表页、笔记列表（每页 120 条）、待办列表与日志历史分组（每组 8 篇预览）均支持 `↑↓←→` 选择与 `↩` 打开
- 网页快开（仿 uTools）：分类下拉、快开名称、网页地址、「获取图标」从网站页面 `<link rel="icon">` 或 `/favicon.ico` 拉取真实图标并保存为本地 PNG/BLOB、`{query}` 搜索模板、设为通用搜索（任意输入均可匹配）、打开方式（系统默认或指定浏览器，找不到自动回退）、同时打开多个网页（多行 URL）；导航入口使用闪电图标
- 提醒：使用 macOS 系统本地通知按提醒时间精确排期（`UNCalendarNotificationTrigger`），到点后前台展示横幅并播放提示音，退出应用后已排期提醒仍由系统送达；重叠的旧排期会自动清理；设置页提供通知权限状态、系统设置入口与「发送测试提醒」
- 设置：主题跟随系统/浅色/深色、问候语称呼、快捷键、自动保存间隔（默认 10 秒，可选 5 秒/30 秒/1 分钟）、通知权限状态与待提醒摘要及测试提醒、完整备份与恢复（快照文件为 `Hello.hellobackup`，兼容导入旧版 `Hello.sqlite3`）、导出文档（可读归档）；界面文案面向普通用户，不展示数据库或技术实现细节
- 世界时间：主窗口顶栏与菜单栏均可查看北京、首尔、洛杉矶三地当前时间；顶栏采用紧凑胶囊入口，点击展开原生浮窗，三地各占一行，突出显示北京基准、相对时差（快/慢 N 小时）与跨日徽标（次日/前一日），每 30 秒自动更新
- 窗口与驻留：关闭主窗口保留进程，菜单栏可恢复窗口、打开快捷链接、退出；⌘Q 退出前等待保存

## 性能说明：单段超长文本（方案 A）

Spike 实测（[spikes/editor-perf](spikes/editor-perf)）：5 万字多段笔记输入到下一帧 P95 约 19ms，但单段 5 万字 P95 约 178ms，超过 100ms 目标。

因此编辑器加载笔记、粘贴超长纯文本时执行**方案 A**：单段超过 2,000 字按句末标点拆成多个段落（不修改文字内容），保存后持久化分段结构；正常多段笔记不受影响。

### 性能优化（V0.1.17 ~ V0.1.33）

- 快速打开面板直接复用应用内存缓存，不再每次打开全量重读网站、日志与待办；
- 日志常驻缓存只保留摘要字段，富文本正文在打开或导出时按需读取；日志输入回调不再逐键拷贝整篇正文，字数统计节流刷新，历史分组与搜索减少重复计算；
- 网页快开与快速打开图标使用 `NSCache` 复用解码结果；
- 提醒调度增加防抖并批量写入回执；日历加载合并请求、防抖并只读取目标日期范围内相关事项；
- 笔记保存使用单次扫描提取纯文本摘要，保存返回不再回读正文，编辑器移除无效的桥接消息。
- 笔记切换：笔记详情内存缓存与编辑器节点快照缓存配合，缩短再次打开已访问笔记的加载时间；直接重置编辑器节点避免长文档二次渲染卡顿，合并快速连点并丢弃过期请求，切换时重置滚动位置与临时菜单；Slate 节点快照按笔记版本持久化到本地，重启后首次打开已访问过的笔记也可快速恢复。
- 运行记录：记录启动、笔记打开与加载、保存、备份恢复等耗时超过阈值的操作及错误，滚动保存本地文件；设置页可导出运行记录，不包含笔记正文、标题或搜索内容。
- 日期时间选择：日程与待办共用同一套大尺寸日期时间面板，包含月历、快捷日期、快捷时点与原生 SwiftUI 时间步进输入框，支持自由输入任意小时/分钟，不再使用长下拉列表。
- 界面细节：顶部导航为应用图标 + Hello 品牌；设置页首屏提供「关于」卡片展示图标与版本号；日志与笔记聚焦后自动隐藏占位提示，避免占位文字与光标重叠或字号不匹配；各页面不再显示键盘快捷键提示条。
- 编辑器一致性：工作日志正文统一为 16pt、1.75 倍行高（H1/H2/H3 与笔记一致），插入光标高度只跟随当前字体行高、不再包含段落行距并采用正文颜色，视觉大小与工作笔记光标保持一致。
- 应用图标显示：应用启动时直接读取包内 `AppIcon.icns`（Coupang 五色浅浮雕圆环定版），避免 macOS 图标缓存导致更新后顶栏、关于卡片或 Dock 仍显示旧图标；工作台顶栏与关于卡片使用去除中性底色的品牌图案。
- 顶栏与浮窗：导航项与工具按钮增加悬停反馈和分隔层次；世界时间入口不再占满剩余宽度，改为固定宽度胶囊按钮 + 原生浮窗；品牌图案处理改为直接操作 RGBA 像素缓冲，避免逐像素取色导致的启动耗时与日志刷屏。
- 定版清理：工作日志在空文档、空行与输入文字时光标保持 18pt × 2pt；移除未使用的旧 Carbon 全局快捷键、实验目录与未引用核心符号，菜单栏世界时间与窗口浮窗共用 `WorldClockReading` 计算。
- 稳定性与数据安全（V1.0.1）：编辑器保存串行化，切页、导出与恢复前等待真实保存完成，保存失败时保留当前编辑内容；笔记搜索增加请求代次，避免旧查询覆盖新结果；备份恢复采用临时校验、原库快照与失败自动回滚，只读校验使用 immutable 模式；图片增加单张 10 MB、单篇 64 MB 限制；菜单栏世界时间合并为单一入口并与主窗口共用面板；点击通知可定位对应待办或日程；日程刷新从全局数据版本拆分为独立的 `scheduleVersion`，笔记编辑保存不再触发日历重算；待办创建增加提交中状态，避免重复提交。
- 审查问题修复（V1.0.3）：修复未修改笔记 flush 返回空值被误判保存失败的问题；并发 flush 等待者会重新保存直至没有新的未保存编辑；通知仅在用户点击打开时定位，关闭通知不再切换页面；通知代理在启动返回前同步注册，冷启动定位会等待待办数据加载；数据库恢复改为保留旧库的同目录原子替换并支持启动时从 pre-restore 快照恢复；数据库错误改为中文通用提示，原始 SQLite 错误只写入运行记录。
- UI 交互收敛（V1.0.2）：日志、笔记、待办共用页面标题层级；待办默认保留快速输入，高级设置按需展开；笔记三栏在小窗口自动收窄侧栏并优先保障编辑区。
- 笔记切换一致性：Slate 快照增加正文稳定指纹，恢复备份时同时清理网页内存缓存与磁盘快照；快速连点改为只处理最后一次请求，避免固定等待和中间笔记重复渲染；磁盘快照按最近使用时间控制总量，避免缓存无限增长。

## 构建与安装

需要 Xcode Command Line Tools（Swift 5.9+）。

```bash
cd /Users/ricky/workplace/java_place/outproject/hello-mac
swift test                     # 运行核心单元测试
./Scripts/build-dmg.sh         # 使用 Developer ID 签名、公证并生成 DMG
```

### Developer ID 签名与公证（正式分发）

需要：

1. Apple Developer 账号的 **Developer ID Application** 证书已安装到登录钥匙串；
2. 在 Apple Developer 网站创建 App 专用密码；
3. 保存 notarytool 凭据：

```bash
xcrun notarytool store-credentials hello-mac-notary \
  --apple-id "你的 Apple ID" \
  --team-id "你的 Team ID" \
  --password "App 专用密码"
```

然后执行：

```bash
./Scripts/build-dmg.sh
```

脚本会自动：
- 查找本机 `Developer ID Application: ...` 证书；
- 以 Hardened Runtime + `Packaging/Hello.entitlements` 签名 `Hello.app`；
- 压缩 App 并提交公证，成功后 `stapler staple` 到 App；
- 打包 DMG、签名 DMG、提交公证并 staple DMG；
- 运行 `spctl` 验证 Gatekeeper。

可选环境变量覆盖配置：

```bash
HELLO_SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" \
HELLO_NOTARY_PROFILE="hello-mac-notary" \
./Scripts/build-dmg.sh
```

也可以使用 App Store Connect API Key：

```bash
HELLO_NOTARY_KEY_PATH="/path/AuthKey_XXXX.p8" \
HELLO_NOTARY_KEY_ID="XXXX" \
HELLO_NOTARY_ISSUER="xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx" \
./Scripts/build-dmg.sh
```

仅内部使用（不公证，ad-hoc 签名）可执行：

```bash
HELLO_ADHOC=1 ./Scripts/build-dmg.sh
```

构建产物：

```text
build/Hello.app
build/Hello-1.0.3.dmg
```

安装：

1. 双击打开 `build/Hello-1.0.3.dmg`。
2. 将 `Hello.app` 拖入 `Applications`。
3. 正式签名并公证的版本可直接双击打开；若使用 `HELLO_ADHOC=1` 内部构建，首次打开需在 Finder 中右键 `Hello.app` → 打开。

也可以直接运行：

```bash
open build/Hello.app
```

### 应用图标

五色浅浮雕圆环的原图保存在 [Packaging/AppIcon.png](Packaging/AppIcon.png)。更换原图后运行 `./Scripts/generate-app-icon.sh`，一并提交生成的 `Sources/HelloMac/Resources/AppIcon.icns`。日常打包和 `swift run` 直接使用该图标。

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
