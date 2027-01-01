# Hello macOS Changelog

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
