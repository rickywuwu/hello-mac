# Hello 笔记编辑器性能优化评估（供 ChatGPT 审阅）

> 日期：2027-01-01
> 代码基线：`hello-mac` 当前工作区（HEAD `01a8774`，版本 `1.0.12`，含未提交的小记改名、字体菜单、查找替换等本地改动）
> 参考材料：[yuque-editor-architecture-review.md](yuque-editor-architecture-review.md)
> 状态：仅方案评估，未修改业务代码

## 1. 背景

ChatGPT 用 REA 对云雀笔记桌面版做静态分析后，给出了一份 Hello 可以借鉴的架构与性能方案。其核心结论是：

- Hello 当前的 `SwiftUI/AppKit + WKWebView + wangEditor + SQLite` 路线不需要因为性能立即重写。
- 云雀值得借鉴的是分层、编辑器会话复用、快照优先、摘要/正文分离、独立搜索索引、独立图片资源、按需加载和版本化桥接。
- 文档建议优先做的 P0 是：复用单个 WKWebView/wangEditor、使用 `noteID + revision + sessionID`、Slate 快照优先恢复、HTML 兜底、保存确认、列表只读摘要、图片独立存储。

这份文档对照 Hello 当前代码核实了“已经具备的能力”和“真正的缺口”，给出下一轮可落地的性能优化建议，供 ChatGPT 再次审阅。

## 2. 当前 Hello 已经具备的能力

以下结论来自当前源码核对，不是推测：

| 文档建议 | Hello 当前实现 | 结论 |
| --- | --- | --- |
| 单个长期复用的 WKWebView + wangEditor | `NotesViewModel` 持有单个 `EditorController`，`EditorController` 持有单个 `WKWebView` 和 wangEditor；在“工作笔记”页面内部切换笔记时复用同一个实例 | 笔记间已复用，但跨顶层页面仍有缺口 |
| `noteID + revision + sessionID` 版本化保存 | 编辑器桥接消息携带 `noteId`、`sessionId`、`seq`、`revision`；`saveQueue` 串行保存，`lastSavedSeq` 去重，冲突返回 `SaveConflictError` | 基本具备 |
| Slate 快照优先恢复 | 网页内存 `snapshotCache`（最多 16 条、约 32 MB）+ Swift 侧磁盘 `NoteSnapshotStore`（按 noteId/revision/fingerprint 校验）；恢复失败回退 HTML | 具备，且持久化在磁盘缓存 |
| HTML 作为兼容格式 | `note_bodies.html` 保存正文 HTML；导入、导出、损坏兜底使用 HTML | 具备 |
| 列表只读摘要、正文按需 | `notes` 存摘要和标题，`note_bodies` 单独存正文；`listNotes` 只查摘要，打开笔记时再取完整正文 | 具备 |
| 独立搜索索引 | `note_search` 存 title/body_text/tags_text，全局搜索和列表查询不走编辑器 DOM | 具备 |
| 图片独立存储 | `note_assets` 存 BLOB，正文用 `hello-asset://asset-id`；有单张 10 MB、单篇 64 MB 限制和引用清理 | 具备 |
| 保存确认与失败处理 | 自动保存间隔可配置（默认 10 秒），切页、导出、恢复、退出前显式 `flush`；保存状态机有 ACK、seq、session 校验 | 基本具备；需补桥接超时与异常恢复 |
| 分段性能观测 | `OperationLog` 已记录应用启动、编辑器加载 source/normalize/render/restore、打开笔记、保存正文、保存标题标签、列表查询等耗时 | 具备基础，可继续补齐切换总耗时和基准 |

## 3. 真正的缺口与优先级

### P0：跨页面复用笔记编辑器会话

**现状证据**

