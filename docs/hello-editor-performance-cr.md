# Hello 编辑器性能与数据安全 CR 报告

> Review 类型：Architecture / Performance / Data Safety
>
> Review 对象：[hello_editor_performance_assessment.md](hello_editor_performance_assessment.md)
>
> 目标：供 DeepSeek 后续开发学习和执行。
>
> 本报告只做 Code Review，不包含本轮代码修改。

## 1. 总体结论

DeepSeek 的评估方向整体正确，可以作为后续开发基础，但建议修改优先级后再实施。

当前最重要的问题不是立即替换 wangEditor，而是保证编辑器在以下情况下不丢数据、不无限等待：

1. 用户输入后应用异常退出。
2. WKWebView WebContent 进程卡死或崩溃。
3. 笔记快速切换时旧消息晚到。
4. 保存请求连续堆积。
5. 当前 revision 已变化，但旧 snapshot 仍返回。

建议的最终优先级：

```text
P0  轻量草稿快照、桥接超时、revision 严格校验
P1  WebContent 崩溃恢复、跨顶层页面复用编辑器
P2  FTS5、编辑器模块拆分、长文档 block 虚拟化
```

## 2. 当前代码中已经完成的能力

以下能力已经存在，不应重复设计：

| 能力 | 当前实现 | 结论 |
| --- | --- | --- |
| 笔记页内部复用编辑器 | `NotesViewModel` 持有一个 `EditorController`，其中持有一个 `WKWebView` | 已具备 |
| 会话标识 | `noteId`、`sessionId`、`seq`、`revision` 会在桥接消息中传递 | 基本具备，但 revision 原生校验不完整 |
| Slate 节点快照 | 网页内存缓存 + `NoteSnapshotStore` 磁盘缓存 | 已具备 |
| HTML 主正文 | `note_bodies.html` | 已具备 |
| 摘要与正文分离 | 列表使用摘要，打开时读取正文 | 已具备 |
| 图片独立存储 | `note_assets` + `hello-asset://asset-id` | 已具备 |
| 搜索正文镜像 | `note_search.body_text` | 已具备，但不是 FTS5 |
| 保存队列 | Swift 侧串行保存，并合并同会话中的较旧排队正文 | 已具备 |
| 干净状态快速 flush | `state.dirty == false` 时不再调用 `editor.getHtml()` | 已具备 |
| 长段落处理 | 超过约 2,000 字的纯文本段落自动分段 | 已具备 |
| 性能日志 | 编辑器加载、打开、保存和列表查询已有耗时记录 | 基础具备 |

## 3. CR-001：缺少编辑过程中的轻量草稿快照

### 严重级别

**P0 / Data Loss Risk**

### 代码证据

当前网页编辑器使用设置中的 5/10/30/60 秒间隔发送正文保存：

[index.html](../Sources/HelloMac/Resources/editor/index.html) 中的 `scheduleSnapshot()` 使用 `setInterval`。

同时，节点快照缓存仅在编辑器处于干净状态时执行：

```javascript
if (state.loading || state.dirty) return;
```

### 风险

用户输入后，如果应用在下一次自动保存前崩溃，可能丢失最近几秒到几十秒的内容。

当前磁盘快照主要是性能缓存，不是实时草稿保护机制。

### 建议方案

增加独立的轻量草稿存储，不直接频繁更新主 SQLite 正文：

```text
用户停止输入 500～800ms
        ↓
生成当前 Slate 节点 JSON
        ↓
写入 draft/{noteID}.draft
        ↓
SQLite 主正文仍按 5/10/30/60 秒保存
        ↓
主正文保存成功后删除对应 draft
```

草稿文件必须包含：

```json
{
  "noteID": "...",
  "sessionID": "...",
  "revision": 12,
  "seq": 42,
  "fingerprint": "...",
  "snapshot": "...",
  "savedAt": "..."
}
```

### 约束

- 草稿写入必须原子替换，避免写一半损坏。
- 单篇草稿设置大小上限。
- 草稿只用于恢复未保存内容，不替代 SQLite 正文。
- 启动或打开笔记时发现草稿，应提示“恢复未保存内容”。
- 主正文保存成功后才删除草稿。
- 草稿恢复必须校验 `noteID + revision + fingerprint`。

### 验收标准

- 输入后 1 秒内存在本地草稿。
- 强制终止应用后，重新打开可以恢复最近草稿。
- 正常保存后草稿自动清理。
- 50,000 字文档的草稿写入不阻塞主线程输入。

## 4. CR-002：桥接调用没有统一超时

### 严重级别

**P0 / Reliability Risk**

### 代码证据

当前 `EditorController` 中的 `requestFlushPayload()` 直接使用 continuation 等待 `callAsyncJavaScript`：

