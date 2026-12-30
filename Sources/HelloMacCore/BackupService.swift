import Foundation

public struct BackupManifest: Codable, Equatable, Sendable {
    public let app: String
    public let version: String
    public let schemaVersion: Int
    public let createdAt: String
    public let logs: Int
    public let notes: Int
    public let todos: Int
    public let events: Int
    public let quickLinks: Int
    public let assets: Int

    public init(
        app: String = "hello-mac",
        version: String = "0.1.0",
        schemaVersion: Int = Database.currentVersion,
        createdAt: String = DateHelper.nowISO(),
        logs: Int,
        notes: Int,
        todos: Int,
        events: Int,
        quickLinks: Int,
        assets: Int
    ) {
        self.app = app
        self.version = version
        self.schemaVersion = schemaVersion
        self.createdAt = createdAt
        self.logs = logs
        self.notes = notes
        self.todos = todos
        self.events = events
        self.quickLinks = quickLinks
        self.assets = assets
    }
}

public enum BackupServiceError: LocalizedError {
    case invalidBackup(String)
    public var errorDescription: String? {
        switch self {
        case .invalidBackup(let message): return message
        }
    }
}

/// 完整 SQLite 快照导出与恢复校验
public enum BackupService {
    /// 备份快照文件名：使用应用专有扩展名，避免直接暴露为 .sqlite3
    public static let snapshotFilename = "Hello.hellobackup"
    /// 兼容旧版本导出的明文数据库扩展名
    public static let legacySnapshotFilename = "Hello.sqlite3"

    /// 导出到 `<root>/hello-backup-<timestamp>/`，包含独立快照与 manifest.json
    public static func exportSnapshot(repository: Repository, to root: URL) async throws -> URL {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let folder = root.appendingPathComponent("hello-backup-\(formatter.string(from: Date()))", isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let snapshotURL = folder.appendingPathComponent(snapshotFilename)
        try await repository.database.async { db in
            try db.backup(to: snapshotURL)
        }
        let counts = try await repository.dataCounts()
        let manifest = BackupManifest(
            logs: counts["logs"] ?? 0,
            notes: counts["notes"] ?? 0,
            todos: counts["todos"] ?? 0,
            events: counts["events"] ?? 0,
            quickLinks: counts["quickLinks"] ?? 0,
            assets: counts["assets"] ?? 0
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(manifest).write(to: folder.appendingPathComponent("manifest.json"))
        return folder
    }

    /// 校验备份目录（支持新版 Hello.hellobackup 与旧版 Hello.sqlite3），返回 manifest 与快照文件 URL
    public static func validateBackupFolder(_ folder: URL) throws -> (manifest: BackupManifest, snapshotURL: URL) {
        let fileManager = FileManager.default
        let currentSnapshotURL = folder.appendingPathComponent(snapshotFilename)
        let legacySnapshotURL = folder.appendingPathComponent(legacySnapshotFilename)
        let snapshotURL: URL
        if fileManager.fileExists(atPath: currentSnapshotURL.path) {
            snapshotURL = currentSnapshotURL
        } else if fileManager.fileExists(atPath: legacySnapshotURL.path) {
            snapshotURL = legacySnapshotURL
        } else {
            throw BackupServiceError.invalidBackup("备份目录中缺少 \(snapshotFilename)")
        }
        let manifestURL = folder.appendingPathComponent("manifest.json")
        let manifest: BackupManifest
        if fileManager.fileExists(atPath: manifestURL.path) {
            do {
                manifest = try JSONDecoder().decode(BackupManifest.self, from: Data(contentsOf: manifestURL))
            } catch {
                throw BackupServiceError.invalidBackup("manifest.json 格式不正确")
            }
            guard manifest.app == "hello-mac" else {
                throw BackupServiceError.invalidBackup("这不是 Hello Mac 的备份")
            }
            guard manifest.schemaVersion <= Database.currentVersion else {
                throw BackupServiceError.invalidBackup("备份版本高于当前应用")
            }
        } else {
            manifest = BackupManifest(logs: 0, notes: 0, todos: 0, events: 0, quickLinks: 0, assets: 0)
        }
        let connection = try SQLiteConnection(url: snapshotURL)
        guard try connection.integrityCheck() else {
            throw BackupServiceError.invalidBackup("备份数据库完整性校验失败")
        }
        guard try connection.userVersion() > 0, try connection.userVersion() <= Database.currentVersion else {
            throw BackupServiceError.invalidBackup("备份数据库版本不受支持")
        }
        let foreignKeyIssues = try connection.foreignKeyCheck()
        guard foreignKeyIssues.isEmpty else {
            throw BackupServiceError.invalidBackup("备份数据库外键校验失败")
        }
        return (manifest, snapshotURL)
    }

    /// 恢复备份：暂停写入、校验并通过 `replaceDatabase` 原子替换
    public static func restoreBackup(repository: Repository, from folder: URL) async throws -> BackupManifest {
        let validated = try validateBackupFolder(folder)
        try await repository.database.replaceDatabase(with: validated.snapshotURL)
        return validated.manifest
    }
}