- [NotesView.swift](../Sources/HelloMac/Views/NotesView.swift) 通过 `@StateObject private var vm: NotesViewModel` 创建笔记 ViewModel。
- [MainView.swift](../Sources/HelloMac/Views/MainView.swift) 使用 `switch model.page` 创建页面；切换到工作小记、日历、待办等页面时 `NotesView` 销毁，`NotesViewModel` 和 `EditorController` 随之释放。
- 返回“工作笔记”时会重新创建 `NotesViewModel`、`EditorController`、`WKWebView`、wangEditor 页面并重新加载编辑器资源。

**影响**

- 笔记内部切换已经复用 WebView，但“工作小记 → 工作笔记”或“待办 → 工作笔记”会重新付出 WebView 启动、页面加载、编辑器初始化和首屏渲染成本。
- 这是参考文档 P0 中 Hello 尚未完全满足的一项，也是收益最直接的一项。

**建议方案**

1. 将 `NotesViewModel`（以及其持有的 `EditorController`/`WKWebView`）提升到应用级或主窗口级长期持有，例如由 `AppModel` 或 `MainView` 持有。
2. `NotesView` 改为绑定已有 `vm`（`@ObservedObject` 或显式传入），不再在视图 `init` 中创建新实例。
3. 离开笔记页时只移除 `EditorWebView` 的视图挂载，不销毁 `WKWebView`/wangEditor/当前笔记草稿；返回时重新挂载同一个 WebView，直接恢复当前笔记和滚动/编辑状态。
4. `model.flushActiveEditor` 和 `model.resetEditorCaches` 的注册生命周期需要重新设计：避免只在笔记页可见时才可用，确保从其他页面执行导出、恢复备份时仍能得到正确的保存/缓存行为。
5. 需要评估 WebView 常驻带来的内存驻留成本，必要时提供内存压力释放策略或应用退到后台后的可回收策略。

**验收约束**

- 顶层页面切换不重建 WebView，返回工作笔记不再出现编辑器初始化空白/闪烁。
- 切页前仍必须等待保存完成；保存失败仍停留在当前页并保留草稿。
- 保存/恢复/备份等跨页动作仍能拿到正确编辑器状态。
- 记录返回笔记页耗时和常驻内存，和现状做对比。

### P1：编辑器桥接超时与 WebContent 崩溃恢复

**现状证据**

- [EditorWebView.swift](../Sources/HelloMac/Services/EditorWebView.swift) 中通过 `callAsyncJavaScript`/`evaluateJavaScript` 与网页编辑器通信，目前没有统一超时封装。
- 当前未实现 `webViewWebContentProcessDidTerminate` 的恢复流程；如果 WebContent 进程异常退出，编辑器可能停留在白色页面或保存等待无法结束。

**建议方案**

1. 为桥接调用增加统一超时（时间值待基准测试后确定），超时后记录 `OperationLog` 并向用户提示“编辑器暂时无响应”，避免切页、保存、导出永久等待。
2. 实现 `webView(_:webContentProcessDidTerminate:)`：
   - 记录崩溃事件和当前 noteId；
   - 重新加载编辑器页面；
   - 优先用最近一次已确认保存/快照内容恢复当前笔记；
   - 明确告知用户未保存草稿是否恢复成功。
3. 对 `ready`、snapshot、ack 等桥接消息统一 catalog 和错误记录，避免单个回调丢失影响整个保存状态机。

### P1：建立可重复性能基准与补充分段指标

现有 `OperationLog` 已有基础埋点，但还缺少对照基准。建议：

- 统一测试文档规模：1,000 字、10,000 字、50,000 字、100,000 字。
- 每个规模记录：首次打开、缓存打开、连续输入、笔记切换、撤销重做、查找替换、自动保存、重启恢复。
- 输出：P50/P95 输入延迟、P50/P95 切换耗时、P50/P95 保存耗时、WebView 内存、应用总内存、主线程阻塞时间。
- 指标命名可对齐文档中的阶段：`app_start`、`webview_ready`、`editor_ready`、`note_query`、`snapshot_load`、`html_parse`、`editor_set_content`、`note_switch_total`、`snapshot_save`、`sqlite_commit`。
- 日志仍然只记录耗时、模块、错误摘要和 ID 前缀，不记录笔记正文、标题、搜索词或网址参数。

