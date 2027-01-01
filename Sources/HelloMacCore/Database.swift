import Darwin
import Foundation
import SQLite3

public enum SQLValue {
    case text(String)
    case int(Int)
    case null
    case blob(Data)
}

public struct SQLRow {
    fileprivate let statement: OpaquePointer

    public func text(_ index: Int32) -> String {
        guard let pointer = sqlite3_column_text(statement, index) else { return "" }
        return String(cString: pointer)
    }

    public func optionalText(_ index: Int32) -> String? {
        if sqlite3_column_type(statement, index) == SQLITE_NULL { return nil }
        return text(index)
    }

    public func int(_ index: Int32) -> Int {
        Int(sqlite3_column_int64(statement, index))
    }

    public func optionalInt(_ index: Int32) -> Int? {
        if sqlite3_column_type(statement, index) == SQLITE_NULL { return nil }
        return int(index)
    }

    public func optionalBlob(_ index: Int32) -> Data? {
        if sqlite3_column_type(statement, index) == SQLITE_NULL { return nil }
        let count = Int(sqlite3_column_bytes(statement, index))
        guard count > 0, let bytes = sqlite3_column_blob(statement, index) else { return Data() }
        return Data(bytes: bytes, count: count)
    }
}

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// SQLite3 轻量封装，集中处理参数绑定、语句释放、事务与错误码
public final class SQLiteConnection {
    private var db: OpaquePointer?

    public init(url: URL, readOnly: Bool = false) throws {
        var handle: OpaquePointer?
        let flags = readOnly
            ? SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_URI
            : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let databasePath = readOnly ? "\(url.absoluteString)?immutable=1" : url.path
        let result = sqlite3_open_v2(databasePath, &handle, flags, nil)
        guard result == SQLITE_OK, let handle else {
            if let handle { sqlite3_close(handle) }
            throw HelloError("无法打开本地数据，请稍后重试。")
        }
        db = handle
        sqlite3_busy_timeout(handle, 5000)
        try execute("PRAGMA foreign_keys = ON;")
        if !readOnly {
            try execute("PRAGMA journal_mode = WAL;")
            try execute("PRAGMA synchronous = FULL;")
        }
    }

    deinit {
        if let db { sqlite3_close_v2(db) }
    }

    private func errorMessage() -> String {
        guard let db else { return "数据暂不可用" }
        return String(cString: sqlite3_errmsg(db))
    }

    private func recordRawError(action: String, message: String) {
        OperationLog.shared.record(module: "数据", action: action, error: message)
    }

    /// 执行多语句脚本（仅用于建表等不含参数的 DDL）
    public func execScript(_ sql: String) throws {
        guard let db else { throw HelloError("数据暂不可用") }
        var errorPointer: UnsafeMutablePointer<CChar>?
        let result = sqlite3_exec(db, sql, nil, nil, &errorPointer)
        guard result == SQLITE_OK else {
            let message = errorPointer.map { String(cString: $0) } ?? errorMessage()
            if let errorPointer { sqlite3_free(errorPointer) }
            recordRawError(action: "初始化数据", message: message)
            throw HelloError("数据初始化失败，请稍后重试")
        }
    }

