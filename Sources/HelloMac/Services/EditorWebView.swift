import AppKit
import HelloMacCore
import SwiftUI
import WebKit

struct EditorSaveResult {
    let ok: Bool
    let revision: Int?
    let error: String?
    let isConflict: Bool
}

private struct EditorBridgeTimeoutError: LocalizedError {
    let action: String

    var errorDescription: String? {
        "编辑器桥接超时：\(action)"
    }
}

final class AssetSchemeHandler: NSObject, WKURLSchemeHandler {
    private let repository: Repository

    init(repository: Repository) {
        self.repository = repository
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url else {
            urlSchemeTask.didFailWithError(HelloError("图片地址为空"))
            return
        }
        let raw = url.absoluteString.replacingOccurrences(of: "hello-asset://", with: "")
        let id = raw.components(separatedBy: "/").first ?? url.host ?? ""
        Task { [repository] in
            do {
                guard let asset = try await repository.asset(id: id) else {
                    throw HelloError("图片不存在")
                }
                let response = URLResponse(url: url, mimeType: asset.mime, expectedContentLength: asset.data.count, textEncodingName: nil)
                DispatchQueue.main.async {
                    urlSchemeTask.didReceive(response)
                    urlSchemeTask.didReceive(asset.data)
                    urlSchemeTask.didFinish()
                }
            } catch {
                DispatchQueue.main.async {
                    urlSchemeTask.didFailWithError(error)
                }
            }
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}
}

@MainActor
final class EditorController: NSObject, ObservableObject, WKNavigationDelegate, WKScriptMessageHandler, HelloEditorCommandSink {
    let webView: WKWebView
    private let repository: Repository
    private(set) var currentNoteId: String?
    private(set) var currentLogDate: String?
    private(set) var documentMode: HelloEditorDocumentMode = .note
    private(set) var currentSessionId = UUID().uuidString
    private var revision = 1
    private var ready = false
    private var pendingLoad: [String: Any]?
    private var pendingSnapshotCacheReset = false
    private var pendingTheme = "light"
    private var isFlushing = false
    private var flushWaiters: [CheckedContinuation<Bool, Never>] = []
    private struct SaveRequest {
        let noteId: String
        let sessionId: String
        var seq: Int
        var html: String
        var continuations: [CheckedContinuation<EditorSaveResult, Never>]
    }
    private var saveQueue: [SaveRequest] = []
    private var saveWorkerActive = false
    private var lastSavedSeq = 0
    private var autoSaveInterval = 10
    private var loadStartedAt: UInt64 = 0
    private var loadRetryCount = 0
    private var currentHTML = ""
    private var currentHTMLFingerprint = ""
    private var currentPlainText = ""

    var saveHandler: ((_ noteId: String, _ html: String, _ expectedRevision: Int, _ seq: Int, _ sessionId: String) async -> EditorSaveResult)?
    var logSaveHandler: ((_ date: String, _ html: String, _ expectedRevision: Int, _ seq: Int, _ sessionId: String) async -> EditorSaveResult)?
    var onLoaded: ((String) -> Void)?
    var onDraftRestored: ((String) -> Void)?
    var onChanged: (() -> Void)?
    var onBridgeError: ((String) -> Void)?
    var onRequestImage: (() -> Void)?

    func focus() {
        webView.window?.makeFirstResponder(webView)
    }

    func execute(_ command: HelloEditorCommand) {
        guard ready,
              let data = try? JSONSerialization.data(withJSONObject: command.rawValue),
              let json = String(data: data, encoding: .utf8) else { return }
        webView.evaluateJavaScript("window.HelloEditor && window.HelloEditor.executeCommand(\(json));", completionHandler: nil)
    }

    init(repository: Repository) {
        self.repository = repository
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.setURLSchemeHandler(AssetSchemeHandler(repository: repository), forURLScheme: "hello-asset")
        let controller = WKUserContentController()
        config.userContentController = controller
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        controller.add(self, name: "helloEditor")
        webView.navigationDelegate = self
        loadEditorPage()
    }

