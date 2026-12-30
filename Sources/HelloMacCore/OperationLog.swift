import Foundation

/// 轻量本地运行记录：只记录错误与慢操作耗时，不记录笔记正文、标题或搜索内容
public final class OperationLog: @unchecked Sendable {
    public static let shared = OperationLog(directoryURL: Repository.defaultDatabaseURL().deletingLastPathComponent())

    private let queue = DispatchQueue(label: "com.rickywuwu.hello.native.operation-log", qos: .utility)
    private let directoryURL: URL
    private let fileURL: URL
    private let maxFileSize = 1_048_576
    private let maxArchiveCount = 2
    private let formatter: DateFormatter

    public init(directoryURL: URL) {
        self.directoryURL = directoryURL
        fileURL = directoryURL.appendingPathComponent("运行记录.log")
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        self.formatter = formatter
    }

    /// 记录一条运行信息；建议只传入 ID 前缀、数量等不含用户内容的信息
    public func record(module: String, action: String, durationMs: Int? = nil, error: String? = nil, detail: String? = nil) {
        let timestamp = formatter.string(from: Date())
        var parts = [timestamp, module, action]
        if let durationMs { parts.append("duration=\(durationMs)ms") }
        if let error, !error.isEmpty { parts.append("result=error error=\(sanitize(error))") }
        if let detail, !detail.isEmpty { parts.append("detail=\(sanitize(detail))") }
        let line = parts.joined(separator: " | ") + "\n"
        queue.async { [weak self] in
            self?.append(line)
        }
    }

    /// 仅在发生错误或耗时达到阈值时记录，避免日常高频操作写日志
    public func recordIfNeeded(module: String, action: String, durationMs: Int? = nil, error: String? = nil, detail: String? = nil, thresholdMs: Int = 120) {
        if error == nil, (durationMs ?? 0) < thresholdMs { return }
        record(module: module, action: action, durationMs: durationMs, error: error, detail: detail)
    }

    /// 等待队列中待写入记录落盘（退出前调用）
    public func flush() {
        queue.sync {}
    }

    /// 读取当前及历史滚动日志，用于设置页导出
    public func exportText() async -> String {
        await withCheckedContinuation { continuation in
            queue.async { [weak self] in
                guard let self else {
                    continuation.resume(returning: "暂无运行记录")
                    return
                }
                var chunks: [String] = []
                let fileManager = FileManager.default
                for index in stride(from: self.maxArchiveCount, through: 1, by: -1) {
                    let archive = self.fileURL.appendingPathExtension("\(index)")
                    if let text = try? String(contentsOf: archive, encoding: .utf8), !text.isEmpty {
                        chunks.append(text)
                    }
                }
                if let current = try? String(contentsOf: self.fileURL, encoding: .utf8), !current.isEmpty {
                    chunks.append(current)
                }
                let text = chunks.joined(separator: "")
                continuation.resume(returning: text.isEmpty ? "暂无运行记录" : text)
            }
        }
    }

    private func append(_ line: String) {
        let fileManager = FileManager.default
        try? fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        rotateIfNeeded(fileManager: fileManager)
        guard let data = line.data(using: .utf8) else { return }
        if fileManager.fileExists(atPath: fileURL.path) {
            if let handle = try? FileHandle(forWritingTo: fileURL) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.close()
            }
        } else {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    private func rotateIfNeeded(fileManager: FileManager) {
        guard let attributes = try? fileManager.attributesOfItem(atPath: fileURL.path),
              let size = attributes[.size] as? NSNumber, size.intValue >= maxFileSize else { return }
        for index in stride(from: maxArchiveCount, through: 2, by: -1) {
            let source = fileURL.appendingPathExtension("\(index - 1)")
            let target = fileURL.appendingPathExtension("\(index)")
            if fileManager.fileExists(atPath: source.path) {
                try? fileManager.removeItem(at: target)
                try? fileManager.moveItem(at: source, to: target)
            }
        }
        let firstArchive = fileURL.appendingPathExtension("1")
        try? fileManager.removeItem(at: firstArchive)
        try? fileManager.moveItem(at: fileURL, to: firstArchive)
    }

    private func sanitize(_ text: String) -> String {
        let singleLine = text
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if singleLine.count <= 200 { return singleLine }
        return String(singleLine.prefix(200)) + "…"
    }
}
