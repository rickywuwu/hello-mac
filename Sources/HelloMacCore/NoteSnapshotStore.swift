import Foundation

/// 笔记编辑器 Slate 节点快照的本地持久化缓存：按笔记 ID 保存一份带 revision 的快照，重启后仍可快速恢复
public actor NoteSnapshotStore {
    public static let shared = NoteSnapshotStore()

    private let fileManager = FileManager.default
    private let directoryURL: URL
    private let maxSnapshotBytes = 1_500_000

    public init(directoryURL: URL? = nil) {
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            self.directoryURL = Repository.defaultDatabaseURL()
                .deletingLastPathComponent()
                .appendingPathComponent("note_snapshots", isDirectory: true)
        }
    }

    public func load(noteId: String, revision: Int) -> String? {
        guard !noteId.isEmpty, revision > 0 else { return nil }
        let url = fileURL(for: noteId)
        guard let data = try? Data(contentsOf: url),
              let content = String(data: data, encoding: .utf8),
              content.hasPrefix("v1\n") else { return nil }
        let body = content.dropFirst(3)
        guard let newline = body.firstIndex(of: "\n"),
              let savedRevision = Int(body[..<newline]),
              savedRevision == revision else { return nil }
        let snapshot = String(body[body.index(after: newline)...])
        return snapshot.isEmpty ? nil : snapshot
    }

    public func save(noteId: String, revision: Int, snapshot: String) {
        guard !noteId.isEmpty, revision > 0, !snapshot.isEmpty,
              snapshot.utf8.count <= maxSnapshotBytes else { return }
        do {
            try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            let content = "v1\n\(revision)\n\(snapshot)"
            try content.write(to: fileURL(for: noteId), atomically: true, encoding: .utf8)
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
