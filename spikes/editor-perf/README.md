# wangEditor 5 · WKWebView 性能验证 Spike

用于验证原生 macOS 方案中“单个 WKWebView + wangEditor 5”的关键性能目标，不依赖 Tauri，也不联网。

## 测试内容

1. **大文档加载**：`small`（200 字）、`multi50k`（200 段 × 250 字 = 5 万中文字符）、`single50k`（单段 5 万中文字符）的 `setHtml` 耗时。
2. **输入延迟**：在 5 万字文档中部插入中文，记录 `execCommand('insertText')` 到下一帧绘制的时间，输出 P50/P95/Max（验收目标 P95 ≤ 100ms）。
3. **正文读取**：`editor.getText()` 耗时。
4. **查找**：在 5 万字纯文本中统计关键字出现次数（模拟查找基础开销）。
5. **HTML 快照**：`editor.getHtml()` 耗时及大小。
6. **Swift ↔ JS 桥接**：Swift 通过 `evaluateJavaScript` 拉取完整 HTML 快照的往返耗时（评估 500ms 自动保存快照成本）。

> 当前测试不替代真实的 IME 中文组词、撤销栈与查找替换改造测试；这些需要在原型确认后再加。

## 运行方式

当前仓库已有 `node_modules/@wangeditor/editor`（5.1.23），直接执行：

```bash
cd /Users/ricky/workplace/java_place/outproject/hello-mac/spikes/editor-perf
chmod +x prepare-assets.sh
./prepare-assets.sh
swift build
swift run -c release EditorPerfSpike --auto
```

`--auto` 会打开窗口自动跑完基准，把 JSON 打印到终端并写入当前目录 `spike-report.json`，随后退出。手动运行（不加 `--auto`）可以在窗口中的编辑区直接输入体验，点击“重新运行测试”按钮查看结果。

> 需要 macOS 13+ 与 Xcode Command Line Tools。Spike 使用 Swift 5 语言模式，避免 Swift 6 严格并发检查干扰 AppKit 回调验证。

## 结果解读

- `scenarios.multi50k.typing.nextPaint.p95Ms` 是 5 万字多段文档的输入到下一帧时间，目标 ≤ 100ms。
- `scenarios.single50k.typing.nextPaint.p95Ms` 是单段 5 万字的极端情况，用于判断是否需要限制段落粒度或提前调整编辑器方案。
- `bridgeSnapshot.p95Ms` 是完整 HTML 经 WKWebView 桥接回 Swift 的耗时，用于评估 500ms 防抖快照是否可接受。
- 输入延迟采用窗口可见 + `requestAnimationFrame` + `setTimeout(0)` 近似“输入到下一帧完成”，未包含真实键盘事件硬件延迟；对比的是同一环境下不同文档规模之间的相对开销。

## 资源来源

`prepare-assets.sh` 从 `node_modules/@wangeditor/editor/dist` 复制锁定版本 `5.1.23` 的 `index.js` 与 `css/style.css` 到 `Sources/EditorPerfSpike/Resources/vendor/`，测试页面只加载本地文件。

## 本次实测记录（参考）

环境：Intel i7-1068NG7 / macOS 15.8.3 / Xcode 26.0.1 / wangEditor 5.1.23，Release 构建，`--auto` 自动运行：

| 场景 | 结果 |
| --- | --- |
| `small`（200 字）输入到下一帧 P95 | 18 ms |
| `multi50k`（200 段 × 250 字）输入到下一帧 P95 | 18 ms，通过 ≤100 ms 目标 |
| `single50k`（单段 5 万字）输入到下一帧 P95 | **141 ms（仍未通过 ≤100 ms 目标）** |
| `multi50k` / `single50k` `setHtml` 加载 | 557 ms / 460 ms |
| 5 万字完整 HTML 经 `evaluateJavaScript` 桥接 P95 | 3.42 ms（约 150 KB） |

结论：本轮相对历史参考值，多段输入由 19ms 降至 18ms，单段输入由 178ms 降至 141ms，桥接由 6.54ms 降至 3.42ms；但本轮为单次 Release 复测，改善幅度需要后续多轮复测确认。多段结构的 5 万字笔记仍然流畅，完整快照桥接成本可接受；**单段 5 万字长段落仍超过 100ms 目标**，wangEditor/Slate 的主要瓶颈仍在长段落布局与输入后重渲染。当前输入测量使用 `execCommand('insertText')` 连续注入中文，不等同于真实键盘/IME 事件。

`spike-report.json` 被 `.gitignore` 忽略，可通过上述命令重新生成。
