# Hello macOS Changelog

## 1.0.38（Build 77） — 2027-01-02 22:13:19 +08:00

### 修复工具栏格式反向操作

- 修复选中文字加粗、倾斜、下划线或删除线后，再次点击同一工具无法撤销的问题。
- 根因是工具栏点击使 WebKit 编辑器失焦后，Slate 选区可能被置空；现在缓存并恢复最后一个真实编辑器选区，连续 toggle 始终作用于原选区。
- 只有确实没有可恢复选区时，才回退到正文首个位置，不改变已有选区的格式操作行为。

### 验证

- JavaScript `node --check` 通过。
- `swift test`：17/17 通过。
- `git diff --check` 通过。
- 已重新构建并校验 Release App 与 DMG。

## 1.0.37（Build 76） — 2027-01-02 22:03:11 +08:00

### 小记常用工具栏收敛

- 小记工具栏保留加粗、斜体、下划线、删除线、无序列表、有序列表、待办列表、引用、撤销和重做；颜色、链接、图片、对齐、代码块、表格等低频入口不显示。
- 小记模式同步隐藏无内容的分隔线，避免工具栏出现空白断点；笔记模式恢复完整分组和「更多格式」。

### 验证

- 真实窗口确认小记工具栏只显示高频功能，旧日志正文可以正常加载和编辑。
- `swift test`：17/17 通过；内联 JavaScript `node --check`、`git diff --check` 通过。

## 1.0.36（Build 75） — 2027-01-02 22:00:39 +08:00

### 小记工具栏与旧日志内容修复

- 修复工具栏模式应用时机问题：工具栏 DOM 延迟生成时会自动重试应用小记模式，确保小记只显示高频格式工具，不会误显示笔记的完整工具栏。
- 兼容早期由 AppKit `Cocoa HTML Writer` 生成的小记 HTML；加载时改用数据库中已有纯文本重建 wangEditor HTML，避免把旧 HTML 的 CSS 规则显示成正文。

### 验证

- 真实窗口回归小记：已有旧日志正文正常显示，工具栏收敛为高频功能，页面不再出现 JavaScript 异常。
- `swift test`：17/17 通过；内联 JavaScript `node --check`、`git diff --check` 通过。

## 1.0.35（Build 74） — 2027-01-02 21:58:37 +08:00

### 修复小记切换时编辑器异常

- 修复小记首次加载时动态销毁并重建 wangEditor 工具栏触发 JavaScript 异常、导致工具栏空白和保存失败的问题。
- 改为启动时只创建一次工具栏，切换到小记时按模式隐藏标题、颜色、链接、图片、对齐和更多格式等低频入口；切回笔记时恢复完整工具栏，避免重复创建编辑器实例。
- 保留同一 `WKWebView + wangEditor 5` 编辑器内核、统一保存桥接和小记高频工具体验。

### 验证

- 已在真实窗口打开 V1.0.35，小记页面可加载已有内容，工具栏不再触发 JavaScript 异常。
- `swift test`：17/17 通过；内联 JavaScript `node --check`、`git diff --check` 通过。

## 1.0.34（Build 73） — 2027-01-02 21:51:37 +08:00

### 小记与笔记编辑器统一

- 小记改为复用笔记的单个 `WKWebView + wangEditor 5` 编辑器内核，不再维护第二套 `NSTextView` 富文本实现。
- 小记按日志场景只保留加粗、斜体、下划线、删除线、项目列表、编号列表、待办列表、引用、撤销和重做，低频图片、颜色、表格等功能不会出现在日志工具栏。
- 小记与笔记统一字号、行高、光标、快捷键、工具栏 tooltip、查找替换桥接和自动保存状态；日志正文仍按纯文本摘要 + HTML 富文本存储，图片入口只对笔记开放。
- 日志保存接入同一套 WebView flush、串行保存、revision 冲突保护和页面退出保存链路；小记也支持编辑器崩溃后的 WebContent 重载恢复。
- 删除不再使用的原生日志编辑器文件，避免仓库继续保留两套编辑器实现造成维护分叉。