    private func loadEditorPage() {
        let sourceResources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/editor/index.html")
        let candidates: [URL?] = [
            Bundle.main.resourceURL?.appendingPathComponent("editor/index.html"),
            sourceResources,
        ]
        guard let url = candidates.compactMap({ $0 }).first(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
            onBridgeError?("找不到编辑器资源 index.html")
            return
        }
        webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        onBridgeError?("编辑器加载失败：\(error.localizedDescription)")
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        onBridgeError?("编辑器加载失败：\(error.localizedDescription)")
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        let noteId = currentNoteId
        let oldSessionId = currentSessionId
        let noteRevision = revision
        let html = currentHTML
        let fingerprint = currentHTMLFingerprint
        let plain = currentPlainText
        let mode = documentMode
        let logDate = currentLogDate
        let theme = pendingTheme

        ready = false
        currentSessionId = UUID().uuidString
        lastSavedSeq = 0
        loadRetryCount = 0
        loadStartedAt = DispatchTime.now().uptimeNanoseconds
        OperationLog.shared.record(
            module: mode == .log ? "小记" : "笔记",
            action: "编辑器进程恢复",
            error: "WebContent 进程终止",
            detail: "note=\(String(noteId?.prefix(8) ?? "none")) oldSession=\(String(oldSessionId.prefix(8)))"
        )

        if mode == .log, let logDate {
            let newSessionId = currentSessionId
            pendingLoad = [
                "noteId": "log:\(logDate)",
                "documentKind": HelloEditorDocumentMode.log.rawValue,
                "toolbarMode": HelloEditorDocumentMode.log.rawValue,
                "sessionId": newSessionId,
                "revision": noteRevision,
                "htmlFingerprint": fingerprint,
                "html": html,
                "plain": plain,
                "theme": theme,
                "autoSaveInterval": autoSaveInterval,
            ]
            loadEditorPage()
            return
        }

        guard let noteId, !noteId.isEmpty else {
            loadEditorPage()
            return
        }

        let newSessionId = currentSessionId
        Task { @MainActor [weak self] in
            guard let self else { return }
            let draft = await NoteDraftStore.shared.load(
                noteId: noteId,
                revision: noteRevision,
                baseFingerprint: fingerprint
            )
            let snapshot = draft == nil
                ? await NoteSnapshotStore.shared.load(noteId: noteId, revision: noteRevision, fingerprint: fingerprint)
                : nil
            guard self.currentNoteId == noteId, self.currentSessionId == newSessionId else { return }

            var payload: [String: Any] = [
                "noteId": noteId,
                "sessionId": newSessionId,
                "revision": noteRevision,
                "htmlFingerprint": fingerprint,
                "theme": theme,
                "autoSaveInterval": self.autoSaveInterval,
            ]
            if let draft, !draft.snapshot.isEmpty {
                payload["draftSnapshot"] = draft.snapshot
                payload["draftSeq"] = draft.seq
            } else if let snapshot, !snapshot.isEmpty {
                payload["snapshot"] = snapshot
            } else {
                payload["html"] = html
            }

            self.pendingLoad = payload
            self.loadEditorPage()
        }
    }

    private func markReadyIfNeeded() {
        guard !ready else { return }
        ready = true
        if pendingSnapshotCacheReset {
            pendingSnapshotCacheReset = false
            clearSnapshotCacheInPage()
        }
        if let pending = pendingLoad {
            pendingLoad = nil
            applyLoad(pending)
        }
    }

