import AppKit
import Foundation
import WebKit

/// wangEditor 5 在 WKWebView 中的最小性能验证宿主：
/// - 加载打包在 Resources 中的本地 wangEditor 页面（不联网）
/// - 可选 `--auto` 自动运行基准，把结果打印到 stdout 并写入 JSON 文件后退出
final class AppDelegate: NSObject, NSApplicationDelegate, WKNavigationDelegate {
    private var window: NSWindow!
    private var webView: WKWebView!
    private let autoRun = CommandLine.arguments.contains("--auto")
    private var started = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let controller = WKUserContentController()
        config.userContentController = controller

        let frame = NSRect(x: 0, y: 0, width: 1040, height: 820)
        webView = WKWebView(frame: frame, configuration: config)
        webView.navigationDelegate = self
        if #available(macOS 13.3, *) {
            webView.isInspectable = true
        }

        window = NSWindow(
            contentRect: frame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "wangEditor 5 · WKWebView Performance Spike"
        window.contentView = webView
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        guard let indexURL = locateIndexHTML() else {
            fputs("无法找到 Resources/index.html\n", stderr)
            NSApp.terminate(nil)
            return
        }
        webView.loadFileURL(indexURL, allowingReadAccessTo: indexURL.deletingLastPathComponent())
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    private func locateIndexHTML() -> URL? {
        let candidates: [URL?] = [
            Bundle.module.resourceURL?.appendingPathComponent("Resources/index.html"),
            Bundle.module.url(forResource: "index", withExtension: "html", subdirectory: "Resources"),
            Bundle.module.url(forResource: "index", withExtension: "html"),
        ]
        return candidates.compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard autoRun, !started else { return }
        started = true
        waitUntilReady(attempt: 0)
    }

    private func waitUntilReady(attempt: Int) {
        webView.evaluateJavaScript("Boolean(window.EditorSpike && window.EditorSpike.isReady())") { [weak self] value, error in
            guard let self else { return }
            if let error {
                fputs("页面就绪检查失败: \(error)\n", stderr)
                NSApp.terminate(nil)
                return
            }
            if (value as? Bool) == true {
                self.runBenchmark()
                return
            }
            if attempt > 100 {
                fputs("等待 EditorSpike 就绪超时\n", stderr)
                NSApp.terminate(nil)
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                self.waitUntilReady(attempt: attempt + 1)
            }
        }
    }

    private func runBenchmark() {
        webView.callAsyncJavaScript("return await window.EditorSpike.runAll();", arguments: [:], in: nil, in: .page) { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error):
                fputs("基准运行失败: \(error)\n", stderr)
                NSApp.terminate(nil)
            case .success(let value):
                guard var report = value as? [String: Any] else {
                    fputs("基准返回格式不正确\n", stderr)
                    NSApp.terminate(nil)
                    return
                }
                self.measureBridgeSnapshot(remaining: 20, samples: [], bytes: 0) { bridge in
                    report["bridgeSnapshot"] = bridge
                    self.output(report)
                }
            }
        }
    }

    /// Swift ↔ JS 完整 HTML 快照桥接耗时（评估 500ms 快照策略的传输成本）。
    private func measureBridgeSnapshot(
        remaining: Int,
        samples: [Double],
        bytes: Int,
        completion: @escaping ([String: Any]) -> Void
    ) {
        if remaining == 0 {
            completion(Self.statsReport(samples: samples, extra: ["htmlBytes": bytes]))
            return
        }
        let start = CFAbsoluteTimeGetCurrent()
        webView.evaluateJavaScript("window.EditorSpike.getCurrentHtml()") { [weak self] value, error in
            guard let self else { return }
            let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000
            if let error {
                completion(["error": "\(error)"])
                return
            }
            let html = value as? String ?? ""
            self.measureBridgeSnapshot(
                remaining: remaining - 1,
                samples: samples + [elapsed],
                bytes: html.utf8.count,
                completion: completion
            )
        }
    }

    private static func statsReport(samples: [Double], extra: [String: Any] = [:]) -> [String: Any] {
        let sorted = samples.sorted()
        func percentile(_ p: Double) -> Double {
            guard !sorted.isEmpty else { return 0 }
            let index = min(sorted.count - 1, Int(ceil(p * Double(sorted.count))) - 1)
            return sorted[max(0, index)]
        }
        var report: [String: Any] = [
            "count": sorted.count,
            "meanMs": sorted.isEmpty ? 0 : (sorted.reduce(0, +) / Double(sorted.count) * 100).rounded() / 100,
            "p50Ms": (percentile(0.5) * 100).rounded() / 100,
            "p95Ms": (percentile(0.95) * 100).rounded() / 100,
            "maxMs": ((sorted.last ?? 0) * 100).rounded() / 100,
        ]
        for (key, value) in extra {
            report[key] = value
        }
        return report
    }

    private func output(_ report: [String: Any]) {
        let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        if let data, let text = String(data: data, encoding: .utf8) {
            print("=== SPIKE_REPORT_BEGIN ===")
            print(text)
            print("=== SPIKE_REPORT_END ===")
            let outURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("spike-report.json")
            try? data.write(to: outURL)
            print("报告已写入: \(outURL.path)")
        }
        NSApp.terminate(nil)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