### 验证

- `swift test`：17/17 通过。
- 内联 JavaScript `node --check`、`swift build`、`git diff --check` 通过。
- 已验证日志模式不会保存 Slate 草稿快照，也不会响应图片插入桥接；笔记模式继续保留图片和快照能力。

## 1.0.33（Build 72） — 2027-01-02 17:33:58 +08:00

### 小记斜体选区修复

- 修复点击工具栏后 NSTextView 短暂失焦导致选区变为空的问题：斜体命令会沿用失焦前的非空选区，选中的文字可以直接切换斜体。
- 修复中文输入法的 marked text 提交路径丢失斜体属性的问题；输入中文时会补回 `NSObliqueness`，与英文输入保持一致。
- 不再引入自定义 tooltip；小记继续使用 macOS 原生 tooltip，笔记继续使用 wangEditor tooltip。
- 保留笔记 tooltip 的 100ms 过渡调整，仅处理内容渲染延迟，不改变 tooltip 的出现时机。

### 验证

- `swift test`：17/17 通过。
- 内联 JavaScript 语法检查、`swift build -c release`、`git diff --check` 通过。
- 代码回归确认斜体命令在编辑器失焦后仍能读取原选区；当天小记内容未修改。
- 产物：`build/Hello-1.0.33.dmg`，SHA-256：`42a26c34ee67433dcffd2786094939383d56200325ca34c1e62588d6db58f3a9`。

## 1.0.32（Build 71） — 2027-01-02 17:17:04 +08:00

### 小记工具提示体验修复

- 小记工具栏保留 macOS 原生 tooltip，tooltip 出现时间不做额外改动。
- tooltip 保留工具名称与快捷键提示，不参与编辑器焦点、选区和保存链路。
- 笔记编辑器继续使用 wangEditor 自带 tooltip，并将过渡保持为 100ms。

### 验证

- `swift test`：17/17 通过。
- 内联 JavaScript 语法检查、`swift build -c release`、`git diff --check` 通过。
- 真实窗口回归小记斜体与工具栏 tooltip；原有当天小记内容重启后仍为“笔记和日志功能”。
- `HELLO_ADHOC=1 ./Scripts/build-dmg.sh` 与 `codesign --verify --deep --strict` 通过。
- 产物：`build/Hello-1.0.32.dmg`，SHA-256：`e82e520a46660405a3cbaa370737d10992a68056fc17f3fcf967db963cd660e9`。

## 1.0.31（Build 70） — 2027-01-02 17:03:45 +08:00

### 小记斜体与工具栏提示修复

- 修复小记斜体按钮不生效的问题：同时写入系统 italic 字面和 `NSObliqueness`，保证英文和中文 fallback 都能立即显示斜体；取消斜体时同步恢复普通字体。
- 小记工具栏恢复 macOS 原生 tooltip，无障碍名称与提示文本保持一致。
- 笔记编辑器恢复 wangEditor 自带 tooltip，并将显示过渡由 600ms 收敛到 100ms，避免黑色背景先出现、文字延迟显示。

### 验证

- `swift test`：17/17 通过。
- 内联 JavaScript 语法检查、`swift build -c release`、`git diff --check` 通过。
- 真实窗口回归小记与笔记工具栏，确认斜体入口、tooltip 和编辑器加载正常。
- `HELLO_ADHOC=1 ./Scripts/build-dmg.sh` 与 `codesign --verify --deep --strict` 通过。
- 产物：`build/Hello-1.0.31.dmg`，SHA-256：`d1d448d1ecd10dc947465fe2e1a9c36421745d5d0131bb91ee9addfb27243451`。

## 1.0.30（Build 69） — 2027-01-02 16:02:31 +08:00

### 双编辑器体验统一