    func load(note: NoteDetail, theme: String, snapshot: String? = nil, draft: NoteDraft? = nil) {
        documentMode = .note
        currentLogDate = nil
        currentNoteId = note.summary.id
        currentSessionId = UUID().uuidString
        revision = note.summary.revision
        lastSavedSeq = 0
        loadRetryCount = 0
        pendingTheme = theme
        loadStartedAt = DispatchTime.now().uptimeNanoseconds
        let fingerprint = NoteSnapshotStore.fingerprint(note.html)
        currentHTML = note.html
        currentHTMLFingerprint = fingerprint
        currentPlainText = ""
        var payload: [String: Any] = [
            "noteId": note.summary.id,
            "documentKind": HelloEditorDocumentMode.note.rawValue,
            "toolbarMode": HelloEditorDocumentMode.note.rawValue,
            "sessionId": currentSessionId,
            "revision": note.summary.revision,
            "htmlFingerprint": fingerprint,
            "theme": theme,
            "autoSaveInterval": autoSaveInterval,
        ]
        if let draft, !draft.snapshot.isEmpty {
            payload["draftSnapshot"] = draft.snapshot
            payload["draftSeq"] = draft.seq
        } else if let snapshot, !snapshot.isEmpty {
            payload["snapshot"] = snapshot
        } else {
            payload["html"] = note.html
        }
        if ready {
            applyLoad(payload)
        } else {
            pendingLoad = payload
        }
    }

    /// 小记复用同一个 WKWebView 编辑器，但只加载轻量工具栏，不启用图片和 Slate 草稿缓存。
    func loadLog(date: String, content: String, html: String, revision: Int, theme: String) {
        documentMode = .log
        currentLogDate = date
        currentNoteId = "log:\(date)"
        currentSessionId = UUID().uuidString
        self.revision = revision
        lastSavedSeq = 0
        loadRetryCount = 0
        pendingTheme = theme
        loadStartedAt = DispatchTime.now().uptimeNanoseconds
        currentPlainText = content
        // V1.0.33 之前的小记 HTML 来自 AppKit Cocoa HTML Writer，直接交给 wangEditor
        // 会把 CSS 规则当作正文显示。保留纯文本内容，交给同一编辑器重新生成安全 HTML。
        let isLegacyCocoaHTML = html.localizedCaseInsensitiveContains("Cocoa HTML Writer")
            || html.localizedCaseInsensitiveContains("<!DOCTYPE html")
        let sourceHTML = html.isEmpty || isLegacyCocoaHTML ? "" : html
        currentHTML = sourceHTML
        currentHTMLFingerprint = NoteSnapshotStore.fingerprint(sourceHTML)
        let payload: [String: Any] = [
            "noteId": currentNoteId as Any,
            "documentKind": HelloEditorDocumentMode.log.rawValue,
            "toolbarMode": HelloEditorDocumentMode.log.rawValue,
            "sessionId": currentSessionId,
            "revision": revision,
            "htmlFingerprint": currentHTMLFingerprint,
            "html": sourceHTML,
            "plain": content,
            "theme": theme,
            "autoSaveInterval": autoSaveInterval,
        ]
        if ready {
            applyLoad(payload)
        } else {
            pendingLoad = payload
        }
    }

    func unload() {
        documentMode = .note
        currentLogDate = nil
        currentNoteId = nil
        currentSessionId = UUID().uuidString
        pendingLoad = nil
        loadStartedAt = 0
        currentHTML = ""
        currentHTMLFingerprint = ""
        currentPlainText = ""
    }

    /// 清除网页进程内的 Slate 快照。恢复备份后必须执行，避免同 ID/同 revision 的旧缓存覆盖新正文。
    func clearSnapshotCache() {
        pendingSnapshotCacheReset = true
        guard ready else { return }
        pendingSnapshotCacheReset = false
        clearSnapshotCacheInPage()
    }

    private func clearSnapshotCacheInPage() {
        webView.evaluateJavaScript("window.HelloEditor && window.HelloEditor.clearSnapshotCache();", completionHandler: nil)
    }