    @discardableResult
    public func execute(_ sql: String, _ args: [SQLValue] = []) throws -> Int {
        guard let db else { throw HelloError("数据暂不可用") }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            recordRawError(action: "处理数据", message: errorMessage())
            throw HelloError("数据处理失败，请稍后重试")
        }
        defer { sqlite3_finalize(statement) }
        try bind(args, to: statement)
        let stepResult = sqlite3_step(statement)
        guard stepResult == SQLITE_DONE || stepResult == SQLITE_ROW else {
            recordRawError(action: "保存数据", message: errorMessage())
            throw HelloError("数据保存失败，请稍后重试")
        }
        return Int(sqlite3_changes(db))
    }

    public func query<T>(_ sql: String, _ args: [SQLValue] = [], map: (SQLRow) throws -> T) throws -> [T] {
        guard let db else { throw HelloError("数据暂不可用") }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            recordRawError(action: "读取数据", message: errorMessage())
            throw HelloError("数据读取失败，请稍后重试")
        }
        defer { sqlite3_finalize(statement) }
        try bind(args, to: statement)
        var rows: [T] = []
        while true {
            let stepResult = sqlite3_step(statement)
            if stepResult == SQLITE_ROW {
                rows.append(try map(SQLRow(statement: statement)))
            } else if stepResult == SQLITE_DONE {
                break
            } else {
                recordRawError(action: "读取数据", message: errorMessage())
                throw HelloError("数据读取失败，请稍后重试")
            }
        }
        return rows
    }

    private func bind(_ args: [SQLValue], to statement: OpaquePointer) throws {
        for (offset, value) in args.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case .text(let text):
                sqlite3_bind_text(statement, index, text, -1, sqliteTransient)
            case .int(let number):
                sqlite3_bind_int64(statement, index, Int64(number))
            case .null:
                sqlite3_bind_null(statement, index)
            case .blob(let data):
                if data.isEmpty {
                    sqlite3_bind_blob(statement, index, "", 0, sqliteTransient)
                } else {
                    data.withUnsafeBytes { pointer in
                        sqlite3_bind_blob(statement, index, pointer.baseAddress, Int32(data.count), sqliteTransient)
                    }
                }
            }
        }
    }

    public func transaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE;")
        do {
            let value = try body()
            try execute("COMMIT;")
            return value
        } catch {
            try? execute("ROLLBACK;")
            throw error
        }
    }

    public func userVersion() throws -> Int {
        try query("PRAGMA user_version;") { $0.int(0) }.first ?? 0
    }

    public func setUserVersion(_ version: Int) throws {
        try execute("PRAGMA user_version = \(version);")
    }

    /// 在线备份到独立文件（包含 WAL 中已提交的数据）
    public func backup(to destination: URL) throws {
        guard let db else { throw HelloError("数据暂不可用") }
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        var destinationDB: OpaquePointer?
        guard sqlite3_open_v2(destination.path, &destinationDB, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK,
              let destinationDB else {
            throw HelloError("无法创建备份文件")
        }
        defer { sqlite3_close(destinationDB) }
        guard let backup = sqlite3_backup_init(destinationDB, "main", db, "main") else {
            throw HelloError("无法创建备份文件")
        }
        let stepResult = sqlite3_backup_step(backup, -1)
        let finishResult = sqlite3_backup_finish(backup)
        guard stepResult == SQLITE_DONE && finishResult == SQLITE_OK else {
            throw HelloError("备份失败，请稍后重试")
        }
    }

    public func integrityCheck() throws -> Bool {
        let value = try query("PRAGMA integrity_check;") { $0.text(0) }.first ?? ""
        return value.lowercased() == "ok"
    }

    public func foreignKeyCheck() throws -> [String] {
        try query("PRAGMA foreign_key_check;") { row in
            "\(row.text(0)):#\(row.int(1))"
        }
    }
}

/// 应用数据库：单连接 + 专用串行队列
public final class Database {
    public let url: URL
    private let queue = DispatchQueue(label: "com.rickywuwu.hello.native.database")
    private var connection: SQLiteConnection?

    public init(url: URL) throws {
        self.url = url
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !fileManager.fileExists(atPath: url.path),
           let backup = Self.latestPreRestoreBackup(for: url) {
            Self.removeDatabaseSidecars(for: url, fileManager: fileManager)
            try fileManager.copyItem(at: backup, to: url)
        }
        let connection = try SQLiteConnection(url: url)
        try connection.migrate()
        self.connection = connection
    }

    private static let preRestorePrefix = "Hello.pre-restore-"

    private static func latestPreRestoreBackup(for url: URL) -> URL? {
        let directory = url.deletingLastPathComponent()
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []
        return files
            .filter { $0.lastPathComponent.hasPrefix(preRestorePrefix) && $0.pathExtension == "sqlite3" }
            .sorted { lhs, rhs in
                let left = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let right = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                if left != right { return left > right }
                return lhs.lastPathComponent > rhs.lastPathComponent
            }
            .first
    }

    private static func removeDatabaseSidecars(for url: URL, fileManager: FileManager) {
        for suffix in ["-wal", "-shm"] {
            let path = url.path + suffix
            if fileManager.fileExists(atPath: path) {
                try? fileManager.removeItem(atPath: path)
            }
        }
    }

    private static func atomicReplace(mainURL: URL, with stagedURL: URL) throws {
        let result = stagedURL.path.withCString { stagedPath in
            mainURL.path.withCString { mainPath in
                rename(stagedPath, mainPath)
            }
        }
        guard result == 0 else {
            throw HelloError("恢复失败，无法替换数据文件")
        }
    }