- 新增共享 `HelloEditorCommand`、`HelloEditorToolbarSpec` 和 `HelloEditorCommandSink`，小记与笔记使用统一的格式命令 ID、名称、图标语义和快捷键定义。
- 新增共享保存状态 `HelloEditorSaveState`，小记与笔记统一使用编辑中、等待保存、保存中、已保存和失败状态。
- 新增共享字体与排版规范：正文 16pt/16px、28pt/28px 行高、18×2 光标；macOS 原生字体使用 SF Pro，并由系统为中文回退到 PingFang SC；代码使用 SF Mono/Menlo。
- 小记工具栏改为读取共享命令定义；笔记编辑器增加同一套命令桥接入口，不改变现有 wangEditor 功能和保存链路。
- 小记快捷键改为走共享命令路由；笔记与小记继续共用查找替换面板和 `FindReplaceResult`，底层分别执行原生查找与 Slate 查找。

### 验证

- `swift test`：17/17 通过。
- 内联 JavaScript 语法检查、`swift build -c release`、`git diff --check` 通过。
- 真实窗口回归小记与笔记：工具栏可正常加载，字体与光标规范保持一致，原生小记保存链路和笔记 WebView 保存链路未改变。
- `HELLO_ADHOC=1 ./Scripts/build-dmg.sh` 与 `codesign --verify --deep --strict` 通过。
- 产物：`build/Hello-1.0.30.dmg`，SHA-256：`dc8d98c87f54831240bb5cd82f85b1020f8416c6923a784110c78c15601319de`。

## 1.0.29（Build 68） — 2027-01-02 15:47:15 +08:00

### 编辑器提示与小记斜体

- 移除笔记编辑器工具栏的 wangEditor 可视 tooltip，避免黑色背景先出现、文字延迟显示的问题；保留 `aria-label` 和快捷键可访问性信息。
- 移除小记编辑工具栏的原生悬停提示，仅保留无障碍名称，避免两套提示行为不一致。
- 修复小记斜体：苹方没有独立 italic 字面，改用 AppKit `NSObliqueness` 模拟斜体；选中文本和后续输入均生效。
- 斜体导出时转换为标准 italic HTML，重新打开小记时恢复为相同视觉效果，不影响加粗、下划线和删除线。

### 验证

- `swift test`、`swift build -c release`、内联 JavaScript 语法检查与 `git diff --check` 通过。
- 真实窗口检查小记/笔记工具栏：不再显示可视 tooltip；小记斜体按钮可作用于选中文本和后续输入。
- `HELLO_ADHOC=1 ./Scripts/build-dmg.sh` 与 `codesign --verify --deep --strict` 通过。
- 产物：`build/Hello-1.0.29.dmg`，SHA-256：`31de1db7cf9bc756abca77e0cb22a4ba6bfc6547315c1dd83ce82395d6a0e21a`。

## 1.0.28（Build 67） — 2027-01-02 15:38:22 +08:00

### 工具栏提示保持原生

- 移除 Hello 额外写入的 HTML `title` 属性，避免与 wangEditor 自带 tooltip 叠加出重复提示。
- 保留 wangEditor 自带工具栏提示；仅保留 `aria-label` 与 `aria-keyshortcuts`，不改变按钮外观、点击行为和快捷键。
- 小记与笔记继续共用同一套编辑器无障碍标注规则。

### 验证

- `swift test`、`swift build -c release`、内联 JavaScript 语法检查与 `git diff --check` 通过。
- 真实窗口检查小记与笔记工具栏：保留 wangEditor 自带提示，未出现 Hello 额外叠加的系统提示。
- `HELLO_ADHOC=1 ./Scripts/build-dmg.sh` 与 `codesign --verify --deep --strict` 通过。
- 产物：`build/Hello-1.0.28.dmg`，SHA-256：`722576250b16a251f8649d405b1cb290bf3a67e6e084c497ed55a0407acd1b4c`。

## 1.0.27（Build 66） — 2027-01-02 15:09:00 +08:00