## 4. 暂不建议现在做的部分

1. **不重写为原生 NSTextView + TextKit 2**：没有基准数据证明 wangEditor 是主要瓶颈前，不改变技术路线。
2. **不引入文档按 block 虚拟化**：文档本身也指出这属于 P2，会显著增加复制粘贴、撤销重做、查找替换和恢复复杂度。
3. **不立即拆分 wangEditor 重型模块**：当前是完整 bundle，拆分收益不确定，且会牵动工具栏、快捷键和表格/图片能力。
4. **不把用户设置的自动保存间隔强制改成 500–800ms**：Hello 产品设定默认 10 秒且可选 5/10/30/60 秒；保留显式 flush 和 ACK 机制更符合现有交互。
5. **暂不把快照从磁盘缓存迁移到 SQLite**：目前磁盘 `NoteSnapshotStore` 已有 revision/fingerprint 校验和数量/容量控制；除非基准证明磁盘读取是瓶颈，否则迁移收益有限。

## 5. 希望 ChatGPT 重点审阅的问题

1. **跨页复用 WebView 的生命周期是否合理**：将 `NotesViewModel`/`EditorController` 提升到 `AppModel` 是否会导致 SwiftUI 状态循环引用、任务泄漏或主题/自动保存设置同步问题？是否有更稳妥的持有层级（AppDelegate、MainView 或独立 Session 容器）？
2. **页面不可见时 WKWebView 的处理方式**：从视图层级移除但保留实例是否安全？是否需要在离开页面时卸载视图、切回时重挂载？是否存在 WKWebView 重新挂载后布局/焦点/输入法状态异常？
3. **常驻内存的取舍**：单个 WebContent 进程常驻的内存代价是否可接受？是否应该在长时间离开笔记页或内存压力时主动释放，再牺牲一次返回速度？
4. **`flushActiveEditor` 的正确归属**：如果笔记页不在前台，导出、恢复备份、应用退出时的 flush 是否还要继续指向常驻编辑器？如何避免对空白编辑器做无意义 flush，同时不丢失后台草稿？
5. **桥接超时的合理边界**：对 `callAsyncJavaScript` 超时后，原 JS 调用仍可能继续执行，如何避免超时后的迟到 ACK 影响新的保存状态？
6. **WebContent 崩溃恢复的数据一致性**：崩溃时未保存的编辑只能恢复到最近快照/上次保存 HTML，是否应该在每次编辑变更后维护轻量内存快照？这会带来什么性能成本？
7. **性能验收标准**：1k/10k/50k/100k 字文档下，哪些 P50/P95 指标适合作为“继续优化/可以定版”的门槛？优先看输入延迟还是切换耗时？
8. **当前“保存间隔离散 10 秒 + 显式 flush”模式**是否足够；是否值得在用户停止输入 500–800ms 时做一次静默快照缓存（只更新轻量快照，不强制写主库）？

## 6. 代码位置索引

- 笔记页与 ViewModel 生命周期：[NotesView.swift](../Sources/HelloMac/Views/NotesView.swift)、[MainView.swift](../Sources/HelloMac/Views/MainView.swift)
- 编辑器控制器与桥接：[EditorWebView.swift](../Sources/HelloMac/Services/EditorWebView.swift)
- 网页编辑器与快照缓存：[index.html](../Sources/HelloMac/Resources/editor/index.html)
- 摘要列表、正文、搜索索引、图片资产：[Repository.swift](../Sources/HelloMacCore/Repository.swift)、[Models.swift](../Sources/HelloMacCore/Models.swift)
- 磁盘快照与运行记录：[NoteSnapshotStore.swift](../Sources/HelloMacCore/NoteSnapshotStore.swift)、[OperationLog.swift](../Sources/HelloMacCore/OperationLog.swift)
- 云雀分析原文：[yuque-editor-architecture-review.md](yuque-editor-architecture-review.md)
