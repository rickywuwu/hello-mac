import Foundation

/// 编辑过程中的轻量草稿。
///
/// 草稿只用于异常退出恢复，不替代 SQLite 正文，也不参与 Markdown 导出。
/// 它以 noteID + 数据库 revision + 正文指纹绑定，避免旧草稿覆盖已经恢复或更新的数据。
public struct NoteDraft: Codable, Equatable, Sendable {
    public let noteId: String
    public let sessionId: String
    public let revision: Int
    public let seq: Int
    public let baseFingerprint: String
    public let snapshot: String
    public let savedAt: Date

    public init(
        noteId: String,
        sessionId: String,
        revision: Int,
        seq: Int,
        baseFingerprint: String,
        snapshot: String,
        savedAt: Date = Date()
    ) {
        self.noteId = noteId
        self.sessionId = sessionId
        self.revision = revision
        self.seq = seq
        self.baseFingerprint = baseFingerprint
        self.snapshot = snapshot
        self.savedAt = savedAt
    }
}

/// 本地编辑草稿存储。
///
/// 使用独立目录和原子写入，避免把高频编辑写入主数据库；草稿不是备份，
/// 成功写入主正文后应立即清理。
public actor NoteDraftStore {
    public static let shared = NoteDraftStore()

    private let fileManager = FileManager.default
    private let directoryURL: URL
    private let maxDraftBytes = 4 * 1024 * 1024
    private let maxTotalDraftBytes = 64 * 1024 * 1024

    public init(directoryURL: URL? = nil) {
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            self.directoryURL = Repository.defaultDatabaseURL()
                .deletingLastPathComponent()
                .appendingPathComponent("note_drafts", isDirectory: true)
        }
    }

    public func load(noteId: String, revision: Int, baseFingerprint: String) -> NoteDraft? {
        guard !noteId.isEmpty, revision > 0, !baseFingerprint.isEmpty else { return nil }
        let url = fileURL(for: noteId)
        guard let data = try? Data(contentsOf: url),
              let draft = try? JSONDecoder().decode(NoteDraft.self, from: data),
              draft.noteId == noteId,
              draft.revision == revision,
              draft.baseFingerprint == baseFingerprint,
              !draft.snapshot.isEmpty else {
            return nil
        }
        touch(url)
        return draft
    }

    public func save(
        noteId: String,
        sessionId: String,
        revision: Int,
        seq: Int,
        baseFingerprint: String,
        snapshot: String
    ) {
        guard !noteId.isEmpty,
              !sessionId.isEmpty,
              revision > 0,
              seq > 0,
              !baseFingerprint.isEmpty,
              !snapshot.isEmpty else { return }

        let draft = NoteDraft(
            noteId: noteId,
            sessionId: sessionId,
            revision: revision,
            seq: seq,
            baseFingerprint: baseFingerprint,
            snapshot: snapshot
        )
        do {
            let data = try JSONEncoder().encode(draft)
            guard data.count <= maxDraftBytes else {
                OperationLog.shared.record(module: "笔记", action: "保存编辑草稿", error: "草稿超过大小限制", detail: "note=\(noteId.prefix(8))")
                return
            }
            try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            try data.write(to: fileURL(for: noteId), options: [.atomic])
            try trimIfNeeded()
        } catch {
            OperationLog.shared.record(module: "笔记", action: "保存编辑草稿", error: error.localizedDescription, detail: "note=\(noteId.prefix(8))")
        }
    }

    public func remove(noteId: String) {
        guard !noteId.isEmpty else { return }
        try? fileManager.removeItem(at: fileURL(for: noteId))
    }

    /// 只清理已经被主正文确认保存的草稿版本。
    /// 如果保存旧版本期间用户又产生了更新草稿，必须保留更新草稿。
    public func remove(noteId: String, throughSeq: Int) {
        guard !noteId.isEmpty, throughSeq > 0 else { return }
        let url = fileURL(for: noteId)
        guard let data = try? Data(contentsOf: url),
              let draft = try? JSONDecoder().decode(NoteDraft.self, from: data) else {
            return
        }
        if draft.seq <= throughSeq {
            try? fileManager.removeItem(at: url)
        }
    }

    public func removeAll() {
        try? fileManager.removeItem(at: directoryURL)
    }

    private func touch(_ url: URL) {
        try? fileManager.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
    }

    private func trimIfNeeded() throws {
        guard let files = try? fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        var entries: [(url: URL, size: Int, modified: Date)] = []
        var total = 0
        for url in files where url.pathExtension == "draft" {
            let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = values.fileSize ?? 0
            total += size
            entries.append((url, size, values.contentModificationDate ?? .distantPast))
        }
        guard total > maxTotalDraftBytes else { return }
        for entry in entries.sorted(by: { $0.modified < $1.modified }) {
            guard total > maxTotalDraftBytes else { break }
            try? fileManager.removeItem(at: entry.url)
            total -= entry.size
        }
    }

    private func fileURL(for noteId: String) -> URL {
        let safe = noteId.map { character -> Character in
            if character.isLetter || character.isNumber || character == "-" || character == "_" {
                return character
            }
            return "_"
        }
        return directoryURL.appendingPathComponent(String(safe) + ".draft")
    }
}