### 导航、默认页面与工具栏回归

- 顶部导航顺序固定为「日历、小记、笔记、待办、网页快开」，应用首次进入默认打开日历，并选中今天。
- 用户界面文案统一使用「笔记」和「网页快开」，包括导航、笔记页标题、快速唤起浮层及空状态提示。
- 工具栏点击时若编辑器没有 Slate 选区，会自动定位到正文首个文本节点；已有选区保持不变，代码块、表格、图片等插入功能不再因标题先获得焦点而无反馈。
- 使用真实窗口逐项检查笔记工具栏：正文/标题、加粗、斜体、下划线、删除线、文字颜色、背景色、链接、图片选择、无序列表、有序列表、居中对齐、更多格式、撤销/重做；更多格式中的行内代码、待办、引用、代码块、分割线和表格入口均可触发。
- 使用真实窗口检查小记工具栏和今天日期状态；小记工具栏的加粗、斜体、下划线、删除线、行内代码、居中、无序列表、有序列表、待办列表、引用、分割线入口均可见并可触发。
- 代码块、表格等依赖编辑器选区的功能，在编辑器未获得焦点时自动补到正文首个文本节点；已有选区保持不变。

### 验证

- 真实窗口检查（2027-01-02 15:07:00 +08:00）：首次启动默认进入日历，导航顺序为「日历、小记、笔记、待办、网页快开」，系统日期 2027-01-02 被蓝色选中。
- `swift test`：17/17 通过；`swift build -c release`：通过。
- 内联 JavaScript 语法检查：通过；`git diff --check`：通过。
- `HELLO_ADHOC=1 ./Scripts/build-dmg.sh`：通过；`codesign --verify --deep --strict`：通过。
- 真实窗口检查（2027-01-02 15:10:00 +08:00）：新建笔记不先点击正文，直接打开「更多格式」并插入代码块成功；待办与引用入口分别显示复选框和引用样式；测试笔记已删除，原数据数量恢复。
- 产物：`build/Hello-1.0.27.dmg`，SHA-256：`16f9459d75889a8be6a18970fbc0b9811aed39209fd889ba16bae38e1c033978`。

## 1.0.26（Build 65） — 2027-01-02 15:04:45 +08:00

### 导航与日历默认状态

- 顶部导航顺序调整为「日历、小记、笔记、待办、网页快开」，应用首次进入默认打开日历并选中今天。
- 用户界面文案统一为「笔记」和「网页快开」。

### 验证

- `swift test`：17/17 通过；`swift build -c release`：通过。
- 真实窗口检查确认 2027-01-02 默认选中，DMG 已生成并通过 ad-hoc 签名校验。

## 1.0.25（Build 64） — 2027-01-02 15:00:00 +08:00

### 导航与日历默认状态

- 顶部导航顺序调整为「日历、小记、笔记、待办、网页快开」。
- 用户界面文案统一为「笔记」和「网页快开」，包含导航、快速唤起浮层和空状态提示。
- 每次进入日历页默认定位并选中今天；通过快速唤起传入的指定日期仍优先保留。

### 验证

- 待构建验证。

## 1.0.24（Build 63） — 2027-01-02 14:40:08 +08:00

### 工具栏与产品文案统一

- 笔记与小记工具栏均只保留一个「居中对齐」入口，减少低频对齐按钮对编辑空间的干扰。
- 「更多格式」浮层改为右侧锚定、无悬停断层、支持键盘焦点的紧凑菜单，避免窗口边缘截断和浮层闪退。
- 顶部导航、日历跳转和快速打开结果统一使用「小记」名称。

### 验证