[EditorWebView.swift](../Sources/HelloMac/Services/EditorWebView.swift) 中没有统一的请求超时、请求 ID 或取消状态。

### 风险

- WebContent 卡死时，切换页面可能一直等待。
- 导出、备份和退出可能一直等待编辑器返回。
- 迟到的旧回调可能影响新笔记状态。

### 建议方案

抽象统一桥接请求：

```swift
struct EditorBridgeRequest {
    let requestID: String
    let noteID: String
    let sessionID: String
    let revision: Int
    let type: String
    let deadline: UInt64
}
```

每个请求必须具备：

- `requestID`
- `noteID`
- `sessionID`
- `revision`
- 超时时间
- 成功回调
- 失败回调
- 超时回调

超时后不能假设 JavaScript 已经停止执行。正确处理方式是：

1. Swift 侧将请求标记为过期。
2. JavaScript 回调返回时校验 `requestID/sessionID/revision`。
3. 过期回调直接丢弃。
4. 当前编辑器状态标记为“需要恢复”或“保存失败”。

### 建议的超时策略

不要一开始给所有请求设置同一个超时：

| 请求 | 建议策略 |
| --- | --- |
| `ready` | 页面加载超时后重载 |
| `load` | 记录失败并回退 HTML |
| `flush` | 允许更长时间，但必须有上限 |
| `find` | 较短超时，失败不影响正文 |
| `replace` | 失败时不更新“已保存”状态 |
| 图片插入 | 单独超时并保留正文 |

### 验收标准

- WebContent 卡死时，切页不无限等待。
- 超时后用户看到明确提示。
- 迟到 ACK 不会修改新笔记的保存状态。
- 应用退出不会因为编辑器回调丢失而永远挂起。

## 5. CR-003：revision 已传递，但原生侧校验不完整

### 严重级别

**P1 / Data Consistency Risk**

### 代码证据

当前消息中包含 `revision`，但 `performFlushPass()` 主要校验：

```text
snapshot.noteId == currentNoteId
snapshot.sessionId == currentSessionId
```

没有明确校验：

```text
snapshot.revision == 当前 revision
```

### 建议方案

保存前统一校验：

```text
noteID 不一致       → 丢弃
sessionID 不一致    → 丢弃
revision 过期       → 丢弃并重新读取
seq <= savedSeq     → 不重复保存
```

如果网页端 revision 落后，但正文确实是用户刚输入的新内容，不应直接覆盖数据库。应该先判断当前编辑会话是否仍然属于同一 revision，必要时提示冲突。

### 验收标准

- 模拟快速切换笔记，旧笔记消息不会写入新笔记。
- 模拟数据库 revision 增长，旧 snapshot 不会覆盖新内容。
- 过期消息有日志但不弹出误导性的保存成功提示。

## 6. CR-004：跨顶层页面复用 WKWebView 的建议正确，但不应直接提升整个 NotesViewModel

### 严重级别

**P1 / Performance Optimization**

### 评估

DeepSeek 识别到当前 `NotesView` 使用 `@StateObject`，切换顶层页面后可能释放 `NotesViewModel` 和 `EditorController`，这个判断基本正确。

但不建议直接让 `AppModel` 持有 `NotesViewModel`，因为：

- `NotesViewModel` 反过来强引用 `AppModel`。
- SwiftUI 状态、业务数据和 WebView 生命周期会耦合。
- 更容易产生任务泄漏和闭包循环引用。

### 建议架构

单独增加 `NoteEditorSession`：

```text
AppModel
└── NoteEditorSession
    ├── EditorController
    ├── 当前笔记信息
    ├── 当前会话 ID
    ├── flush()
    ├── draft recovery
    └── bridge state

NotesViewModel
└── 负责列表、目录、标签、标题和业务操作
```

`NotesView` 只使用已有 Session，不负责创建 WebView。

### 实施前必须先测量

比较：

1. 工作笔记内部切换。
2. 工作小记 → 工作笔记。
3. 待办 → 工作笔记。
4. 连续快速切换三个页面。

记录：

- `editor_ready`
- `note_switch_total`
- 页面返回到可编辑状态的时间
- WKWebView 常驻内存
- 应用总内存

如果跨页返回只增加一次可接受的初始化成本，不应为了理论收益引入复杂的常驻生命周期。

## 7. CR-005：`note_search` 是搜索镜像，不是 FTS5 索引

### 严重级别

**P2 / Scale Risk**

### 当前事实

`note_search` 已经把正文转换为纯文本，避免扫描编辑器 DOM，这个方向正确。

但当前查询使用：

```sql
LIKE '%query%'
```

因此它的性能上限取决于笔记数量和正文总量。

### 建议

当前笔记量较少时保持现状，不要立即引入 FTS5。

当出现以下情况时再升级：

