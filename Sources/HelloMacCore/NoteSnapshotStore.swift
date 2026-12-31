import Foundation

/// 笔记编辑器 Slate 节点快照的本地持久化缓存。
///
/// 快照只是可重建的性能缓存，不是正文数据。除了 revision，还保存正文的稳定指纹，
/// 避免恢复备份后复用了“同 ID、同 revision、不同正文”的旧快照。
public actor NoteSnapshotStore {
    public static let shared = NoteSnapshotStore()

    private let fileManager = FileManager.default
    private let directoryURL: URL
    private let maxSnapshotBytes = 1_500_000
    private let maxTotalSnapshotBytes = 128 * 1024 * 1024

    public init(directoryURL: URL? = nil) {
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            self.directoryURL = Repository.defaultDatabaseURL()
                .deletingLastPathComponent()
                .appendingPathComponent("note_snapshots", isDirectory: true)
        }
    }

    public func load(noteId: String, revision: Int, fingerprint: String) -> String? {
        guard !noteId.isEmpty, revision > 0, !fingerprint.isEmpty else { return nil }
        let url = fileURL(for: noteId)
        guard let data = try? Data(contentsOf: url),
              let content = String(data: data, encoding: .utf8),
              content.hasPrefix("v2\n") else { return nil }
        let fields = content.split(separator: "\n", maxSplits: 3, omittingEmptySubsequences: false)
        guard fields.count == 4,
              let savedRevision = Int(fields[1]),
              savedRevision == revision,
              fields[2] == Substring(fingerprint) else { return nil }
        let snapshot = String(fields[3])
        if !snapshot.isEmpty {
            touch(url)
        }
        return snapshot.isEmpty ? nil : snapshot
    }

    public func save(noteId: String, revision: Int, fingerprint: String, snapshot: String) {
        guard !noteId.isEmpty, revision > 0, !snapshot.isEmpty,
              !fingerprint.isEmpty,
              snapshot.utf8.count <= maxSnapshotBytes else { return }
        do {
            try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            let content = "v2\n\(revision)\n\(fingerprint)\n\(snapshot)"
            try content.write(to: fileURL(for: noteId), atomically: true, encoding: .utf8)
            try trimIfNeeded()
        } catch {
            OperationLog.shared.record(module: "笔记", action: "缓存节点快照", error: error.localizedDescription, detail: "note=\(noteId.prefix(8))")
        }
    }

    public func remove(noteId: String) {
        guard !noteId.isEmpty else { return }
        try? fileManager.removeItem(at: fileURL(for: noteId))
    }

    public func removeAll() {
        try? fileManager.removeItem(at: directoryURL)
    }

    /// 与正文内容绑定的稳定指纹。不能使用 String.hashValue，因为它会随进程变化。
    public static func fingerprint(_ text: String) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return String(hash, radix: 16)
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
        for url in files where url.pathExtension == "snapshot" {
            let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = values.fileSize ?? 0
            total += size
            entries.append((url, size, values.contentModificationDate ?? .distantPast))
        }
        guard total > maxTotalSnapshotBytes else { return }
        for entry in entries.sorted(by: { $0.modified < $1.modified }) {
            guard total > maxTotalSnapshotBytes else { break }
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
        return directoryURL.appendingPathComponent(String(safe) + ".snapshot")
    }
}