- 真实窗口检查（2027-01-02 14:44:33 +08:00）：小记与工作笔记均只显示一个居中对齐按钮；更多格式浮层右侧展开，菜单项完整可见且未出现重复浮层。
- `swift test`：17/17 通过。
- `swift build -c release`：通过。
- 内联 JavaScript 语法检查：通过；`git diff --check`：通过。
- `HELLO_ADHOC=1 ./Scripts/build-dmg.sh`：通过；`codesign --verify --deep --strict`：通过。
- 产物：`build/Hello-1.0.24.dmg`，SHA-256：`a44b931fac9f57fffac5b3b411779261516800b1aa7304704a36a2c062222678`。

## 1.0.23（Build 62） — 2027-01-02 13:42:35 +08:00

### 工具栏弹层互斥

- 增加工具栏弹层互斥保护，连续点击颜色、背景色、标题、对齐或更多格式入口时，旧弹层会先关闭，避免两个浮层重叠。
- 颜色色块、标题项和更多格式菜单项仍保留 wangEditor 原生点击行为，不会被互斥逻辑拦截。

### 验证

- `swift test`：17/17 通过。
- `swift build -c release`：通过。
- 内联 JavaScript 语法检查：通过；`git diff --check`：通过。
- `HELLO_ADHOC=1 ./Scripts/build-dmg.sh`：通过；`codesign --verify --deep --strict`：通过。
- 产物：`build/Hello-1.0.23.dmg`，SHA-256：`2d239508ddc4927ba45899a4aca36ac0104129c1cf482c81309b07beaeb4729c`。

## 1.0.22（Build 61） — 2027-01-02 13:38:05 +08:00

### 图片按钮事件修复

- 图片按钮在 `mousedown` 阶段直接发起本地选择请求，避免为了保留编辑器选区而阻止默认事件后，`click` 事件无法触发。
- 统一阻止后续重复点击事件，避免一次点击弹出两个文件选择器。

### 验证

- `swift test`：17/17 通过。
- `swift build -c release`：通过。
- 内联 JavaScript 语法检查：通过；`git diff --check`：通过。
- `HELLO_ADHOC=1 ./Scripts/build-dmg.sh`：通过；`codesign --verify --deep --strict`：通过。
- 产物：`build/Hello-1.0.22.dmg`，SHA-256：`575e14f4e695f8e1ebdbbce34b6987216e71de35784d63be02239a6b2dba7704`。

## 1.0.21（Build 60） — 2027-01-02 13:36:12 +08:00

### 工具栏图片入口修复

- 工具栏图片按钮改用 wangEditor 原生图片图标，并优先接管 `uploadImage`，点击后打开 Hello 本地图片选择器，图片继续走本地资产库，不再落到“网络图片”入口。
- 补充图片按钮的无障碍名称和标题为“插入图片”，保持笔记与工作小记的工具栏语义一致。
- 恢复编辑器页面显式 `<body>` 结构，避免依赖浏览器对缺失标签的自动修复。

### 验证

- `swift test`：17/17 通过。
- `swift build -c release`：通过。
- 内联 JavaScript 语法检查：通过；`git diff --check`：通过。
- `HELLO_ADHOC=1 ./Scripts/build-dmg.sh`：通过；`codesign --verify --deep --strict`：通过。
- 产物：`build/Hello-1.0.21.dmg`，SHA-256：`a6247f9d75a16bab09aa1b68169797f4cda144b860f1195575da926bc69424fc`。

## 1.0.20（Build 59） — 2027-01-02 13:24:21 +08:00

### 工具栏样式修复

- 修复文字颜色和背景色弹层的色块横向溢出问题，改为固定 8 列网格，色块在面板内自然换行。
- 统一颜色弹层的宽度、内边距、色块尺寸和默认颜色分隔线，避免默认颜色与色板挤在同一行。
- 为工具栏弹层补充边界约束和盒模型，降低链接、颜色和更多格式菜单在不同窗口宽度下变形的风险。
- 清理编辑器页面重复的 `<body>` 标签。

### 验证