    private func applyLoad(_ payload: [String: Any]) {
        webView.callAsyncJavaScript(
            "if (window.HelloEditor) { window.HelloEditor.load(payload); return true; } return false;",
            arguments: ["payload": payload],
            in: nil,
            in: .page
        ) { [weak self] result in
            if case .failure(let error) = result {
                guard let self,
                      let noteId = payload["noteId"] as? String,
                      let sessionId = payload["sessionId"] as? String,
                      self.currentNoteId == noteId,
                      self.currentSessionId == sessionId else { return }
                let moduleName = (payload["documentKind"] as? String) == HelloEditorDocumentMode.log.rawValue ? "小记" : "笔记"
                if self.loadRetryCount < 1 {
                    self.loadRetryCount += 1
                    OperationLog.shared.record(
                        module: moduleName,
                        action: "编辑器加载重试",
                        error: error.localizedDescription,
                        detail: "note=\(String(noteId.prefix(8)))"
                    )
                    Task { @MainActor [weak self] in
                        try? await Task.sleep(nanoseconds: 80_000_000)
                        guard let self,
                              self.currentNoteId == noteId,
                              self.currentSessionId == sessionId else { return }
                        self.applyLoad(payload)
                    }
                } else {
                    OperationLog.shared.record(module: moduleName, action: "编辑器加载", error: error.localizedDescription)
                    self.onBridgeError?("加载\(moduleName)内容失败：\(error.localizedDescription)")
                }
            }
        }
    }

    func setTheme(_ theme: String) {
        pendingTheme = theme
        guard ready else { return }
        webView.evaluateJavaScript("window.HelloEditor && window.HelloEditor.setTheme(\(jsonString(theme)));", completionHandler: nil)
    }

    /// 同步自动保存间隔到编辑器页面（秒）
    func setAutoSaveInterval(_ seconds: Int) {
        autoSaveInterval = max(1, seconds)
        guard ready else { return }
        webView.evaluateJavaScript("window.HelloEditor && window.HelloEditor.setAutoSaveInterval(\(autoSaveInterval));", completionHandler: nil)
    }