    public func async<T>(_ body: @escaping (SQLiteConnection) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                guard let connection = self.connection else {
                    continuation.resume(throwing: HelloError("数据暂不可用"))
                    return
                }
                do {
                    continuation.resume(returning: try body(connection))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    public func sync<T>(_ body: (SQLiteConnection) throws -> T) throws -> T {
        try queue.sync {
            guard let connection else { throw HelloError("数据暂不可用") }
            return try body(connection)
        }
    }

    /// 用恢复快照替换当前数据库文件（同目录原子替换，失败时回滚原库）
    public func replaceDatabase(with source: URL) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                let fileManager = FileManager.default
                let restoreID = UUID().uuidString.lowercased()
                let directory = self.url.deletingLastPathComponent()
                let backupURL = directory.appendingPathComponent("Hello.pre-restore-\(restoreID).sqlite3")
                let stagingURL = directory.appendingPathComponent("Hello.restore-\(restoreID).sqlite3")
                var hadOriginal = false
                var mainReplaced = false
                do {
                    if let connection = self.connection {
                        _ = try? connection.integrityCheck()
                        try? connection.execute("PRAGMA wal_checkpoint(TRUNCATE);")
                        self.connection = nil
                    }
                    if fileManager.fileExists(atPath: self.url.path) {
                        hadOriginal = true
                        try fileManager.copyItem(at: self.url, to: backupURL)
                    }
                    if fileManager.fileExists(atPath: stagingURL.path) {
                        try fileManager.removeItem(at: stagingURL)
                    }
                    try fileManager.copyItem(at: source, to: stagingURL)

                    do {
                        let validatedConnection = try SQLiteConnection(url: stagingURL)
                        guard try validatedConnection.integrityCheck() else {
                            throw HelloError("恢复失败，备份文件不完整")
                        }
                        guard try validatedConnection.userVersion() <= Database.currentVersion else {
                            throw HelloError("备份来自更高版本，无法恢复")
                        }
                        try validatedConnection.migrate()
                        _ = try? validatedConnection.execute("PRAGMA wal_checkpoint(TRUNCATE);")
                    } catch {
                        throw HelloError("恢复阶段校验失败：\(error.localizedDescription)")
                    }
                    Self.removeDatabaseSidecars(for: stagingURL, fileManager: fileManager)
                    // 保留正式主库直到原子 rename 覆盖，避免删除与移动之间出现无主库窗口。
                    Self.removeDatabaseSidecars(for: self.url, fileManager: fileManager)
                    try Self.atomicReplace(mainURL: self.url, with: stagingURL)
                    mainReplaced = true
                    let replacement = try SQLiteConnection(url: self.url)
                    do {
                        guard try replacement.integrityCheck() else {
                            throw HelloError("恢复失败，替换后的数据库校验未通过")
                        }
                    } catch {
                        throw HelloError("恢复后校验失败：\(error.localizedDescription)")
                    }
                    self.connection = replacement
                    continuation.resume()
                } catch {
                    if fileManager.fileExists(atPath: stagingURL.path) {
                        try? fileManager.removeItem(at: stagingURL)
                    }
                    Self.removeDatabaseSidecars(for: stagingURL, fileManager: fileManager)
                    if mainReplaced {
                        Self.removeDatabaseSidecars(for: self.url, fileManager: fileManager)
                        if hadOriginal, fileManager.fileExists(atPath: backupURL.path) {
                            let rollbackURL = directory.appendingPathComponent("Hello.rollback-\(restoreID).sqlite3")
                            try? fileManager.removeItem(at: rollbackURL)
                            if (try? fileManager.copyItem(at: backupURL, to: rollbackURL)) != nil {
                                _ = try? Self.atomicReplace(mainURL: self.url, with: rollbackURL)
                                try? fileManager.removeItem(at: rollbackURL)
                            }
                        } else {
                            try? fileManager.removeItem(atPath: self.url.path)
                        }
                    }
                    if let recovered = try? SQLiteConnection(url: self.url) {
                        try? recovered.migrate()
                        self.connection = recovered
                    } else {
                        self.connection = nil
                    }
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    public static let currentVersion = 5
}

extension SQLiteConnection {
    public func migrate() throws {
        let version = try userVersion()
        if version > Database.currentVersion {
            throw HelloError("当前数据版本过高，无法打开。")
        }
        if version == 0 {
            try transaction {
                try execScript("""
                CREATE TABLE IF NOT EXISTS logs (
                    date TEXT PRIMARY KEY,
                    content TEXT NOT NULL DEFAULT '',
                    html TEXT NOT NULL DEFAULT '',
                    revision INTEGER NOT NULL DEFAULT 1,
                    updated_at TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS folders (
                    id TEXT PRIMARY KEY,
                    name TEXT NOT NULL UNIQUE COLLATE NOCASE,
                    sort_order INTEGER NOT NULL DEFAULT 0,
                    created_at TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS tags (
                    id TEXT PRIMARY KEY,
                    name TEXT NOT NULL UNIQUE COLLATE NOCASE,
                    created_at TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS notes (
                    id TEXT PRIMARY KEY,
                    title TEXT NOT NULL DEFAULT '',
                    folder_id TEXT REFERENCES folders(id) ON DELETE SET NULL,
                    summary TEXT NOT NULL DEFAULT '',
                    revision INTEGER NOT NULL DEFAULT 1,
                    created_at TEXT NOT NULL,
                    updated_at TEXT NOT NULL
                );
                CREATE INDEX IF NOT EXISTS idx_notes_updated_at ON notes(updated_at DESC);
                CREATE INDEX IF NOT EXISTS idx_notes_folder_id ON notes(folder_id);
                CREATE TABLE IF NOT EXISTS note_bodies (
                    note_id TEXT PRIMARY KEY REFERENCES notes(id) ON DELETE CASCADE,
                    html TEXT NOT NULL DEFAULT ''
                );
                CREATE TABLE IF NOT EXISTS note_tags (
                    note_id TEXT NOT NULL REFERENCES notes(id) ON DELETE CASCADE,
                    tag_id TEXT NOT NULL REFERENCES tags(id) ON DELETE CASCADE,
                    PRIMARY KEY (note_id, tag_id)
                );
                CREATE TABLE IF NOT EXISTS note_assets (
                    id TEXT PRIMARY KEY,
                    note_id TEXT REFERENCES notes(id) ON DELETE CASCADE,
                    name TEXT NOT NULL DEFAULT '',
                    mime TEXT NOT NULL DEFAULT 'application/octet-stream',
                    byte_size INTEGER NOT NULL DEFAULT 0,
                    blob BLOB NOT NULL,
                    created_at TEXT NOT NULL
                );
                CREATE INDEX IF NOT EXISTS idx_note_assets_note_id ON note_assets(note_id);
                CREATE TABLE IF NOT EXISTS note_search (
                    note_id TEXT PRIMARY KEY REFERENCES notes(id) ON DELETE CASCADE,
                    title TEXT NOT NULL DEFAULT '',
                    body_text TEXT NOT NULL DEFAULT '',
                    tags_text TEXT NOT NULL DEFAULT '',
                    updated_at TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS todos (
                    id TEXT PRIMARY KEY,
                    title TEXT NOT NULL,
                    notes TEXT NOT NULL DEFAULT '',
                    priority TEXT NOT NULL DEFAULT 'medium',
                    importance TEXT NOT NULL DEFAULT 'normal',
                    due_date TEXT,
                    due_minutes INTEGER,
                    reminder_minutes INTEGER,
                    repeat_rule TEXT NOT NULL DEFAULT 'none',
                    repeat_until TEXT,
                    repeat_version INTEGER NOT NULL DEFAULT 1,
                    series_id TEXT,
                    completed INTEGER NOT NULL DEFAULT 0,
                    completed_at TEXT,
                    created_at TEXT NOT NULL,
                    updated_at TEXT NOT NULL
                );
                CREATE INDEX IF NOT EXISTS idx_todos_due_date ON todos(due_date);
                CREATE TABLE IF NOT EXISTS todo_completions (
                    todo_id TEXT NOT NULL REFERENCES todos(id) ON DELETE CASCADE,
                    occurrence_date TEXT NOT NULL,
                    completed_at TEXT NOT NULL,
                    PRIMARY KEY (todo_id, occurrence_date)
                );
                CREATE TABLE IF NOT EXISTS calendar_events (
                    id TEXT PRIMARY KEY,
                    title TEXT NOT NULL,
                    notes TEXT NOT NULL DEFAULT '',
                    start_date TEXT NOT NULL,
                    start_minutes INTEGER,
                    end_date TEXT NOT NULL,
                    end_minutes INTEGER,
                    all_day INTEGER NOT NULL DEFAULT 1,
                    reminder_minutes INTEGER,
                    repeat_rule TEXT NOT NULL DEFAULT 'none',
                    repeat_until TEXT,
                    repeat_version INTEGER NOT NULL DEFAULT 1,
                    series_id TEXT,
                    created_at TEXT NOT NULL,
                    updated_at TEXT NOT NULL
                );
                CREATE INDEX IF NOT EXISTS idx_events_start_date ON calendar_events(start_date);
                CREATE TABLE IF NOT EXISTS reminder_receipts (
                    item_type TEXT NOT NULL,
                    item_id TEXT NOT NULL,
                    rule_version INTEGER NOT NULL,
                    occurrence_key TEXT NOT NULL,
                    reminder_at TEXT NOT NULL,
                    fired_at TEXT NOT NULL,
                    PRIMARY KEY (item_type, item_id, rule_version, occurrence_key, reminder_at)
                );
                CREATE TABLE IF NOT EXISTS quick_links (
                    id TEXT PRIMARY KEY,
                    name TEXT NOT NULL,
                    url TEXT NOT NULL,
                    group_name TEXT NOT NULL DEFAULT '',
                    sort_order INTEGER NOT NULL DEFAULT 0,
                    last_opened_at TEXT,
                    created_at TEXT NOT NULL,
                    updated_at TEXT NOT NULL,
                    enabled INTEGER NOT NULL DEFAULT 1,
                    is_general_search INTEGER NOT NULL DEFAULT 0,
                    open_multiple INTEGER NOT NULL DEFAULT 0,
                    open_app_bundle_id TEXT NOT NULL DEFAULT '',
                    icon_color TEXT NOT NULL DEFAULT '',
                    icon_data BLOB
                );
                CREATE INDEX IF NOT EXISTS idx_quick_links_sort ON quick_links(group_name, sort_order);
                CREATE TABLE IF NOT EXISTS settings (
                    key TEXT PRIMARY KEY,
                    value TEXT NOT NULL
                );
                """)
                let now = DateHelper.nowISO()
                try execute("INSERT OR IGNORE INTO settings(key, value) VALUES (?, ?);", [.text("theme"), .text("system")])
                try execute("INSERT OR IGNORE INTO settings(key, value) VALUES (?, ?);", [.text("displayName"), .text("")])
                try execute("INSERT OR IGNORE INTO settings(key, value) VALUES (?, ?);", [.text("quickLinkHotkey"), .text("double-option")])
                try execute("INSERT OR IGNORE INTO settings(key, value) VALUES (?, ?);", [.text("backupDirectory"), .text(defaultBackupDirectory())])
                try execute("INSERT OR IGNORE INTO settings(key, value) VALUES (?, ?);", [.text("createdAt"), .text(now)])
                try setUserVersion(Database.currentVersion)
            }
        } else {
            if version < 2 {
                // v2：网页快开支持启用/停用与分类启动
                try transaction {
                    try execute("ALTER TABLE quick_links ADD COLUMN enabled INTEGER NOT NULL DEFAULT 1;")
                    try setUserVersion(2)
                }
            }
            if version < 3 {
                // v3：网页快开支持通用搜索、{query} 模板打开方式、多网页同时打开与自定义图标颜色
                try transaction {
                    try execute("ALTER TABLE quick_links ADD COLUMN is_general_search INTEGER NOT NULL DEFAULT 0;")
                    try execute("ALTER TABLE quick_links ADD COLUMN open_multiple INTEGER NOT NULL DEFAULT 0;")
                    try execute("ALTER TABLE quick_links ADD COLUMN open_app_bundle_id TEXT NOT NULL DEFAULT '';")
                    try execute("ALTER TABLE quick_links ADD COLUMN icon_color TEXT NOT NULL DEFAULT '';")
                    try setUserVersion(3)
                }
            }
            if version < 4 {
                // v4：网页快开支持从网站获取并保存真实图标 BLOB
                try transaction {
                    try execute("ALTER TABLE quick_links ADD COLUMN icon_data BLOB;")
                    try setUserVersion(4)
                }
            }
            if version < 5 {
                // v5：工作日志支持轻量富文本格式，保留纯文本正文用于摘要与搜索
                try transaction {
                    let hasLogs = (try query("SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = 'logs';") { $0.int(0) }.first ?? 0) > 0
                    if hasLogs {
                        let columns = try query("PRAGMA table_info(logs);") { $0.text(1) }
                        if !columns.contains("html") {
                            try execute("ALTER TABLE logs ADD COLUMN html TEXT NOT NULL DEFAULT '';")
                        }
                    }
                    try setUserVersion(5)
                }
            }
        }
    }
}

public func defaultBackupDirectory() -> String {
    FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Downloads", isDirectory: true)
        .appendingPathComponent("hello_backup", isDirectory: true)
        .path
}