- 已启动 Release 应用并抓取真实窗口，确认颜色弹层是本轮可复现的样式问题。
- `swift test`：17/17 通过。
- `swift build -c release`：通过。
- 内联 JavaScript 语法检查：通过；`git diff --check`：通过。
- `HELLO_ADHOC=1 ./Scripts/build-dmg.sh`：通过；`codesign --verify --deep --strict`：通过。
- 产物：`build/Hello-1.0.20.dmg`，SHA-256：构建后已被 V1.0.21 覆盖；当前可复验产物为 V1.0.22。

## 1.0.19（Build 58） — 2027-01-02 13:19:31 +08:00

### 工具栏与页面体验

- 笔记编辑器保留高频的加粗、倾斜、下划线、删除线、颜色、链接、图片、项目列表和编号列表；新增左对齐、居中对齐、右对齐菜单。
- 低频编辑能力收进「更多格式」，减少固定工具栏的横向占用；对齐和更多格式菜单使用统一的可访问名称。
- 移除标题下拉列表选中项的默认对号，仅保留蓝色选中背景，避免对号与“正文”文字重叠。
- 日历左右栏改为顶部对齐，消除月历较短时右侧详情上方的大片空白。
- 完成新版实机巡检：工作小记、日历、工作笔记、待办、快速打开和设置页面均可打开，未发现本轮涉及的明显溢出、错位或菜单无法关闭问题。

### 性能复核

- 运行记录显示最近笔记打开耗时约 449–605ms，磁盘 Slate 快照恢复约 15–34ms；当前主要耗时在编辑器外层加载、桥接和 WebView 渲染链路，不能简单归因于 wangEditor 的节点恢复。
- 本轮没有增加高风险缓存或改变持久化协议，避免以未经基准验证的优化影响数据保存可靠性。

### 验证

- `swift test`：17/17 通过。
- `swift build -c release`：通过。
- 内联 JavaScript 语法检查：通过；`git diff --check`：通过。
- `HELLO_ADHOC=1 ./Scripts/build-dmg.sh`：通过；`codesign --verify --deep --strict`：通过。
- 真实窗口回归：标题下拉选中项无对号；对齐菜单显示左/中/右三项；日历两栏顶部对齐；工具栏在当前窗口宽度下完整显示。
- 产物：`build/Hello-1.0.19.dmg`，SHA-256：`1c194b3bc175c7c9191eb217ae1d6e0a85c95ec83a13edf07b81fdd1ef793f9b`。

## 1.0.18（Build 57） — 2027-01-01 18:59:53 +08:00

### 全面优化与修复

- 修复新建空白笔记首次加载时的 JavaScript 异常：空文档改为直接初始化 Slate 空段落，避免“手动改节点 + `setHtml`”在 `<p><br></p>` 上触发选区异常。
- 编辑器加载桥接增加同笔记、同会话的一次性重试；过期笔记不会被旧请求覆盖，连续失败仍会记录运行日志并提示用户。
- 为 wangEditor 工具栏补齐统一的 `aria-label`、`title`、下拉菜单语义与快捷键语义，图片、颜色、链接、列表、代码块、表格、撤销/重做等按钮不再只显示为无名称的“按钮”。
- 日历改为紧凑月历：左侧月历宽度收敛，日期格固定为适合 6 行月份的高度，减少大面积空白并给右侧当日详情更多空间。
- 日历待办、日程、提醒和重复结束日期开关统一使用 Hello 蓝色强调与小尺寸控件，降低表单视觉噪音。
- 版本号递增到 V1.0.18（Build 57），同步更新 README 与产品说明文档。

### 验证

- `swift test`：17/17 通过。
- `swift build -c release`：通过。
- 内联 JavaScript 语法检查：通过；`git diff --check`：通过。
- `HELLO_ADHOC=1 ./Scripts/build-dmg.sh`：通过；`codesign --verify --deep --strict`：通过。
- 产物：`build/Hello-1.0.18.dmg`，SHA-256：`ed159246554fb04d3ae9bfa6986dbd3d10cfad5dba613e5af98a38e08d23c334`。
- 真实窗口回归：新建空白笔记不再弹出“加载笔记内容失败”，测试笔记创建后可删除且笔记数量恢复；编辑器工具栏辅助功能名称完整；日历入口与 42 个日期格正常显示。