- 笔记数量超过 3,000～5,000 条。
- 全局搜索明显超过 100ms。
- 搜索需要前缀、分词或结果高亮。

升级时可以使用 FTS5，但必须保留 `note_search` 作为简单摘要镜像或兼容层，避免一次性改动搜索和备份结构。

## 8. CR-006：性能基准方案正确，但必须区分冷启动、热切换和编辑性能

### 严重级别

**P1 / Measurement Quality**

当前 Spike 已经证明：

- 多段 5 万字输入基本可接受。
- 单段 5 万字输入明显变慢。
- 完整 HTML 桥接不是当前主要瓶颈。

因此不要只用一个“编辑器加载耗时”判断性能。

### 建议测试维度

| 维度 | 说明 |
| --- | --- |
| 冷启动 | 第一次创建 WKWebView 和加载资源 |
| 热切换 | 已有 WebView 内切换笔记 |
| 跨页返回 | 离开笔记页后再次进入 |
| 编辑输入 | 中文输入、连续输入、格式化输入 |
| 保存 | HTML 序列化、桥接、SQLite 提交全过程 |
| 恢复 | 快照恢复、HTML 回退、草稿恢复 |
| 查找替换 | 当前文档查找、单次替换、批量替换 |

### 建议门槛

以下门槛应在 Release 构建中验证：

- 多段 50,000 字连续输入 P95 ≤ 100ms。
- 单段超过约 2,000 字时必须自动分段，不把单段 50,000 字作为正常场景。
- 已缓存笔记热切换 P95 ≤ 150ms，具体值以同一机器重复测试结果为准。
- 保存 150 KB 左右正文不阻塞主线程，P95 建议控制在 300ms 内。
- 桥接超时必须有上限，不能无限等待。
- 强制退出后，最近一次轻量草稿应可恢复。

当前 Spike 存在一定运行波动，因此每项至少重复 5 轮，报告 P50/P95/Max，不能只引用单次结果。

## 9. 不建议现在实施的内容

以下判断可以保留：

1. 不立即改为 `NSTextView + TextKit 2`。
2. 不立即引入 block 虚拟化。
3. 不为了模仿云雀而立即拆分完整 wangEditor Bundle。
4. 不把 500～800ms 防抖直接等同于每 500ms 写 SQLite 主正文。
5. 不把 Slate 快照缓存当作主数据备份。

需要补充一个区别：

```text
500～800ms 轻量草稿快照 = 数据安全
5/10/30/60 秒 SQLite 主正文保存 = 正式持久化
```

两者可以同时存在，不是二选一。

## 10. 建议 DeepSeek 的实施顺序

### 第一阶段：安全底座

1. 增加 `DraftStore`。
2. 增加 bridge request ID 和超时。
3. 严格校验 `noteID/revision/sessionID/seq`。
4. 补充迟到 ACK 丢弃逻辑。
5. 增加草稿恢复测试。

### 第二阶段：WebContent 恢复

1. 实现 WebContent 终止回调。
2. 重载编辑器页面。
3. 恢复最近快照或草稿。
4. 恢复后重新建立当前 session。
5. 增加崩溃恢复和保存中断测试。

### 第三阶段：页面切换性能

1. 抽取 `NoteEditorSession`。
2. 将 Session 提升到主窗口级持有。
3. NotesView 只挂载已有 WKWebView。
4. 测量跨页返回收益和内存代价。
5. 如果收益不明显，保留当前按页面创建方式。

### 第四阶段：搜索规模化

1. 先记录搜索耗时和笔记数量。
2. 达到阈值后再引入 FTS5。
3. 保留现有搜索镜像作为回退路径。

## 11. 变更前后验证要求

每次性能改动都必须执行：

```bash
swift test
swift build -c release
```

并至少验证：

- 新建笔记
- 切换笔记
- 离开和返回笔记页
- 连续输入
- 自动保存
- 退出保存
- 查找替换
- 插入图片
- WebContent 恢复
- 应用异常退出后的草稿恢复

性能报告不记录正文、标题、搜索词、图片内容或网址参数。

## 12. CR 最终结论

DeepSeek 的评估可以继续使用，但应按以下结论修订：

```text
正确：继续保留 wangEditor，优化架构链路。
正确：桥接超时和 WebContent 崩溃恢复是必要能力。
正确：跨页复用有性能收益，但需要先测量，优先级为 P1。
修正：note_search 是搜索镜像，不是 FTS5 索引。
补充：revision 已传递，但原生侧必须严格校验。
提高优先级：500～800ms 轻量草稿快照应列为 P0，解决数据丢失风险。
```

最终目标不是让 wangEditor 在所有极端文档下都变成最快，而是做到：

```text
输入不卡顿
切换不串文
异常不丢稿
保存不假成功
桥接不无限等待
```