    private func jsonString(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value]), let array = String(data: data, encoding: .utf8) else { return "\"\"" }
        return String(array.dropFirst().dropLast())
    }

    /// WebKit 回调异常时不能让 Swift continuation 永久等待。
    /// 迟到回调会被 completed 标记丢弃，不会二次 resume。
    private func callAsyncJavaScriptWithTimeout(
        _ script: String,
        arguments: [String: Any],
        action: String,
        timeout: TimeInterval
    ) async -> Result<Any?, Error> {
        await withCheckedContinuation { continuation in
            var completed = false
            let finish: (Result<Any?, Error>) -> Void = { result in
                guard !completed else { return }
                completed = true
                continuation.resume(returning: result)
            }

            webView.callAsyncJavaScript(script, arguments: arguments, in: nil, in: .page) { result in
                DispatchQueue.main.async {
                    switch result {
                    case .success(let value): finish(.success(value))
                    case .failure(let error): finish(.failure(error))
                    }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) {
                finish(.failure(EditorBridgeTimeoutError(action: action)))
            }
        }
    }

    func insertImage(data: Data, mime: String, name: String) async throws {
        guard documentMode == .note, let noteId = currentNoteId else { throw HelloError("当前没有打开笔记") }
        let assetId = try await repository.saveNoteAsset(noteId: noteId, data: data, mime: mime, name: name)
        let args = "\(jsonString(assetId)), \(jsonString(name))"
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            webView.evaluateJavaScript("window.HelloEditor && window.HelloEditor.insertImage(\(args));") { _, _ in
                continuation.resume()
            }
        }
    }

    func snapshotHTML() async -> String? {
        guard ready, currentNoteId != nil else { return nil }
        let result = await requestFlushPayload()
        guard case .success(let value) = result,
              let raw = value as? String,
              let snapshot = EditorBridgeSnapshot(json: raw) else {
            return nil
        }
        return snapshot.html
    }

    func plainText() async -> String {
        guard ready, currentNoteId != nil else { return currentPlainText }
        let script = "window.HelloEditor && typeof window.HelloEditor.getPlainText === 'function' ? window.HelloEditor.getPlainText() : '';"
        let result = await callAsyncJavaScriptWithTimeout(script, arguments: [:], action: "plainText", timeout: 2)
        guard case .success(let value) = result, let text = value as? String else { return currentPlainText }
        currentPlainText = text
        return text
    }

    func find(query: String, direction: Int = 1, restart: Bool = false) async -> FindReplaceResult {
        await callFindReplaceMethod(
            "find",
            arguments: ["query": query, "direction": direction, "restart": restart]
        )
    }

    func replaceCurrent(query: String, replacement: String) async -> FindReplaceResult {
        await callFindReplaceMethod(
            "replaceCurrent",
            arguments: ["query": query, "direction": 1, "restart": false, "replacement": replacement]
        )
    }

    func replaceAll(query: String, replacement: String) async -> FindReplaceResult {
        await callFindReplaceMethod(
            "replaceAll",
            arguments: ["query": query, "direction": 1, "restart": false, "replacement": replacement]
        )
    }

    private func callFindReplaceMethod(_ method: String, arguments: [String: Any]) async -> FindReplaceResult {
        guard ready else { return .empty }
        let script = """
            if (!window.HelloEditor || typeof window.HelloEditor.\(method) !== 'function') { return null; }
            // `find` does not pass a replacement argument. `callAsyncJavaScript`
            // exposes only the keys present in `arguments`, so reading the bare
            // `replacement` variable unconditionally raises a ReferenceError and
            // makes a valid note search look like an empty result.
            const q = typeof query === 'undefined' ? '' : String(query);
            const d = typeof direction === 'undefined' ? 1 : Number(direction);
            const r = typeof restart === 'undefined' ? false : Boolean(restart);
            const replacementValue = typeof replacement === 'undefined' ? '' : String(replacement);
            const result = window.HelloEditor.\(method)(q, d, r, replacementValue);
            return result == null ? null : JSON.stringify(result);
            """
        let result = await callAsyncJavaScriptWithTimeout(script, arguments: arguments, action: method, timeout: 2)
        guard case .success(let value) = result,
              let raw = value as? String,
              let data = raw.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            if case .failure(let error) = result {
                OperationLog.shared.record(module: documentMode == .log ? "小记" : "笔记", action: "编辑器查找替换", error: error.localizedDescription)
            }
            return .empty
        }
        let index = (json["index"] as? NSNumber)?.intValue ?? 0
        let count = (json["count"] as? NSNumber)?.intValue ?? 0
        let replaced = (json["replaced"] as? NSNumber)?.intValue ?? 0
        return FindReplaceResult(index: index, count: count, replaced: replaced)
    }

    private enum FlushPassOutcome {
        case clean
        case saved
        case failed
    }

    /// 串行执行保存并确认没有新的未保存编辑。并发调用者等待前一轮结束后必须再执行完整轮次，
    /// 不能复用前一轮结果，以覆盖等待期间产生的新输入。
    func flush() async -> Bool {
        guard ready, currentNoteId != nil else { return true }
        if isFlushing {
            return await withCheckedContinuation { continuation in
                flushWaiters.append(continuation)
            }
        }
        isFlushing = true
        var finalResult = true
        while true {
            let roundWaiters = flushWaiters
            flushWaiters.removeAll()
            var roundOK = true
            var savedPasses = 0
            passLoop: while true {
                switch await performFlushPass() {
                case .failed:
                    roundOK = false
                    break passLoop
                case .clean:
                    break passLoop
                case .saved:
                    savedPasses += 1
                    if savedPasses >= 20 {
                        onBridgeError?("保存尚未完成，请稍后重试")
                        roundOK = false
                        break passLoop
                    }
                }
            }
            finalResult = roundOK
            if !roundOK {
                roundWaiters.forEach { $0.resume(returning: false) }
                while !flushWaiters.isEmpty {
                    flushWaiters.removeFirst().resume(returning: false)
                }
                break
            }
            roundWaiters.forEach { $0.resume(returning: true) }
            if flushWaiters.isEmpty { break }
        }
        isFlushing = false
        return finalResult
    }

    private func performFlushPass() async -> FlushPassOutcome {
        guard let noteId = currentNoteId else { return .clean }
        let result = await requestFlushPayload()
        let value: Any?
        switch result {
        case .failure(let error):
            OperationLog.shared.record(module: "笔记", action: "编辑器保存桥接", error: error.localizedDescription)
            onBridgeError?("保存失败，请稍后重试")
            return .failed
        case .success(let snapshotValue):
            value = snapshotValue
        }
        if value == nil || value is NSNull {
            // 没有打开的笔记或编辑器无需保存，视为干净状态。
            return .clean
        }
        guard let raw = value as? String,
              let snapshot = EditorBridgeSnapshot(json: raw) else {
            let valueType = String(describing: type(of: value))
            OperationLog.shared.record(module: "笔记", action: "编辑器保存桥接", error: "返回内容格式无效", detail: "type=\(valueType)")
            onBridgeError?("编辑器未返回可保存内容，请稍后重试")
            return .failed
        }
        let snapshotNoteId = snapshot.noteId
        let snapshotSession = snapshot.sessionId
        guard snapshotNoteId == currentNoteId,
              snapshotSession == currentSessionId,
              snapshotNoteId == noteId,
              snapshot.revision == revision else {
            OperationLog.shared.record(module: "笔记", action: "编辑器保存桥接", error: "会话已过期", detail: "note=\(String(snapshotNoteId.prefix(8)))")
            return .failed
        }
        let html = snapshot.html
        let seq = snapshot.seq
        let dirty = snapshot.dirty || seq > lastSavedSeq
        if !dirty || seq <= lastSavedSeq {
            if dirty {
                // 保存确认可能尚未被网页侧处理，重发 ack 让 dirty 状态归位。
                let okResult = EditorSaveResult(ok: true, revision: revision, error: nil, isConflict: false)
                sendAck(
                    noteId: snapshotNoteId,
                    sessionId: snapshotSession,
                    seq: seq,
                    result: okResult,
                    fingerprint: NoteSnapshotStore.fingerprint(html)
                )
            }
            return .clean
        }
        let outcome = await saveSnapshot(noteId: snapshotNoteId, sessionId: snapshotSession, seq: seq, html: html)
        return outcome.ok ? .saved : .failed
    }

    private func requestFlushPayload() async -> Result<Any?, Error> {
        // 不直接返回 JavaScript object。WKWebView 在不同版本/上下文下可能将其桥接为
        // NSDictionary、JSValue 或其他类型，导致保存内容被误判为无效。
        let script = """
            if (!window.HelloEditor) { return null; }
            const snapshot = window.HelloEditor.flush();
            return snapshot == null ? null : JSON.stringify(snapshot);
            """
        return await callAsyncJavaScriptWithTimeout(script, arguments: [:], action: "flush", timeout: 6)
    }

    private func saveSnapshot(noteId: String, sessionId: String, seq: Int, html: String) async -> EditorSaveResult {
        await withCheckedContinuation { continuation in
            // 同一会话中，队列里的旧正文没有保存价值。只保留最新 seq，
            // 但要唤醒所有等待旧请求的调用者，避免切换笔记时出现悬挂 continuation。
            if let lastIndex = saveQueue.indices.last,
               saveQueue[lastIndex].noteId == noteId,
               saveQueue[lastIndex].sessionId == sessionId {
                if seq >= saveQueue[lastIndex].seq {
                    saveQueue[lastIndex].seq = seq
                    saveQueue[lastIndex].html = html
                    saveQueue[lastIndex].continuations.append(continuation)
                } else {
                    continuation.resume(returning: EditorSaveResult(ok: true, revision: revision, error: nil, isConflict: false))
                }
            } else {
                saveQueue.append(SaveRequest(
                    noteId: noteId,
                    sessionId: sessionId,
                    seq: seq,
                    html: html,
                    continuations: [continuation]
                ))
            }
            processSaveQueue()
        }
    }

    private func processSaveQueue() {
        guard !saveWorkerActive, !saveQueue.isEmpty else { return }
        let request = saveQueue.removeFirst()
        saveWorkerActive = true
        Task { @MainActor [weak self] in
            guard let self else {
                let result = EditorSaveResult(ok: false, revision: nil, error: "编辑器已关闭", isConflict: false)
                request.continuations.forEach { $0.resume(returning: result) }
                return
            }
            let result = await self.performSaveSnapshot(
                noteId: request.noteId,
                sessionId: request.sessionId,
                seq: request.seq,
                html: request.html
            )
            request.continuations.forEach { $0.resume(returning: result) }
            self.saveWorkerActive = false
            self.processSaveQueue()
        }
    }

    private func performSaveSnapshot(noteId: String, sessionId: String, seq: Int, html: String) async -> EditorSaveResult {
        guard noteId == currentNoteId, sessionId == currentSessionId else {
            return EditorSaveResult(ok: true, revision: revision, error: nil, isConflict: false)
        }
        if seq <= lastSavedSeq {
            let result = EditorSaveResult(ok: true, revision: revision, error: nil, isConflict: false)
            sendAck(
                noteId: noteId,
                sessionId: sessionId,
                seq: seq,
                result: result,
                fingerprint: NoteSnapshotStore.fingerprint(html)
            )
            return result
        }
        let result: EditorSaveResult
        if documentMode == .log {
            guard let logDate = currentLogDate, let logSaveHandler else {
                return EditorSaveResult(ok: false, revision: nil, error: "小记保存服务未就绪", isConflict: false)
            }
            result = await logSaveHandler(logDate, html, revision, seq, sessionId)
        } else {
            guard let saveHandler else {
                return EditorSaveResult(ok: false, revision: nil, error: "保存服务未就绪", isConflict: false)
            }
            result = await saveHandler(noteId, html, revision, seq, sessionId)
        }
        if result.ok {
            lastSavedSeq = max(lastSavedSeq, seq)
            if let newRevision = result.revision, noteId == currentNoteId, sessionId == currentSessionId {
                revision = newRevision
            }
            if documentMode == .note {
                Task { await NoteDraftStore.shared.remove(noteId: noteId, throughSeq: seq) }
            }
        }
        sendAck(
            noteId: noteId,
            sessionId: sessionId,
            seq: seq,
            result: result,
            fingerprint: NoteSnapshotStore.fingerprint(html)
        )
        return result
    }

    private func sendAck(noteId: String, sessionId: String, seq: Int, result: EditorSaveResult, fingerprint: String) {
        let payload: [String: Any] = [
            "ok": result.ok,
            "revision": result.revision ?? revision,
            "seq": seq,
            "noteId": noteId,
            "sessionId": sessionId,
            "htmlFingerprint": fingerprint,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload), let json = String(data: data, encoding: .utf8) else { return }
        webView.evaluateJavaScript("window.HelloEditor && window.HelloEditor.ack(\(json));", completionHandler: nil)
    }

    func saveImageData(noteId: String, sessionId: String, mime: String, name: String, base64: String) async {
        guard documentMode == .note,
              noteId == currentNoteId,
              sessionId == currentSessionId,
              let data = Data(base64Encoded: base64) else { return }
        do {
            let assetId = try await repository.saveNoteAsset(noteId: noteId, data: data, mime: mime, name: name)
            let args = "\(jsonString(assetId)), \(jsonString(name))"
            _ = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                webView.evaluateJavaScript("window.HelloEditor && window.HelloEditor.insertImage(\(args));") { value, _ in
                    continuation.resume(returning: (value as? Bool) ?? false)
                }
            }
            _ = await flush()
        } catch {
            onBridgeError?("图片保存失败：\(error.localizedDescription)")
        }
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "helloEditor", let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "ready":
            markReadyIfNeeded()
        case "changed":
            guard body["noteId"] as? String == currentNoteId,
                  body["sessionId"] as? String == currentSessionId else { return }
            onChanged?()
        case "loaded":
            let noteId = body["noteId"] as? String ?? ""
            if loadStartedAt > 0 {
                let durationMs = Int((DispatchTime.now().uptimeNanoseconds - loadStartedAt) / 1_000_000)
                var detail = "note=\(String(noteId.prefix(8)))"
                if let metrics = body["metrics"] as? [String: Any] {
                    if let source = metrics["source"] as? String, !source.isEmpty {
                        detail += " source=\(source)"
                    }
                    if let normalize = metrics["normalizeMs"] as? NSNumber {
                        detail += " normalize=\(normalize.intValue)ms"
                    }
                    if let render = metrics["renderMs"] as? NSNumber {
                        detail += " render=\(render.intValue)ms"
                    }
                    if let restore = metrics["restoreMs"] as? NSNumber {
                        detail += " restore=\(restore.intValue)ms"
                    }
                }
                OperationLog.shared.recordIfNeeded(module: "笔记", action: "编辑器加载", durationMs: durationMs, detail: detail, thresholdMs: 120)
                loadStartedAt = 0
            }
            if noteId == currentNoteId {
                onLoaded?(noteId)
                if (body["draftRestored"] as? Bool) == true {
                    onDraftRestored?(noteId)
                }
            }
        case "snapshot":
            guard let noteId = body["noteId"] as? String,
                  let sessionId = body["sessionId"] as? String,
                  let html = body["html"] as? String else { return }
            let seq = (body["seq"] as? NSNumber)?.intValue ?? 0
            let snapshotRevision = (body["revision"] as? NSNumber)?.intValue ?? 0
            guard noteId == currentNoteId,
                  sessionId == currentSessionId,
                  snapshotRevision == revision else { return }
            currentHTML = html
            Task { [weak self] in
                _ = await self?.saveSnapshot(noteId: noteId, sessionId: sessionId, seq: seq, html: html)
            }
        case "draftSnapshot":
            guard documentMode == .note else { return }
            guard let noteId = body["noteId"] as? String,
                  let sessionId = body["sessionId"] as? String,
                  let fingerprint = body["fingerprint"] as? String,
                  let snapshot = body["snapshot"] as? String else { return }
            let draftRevision = (body["revision"] as? NSNumber)?.intValue ?? 0
            let seq = (body["seq"] as? NSNumber)?.intValue ?? 0
            guard noteId == currentNoteId,
                  sessionId == currentSessionId,
                  draftRevision == revision,
                  seq > lastSavedSeq else { return }
            Task { [weak self] in
                guard let self,
                      noteId == self.currentNoteId,
                      sessionId == self.currentSessionId,
                      draftRevision == self.revision,
                      seq > self.lastSavedSeq else { return }
                await NoteDraftStore.shared.save(
                    noteId: noteId,
                    sessionId: sessionId,
                    revision: draftRevision,
                    seq: seq,
                    baseFingerprint: fingerprint,
                    snapshot: snapshot
                )
            }
        case "snapshotCache":
            guard documentMode == .note else { return }
            guard let noteId = body["noteId"] as? String, !noteId.isEmpty,
                  let revision = (body["revision"] as? NSNumber)?.intValue,
                  let fingerprint = body["fingerprint"] as? String, !fingerprint.isEmpty,
                  let snapshot = body["snapshot"] as? String, !snapshot.isEmpty else { return }
            Task {
                await NoteSnapshotStore.shared.save(noteId: noteId, revision: revision, fingerprint: fingerprint, snapshot: snapshot)
            }
        case "snapshotFallback":
            guard let noteId = body["noteId"] as? String,
                  let sessionId = body["sessionId"] as? String,
                  let fallbackRevision = (body["revision"] as? NSNumber)?.intValue,
                  noteId == currentNoteId,
                  sessionId == currentSessionId,
                  fallbackRevision == revision else { return }
            applyLoad([
                "noteId": noteId,
                "sessionId": sessionId,
                "revision": fallbackRevision,
                "html": currentHTML,
                "htmlFingerprint": currentHTMLFingerprint,
                "theme": pendingTheme,
                "autoSaveInterval": autoSaveInterval,
            ])
        case "pasteImage":
            guard documentMode == .note else { return }
            guard let noteId = body["noteId"] as? String, let sessionId = body["sessionId"] as? String,
                  let mime = body["mime"] as? String, let name = body["name"] as? String, let base64 = body["base64"] as? String else { return }
            Task { [weak self] in
                await self?.saveImageData(noteId: noteId, sessionId: sessionId, mime: mime, name: name, base64: base64)
            }
        case "requestImage":
            guard documentMode == .note else { return }
            guard body["noteId"] as? String == currentNoteId,
                  body["sessionId"] as? String == currentSessionId else { return }
            onRequestImage?()
        default:
            break
        }
    }
}

struct EditorWebView: NSViewRepresentable {
    @ObservedObject var controller: EditorController

    func makeNSView(context: Context) -> WKWebView {
        controller.webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