## 1.0.17（Build 56） — 2027-01-01 18:40:20 +08:00

### 文档整理

- 新增 `docs/README.md` 文档索引。
- 明确收录云雀编辑器架构报告、Hello 性能评估、性能与数据安全 CR、原生技术方案及 wangEditor 性能 Spike。
- 后续云雀分析报告与编辑器优化方案统一从 `docs/` 文档中心进入。

### 验证

- `swift test --skip-build`：17/17 通过。
- `swift build -c release`：通过。
- `git diff --check`：通过。

## 1.0.16（Build 55） — 2027-01-01 18:38:54 +08:00

### 工程规则

- changelog 记录规则升级：每条记录必须包含精确到秒的完整时间戳，统一使用 `YYYY-MM-DD HH:mm:ss ±HH:mm` 格式。
- 工作区规则与仓库规则同步更新，后续版本记录不再只写日期。

### 验证

- `swift test --skip-build`：17/17 通过。
- `swift build -c release`：通过。
- `git diff --check`：通过。

## 1.0.15（Build 54） — 2027-01-01

### 性能复测

- 运行 Release `EditorPerfSpike --auto`，多段 5 万字输入到下一帧 P95 约 18ms，继续满足 ≤100ms 目标。
- 单段 5 万字输入 P95 约 141ms，相比历史 178ms 有改善，但仍超过 ≤100ms 目标；长段落仍是 wangEditor/Slate 的主要瓶颈。
- 单段 5 万字加载约 460ms，多段 5 万字加载约 557ms。
- 完整 HTML 桥接 P95 约 3.42ms，相比历史 6.54ms 有改善。
- 结论按单次 Release 复测记录，后续需要多轮复测确认趋势，不能将单次波动视为最终收益。

### 验证

- `swift test --skip-build`：17/17 通过。
- `swift build -c release`：通过。
- `swift run -c release EditorPerfSpike --auto`：通过并生成性能报告。
- `git diff --check`：通过。

## 1.0.14（Build 53） — 2027-01-01

### 文档与版本管理

- 将产品说明文档和 changelog 统一归档到 `docs/`，根目录保留 README 作为项目入口。
- 更新说明文档中的相对链接与当前 DMG 文件名，避免文档移动后链接失效。
- 将“每次修改后递增版本、生成 changelog 并完成验证”固化到共享工作区规则。

### 验证

- `swift test --skip-build`：17/17 通过。
- `swift build -c release`：通过。
- `git diff --check`：通过。

## 1.0.13（Build 52） — 2027-01-01

### 性能与数据安全

- 建立共享工作区开发规则，要求每次完成修改后同步递增版本号、生成 changelog 并完成验证。
- 增加本地未保存草稿存储，编辑停顿后约 700ms 保存 Slate 节点快照，减少异常退出时的数据丢失窗口。
- 草稿按笔记 ID、数据库 revision 和正文指纹绑定，避免旧草稿覆盖已更新正文。
- WebView 内容进程终止后自动重建编辑器，并优先恢复最新本地草稿。
- 主正文保存成功后按编辑序号清理草稿，保留可能在保存期间产生的更新草稿。
- 编辑器查找、替换和保存桥接增加超时保护，避免 WebKit 回调异常导致界面永久等待。
- 合并同一编辑会话中的过期保存请求，减少 HTML 序列化和 SQLite 写入。
- 干净切换笔记时跳过无意义的完整 HTML flush。
- 恢复备份、删除笔记时同步清理草稿与编辑器快照缓存。

### 验证

- `swift test --skip-build`：17/17 通过。
- `swift build -c release`：通过。
- 编辑器内联 JavaScript 语法检查：通过。
- `git diff --check`：通过。
