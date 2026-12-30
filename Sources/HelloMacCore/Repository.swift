import Foundation

public enum FolderFilter: Sendable, Equatable {
    case all
    case uncategorized
    case folder(String)
}

/// 业务数据访问层：所有 SQL 集中在此，视图不直接访问数据库
public final class Repository: @unchecked Sendable {
    public let database: Database

    public init(database: Database) {
        self.database = database
    }

    public static func defaultDatabaseURL() -> URL {
        // 便于开发验证：HELLO_DB_PATH 可指定独立测试数据库，避免改动日常数据
        if let custom = ProcessInfo.processInfo.environment["HELLO_DB_PATH"], !custom.isEmpty {
            return URL(fileURLWithPath: custom)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base
            .appendingPathComponent("com.rickywuwu.hello.native", isDirectory: true)
            .appendingPathComponent("Hello.sqlite3")
    }

    // MARK: - 设置

    public func allSettings() async throws -> [String: String] {
        try await database.async { db in
            var result: [String: String] = [:]
            for row in try db.query("SELECT key, value FROM settings;", map: { ($0.text(0), $0.text(1)) }) {
                result[row.0] = row.1
            }
            return result
        }
    }

    public func setting(_ key: String, fallback: String = "") async throws -> String {
        try await database.async { db in
            try db.query("SELECT value FROM settings WHERE key = ?;", [.text(key)]) { $0.text(0) }.first ?? fallback
        }
    }

    public func setSetting(_ key: String, value: String) async throws {
        try await database.async { db in
            try db.execute("INSERT INTO settings(key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value;", [.text(key), .text(value)])
        }
    }

    // MARK: - 工作日志

    public func listLogs() async throws -> [LogRecord] {
        try await database.async { db in
            try db.query("SELECT date, content, html, revision, updated_at FROM logs ORDER BY date DESC;") { row in
                LogRecord(date: row.text(0), content: row.text(1), html: row.text(2), revision: row.int(3), updatedAt: row.text(4))
            }
        }
    }

    /// 轻量读取日志列表（不加载富文本 html），用于应用常驻缓存，按需打开或导出时再读取完整内容
    public func listLogSummaries() async throws -> [LogRecord] {
        try await database.async { db in
            try db.query("SELECT date, content, revision, updated_at FROM logs ORDER BY date DESC;") { row in
                LogRecord(date: row.text(0), content: row.text(1), html: "", revision: row.int(2), updatedAt: row.text(3))
            }
        }
    }

    public func log(date: String) async throws -> LogRecord? {
        try await database.async { db in
            try db.query("SELECT date, content, html, revision, updated_at FROM logs WHERE date = ?;", [.text(date)]) { row in
                LogRecord(date: row.text(0), content: row.text(1), html: row.text(2), revision: row.int(3), updatedAt: row.text(4))
            }.first
        }
    }

    public func saveLog(date: String, content: String, html: String = "", expectedRevision: Int? = nil) async throws -> LogRecord {
        try await database.async { db in
            try db.transaction {
                let existing = try db.query("SELECT revision FROM logs WHERE date = ?;", [.text(date)]) { $0.int(0) }.first
                if let expectedRevision, let existing, existing != expectedRevision {
                    throw SaveConflictError(currentRevision: existing)
                }
                let now = DateHelper.nowISO()
                if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    try db.execute("DELETE FROM logs WHERE date = ?;", [.text(date)])
                    return LogRecord(date: date, content: "", revision: 0, updatedAt: now)
                }
                let nextRevision = (existing ?? 0) + 1
                try db.execute("""
                INSERT INTO logs(date, content, html, revision, updated_at) VALUES (?, ?, ?, ?, ?)
                ON CONFLICT(date) DO UPDATE SET content = excluded.content, html = excluded.html, revision = excluded.revision, updated_at = excluded.updated_at;
                """, [.text(date), .text(content), .text(html), .int(nextRevision), .text(now)])
                return LogRecord(date: date, content: content, html: html, revision: nextRevision, updatedAt: now)
            }
        }
    }

    // MARK: - 目录与标签

    public func listFolders() async throws -> [Folder] {
        try await database.async { db in
            try db.query("SELECT id, name, sort_order, created_at FROM folders ORDER BY sort_order, name COLLATE NOCASE;") { row in
                Folder(id: row.text(0), name: row.text(1), sortOrder: row.int(2), createdAt: row.text(3))
            }
        }
    }

    public func createFolder(name: String) async throws -> Folder {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw HelloError("目录名称不能为空") }
        guard trimmed.count <= 30 else { throw HelloError("目录名称不能超过 30 个字符") }
        return try await database.async { db in
            let duplicate = try db.query("SELECT id FROM folders WHERE name = ? COLLATE NOCASE;", [.text(trimmed)]) { $0.text(0) }.first
            if duplicate != nil { throw HelloError("同名目录已存在") }
            let order = try db.query("SELECT COALESCE(MAX(sort_order), 0) + 1 FROM folders;") { $0.int(0) }.first ?? 1
            let folder = Folder(id: UUID().uuidString.lowercased(), name: trimmed, sortOrder: order, createdAt: DateHelper.nowISO())
            try db.execute("INSERT INTO folders(id, name, sort_order, created_at) VALUES (?, ?, ?, ?);", [.text(folder.id), .text(folder.name), .int(folder.sortOrder), .text(folder.createdAt)])
            return folder
        }
    }

    public func deleteFolder(id: String) async throws {
        try await database.async { db in
            try db.transaction {
                try db.execute("UPDATE notes SET folder_id = NULL WHERE folder_id = ?;", [.text(id)])
                try db.execute("DELETE FROM folders WHERE id = ?;", [.text(id)])
            }
        }
    }

    public func listTags() async throws -> [NoteTag] {
        try await database.async { db in
            try db.query("SELECT id, name, created_at FROM tags ORDER BY name COLLATE NOCASE;") { row in
                NoteTag(id: row.text(0), name: row.text(1), createdAt: row.text(2))
            }
        }
    }

    public func createTag(name: String) async throws -> NoteTag {
        let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "#")))
        guard !trimmed.isEmpty else { throw HelloError("标签名称不能为空") }
        guard trimmed.count <= 30 else { throw HelloError("标签名称不能超过 30 个字符") }
        return try await database.async { db in
            let duplicate = try db.query("SELECT id, name, created_at FROM tags WHERE name = ? COLLATE NOCASE;", [.text(trimmed)]) { row in
                NoteTag(id: row.text(0), name: row.text(1), createdAt: row.text(2))
            }.first
            if let duplicate { return duplicate }
            let tag = NoteTag(id: UUID().uuidString.lowercased(), name: trimmed, createdAt: DateHelper.nowISO())
            try db.execute("INSERT INTO tags(id, name, created_at) VALUES (?, ?, ?);", [.text(tag.id), .text(tag.name), .text(tag.createdAt)])
            return tag
        }
    }

    public func deleteTag(id: String) async throws {
        try await database.async { db in
            try db.execute("DELETE FROM tags WHERE id = ?;", [.text(id)])
        }
    }

    // MARK: - 工作笔记

    private func tagsByNoteIDs(_ db: SQLiteConnection, noteIDs: [String]) throws -> [String: [NoteTag]] {
        guard !noteIDs.isEmpty else { return [:] }
        let placeholders = Array(repeating: "?", count: noteIDs.count).joined(separator: ",")
        let args = noteIDs.map { SQLValue.text($0) }
        var map: [String: [NoteTag]] = [:]
        let rows = try db.query("""
        SELECT nt.note_id, t.id, t.name, t.created_at
        FROM note_tags nt JOIN tags t ON t.id = nt.tag_id
        WHERE nt.note_id IN (\(placeholders))
        ORDER BY t.name COLLATE NOCASE;
        """, args) { row in
            (row.text(0), NoteTag(id: row.text(1), name: row.text(2), createdAt: row.text(3)))
        }
        for (noteID, tag) in rows {
            map[noteID, default: []].append(tag)
        }
        return map
    }

    private func tagsText(_ db: SQLiteConnection, tagIDs: [String]) throws -> String {
        guard !tagIDs.isEmpty else { return "" }
        let placeholders = Array(repeating: "?", count: tagIDs.count).joined(separator: ",")
        let names = try db.query("SELECT name FROM tags WHERE id IN (\(placeholders)) ORDER BY name;", tagIDs.map { .text($0) }) { $0.text(0) }
        return names.joined(separator: " ")
    }

    private func summaryWhere(query: String, filter: FolderFilter, tagId: String?) -> (clause: String, args: [SQLValue]) {
        var conditions: [String] = []
        var args: [SQLValue] = []
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let pattern = "%\(trimmed)%"
            conditions.append("(s.title LIKE ? OR s.body_text LIKE ? OR s.tags_text LIKE ?)")
            args.append(.text(pattern)); args.append(.text(pattern)); args.append(.text(pattern))
        }
        switch filter {
        case .all:
            break
        case .uncategorized:
            conditions.append("n.folder_id IS NULL")
        case .folder(let id):
            conditions.append("n.folder_id = ?")
            args.append(.text(id))
        }
        if let tagId {
            conditions.append("EXISTS (SELECT 1 FROM note_tags nt WHERE nt.note_id = n.id AND nt.tag_id = ?)")
            args.append(.text(tagId))
        }
        return (conditions.isEmpty ? "" : "WHERE " + conditions.joined(separator: " AND "), args)
    }

    public func countNotes(query: String = "", filter: FolderFilter = .all, tagId: String? = nil) async throws -> Int {
        try await database.async { db in
            let wherePart = self.summaryWhere(query: query, filter: filter, tagId: tagId)
            return try db.query("SELECT COUNT(*) FROM notes n JOIN note_search s ON s.note_id = n.id \(wherePart.clause);", wherePart.args) { $0.int(0) }.first ?? 0
        }
    }

    public func listNotes(query: String = "", filter: FolderFilter = .all, tagId: String? = nil, limit: Int = 120, offset: Int = 0) async throws -> [NoteSummary] {
        try await database.async { db in
            let wherePart = self.summaryWhere(query: query, filter: filter, tagId: tagId)
            var args = wherePart.args
            args.append(.int(limit))
            args.append(.int(offset))
            let rows = try db.query("""
            SELECT n.id, n.title, n.folder_id, n.summary, n.revision, n.created_at, n.updated_at
            FROM notes n JOIN note_search s ON s.note_id = n.id
            \(wherePart.clause)
            ORDER BY n.updated_at DESC
            LIMIT ? OFFSET ?;
            """, args) { row in
                NoteSummary(
                    id: row.text(0),
                    title: row.text(1),
                    folderId: row.optionalText(2),
                    tags: [],
                    summary: row.text(3),
                    revision: row.int(4),
                    createdAt: row.text(5),
                    updatedAt: row.text(6)
                )
            }
            let tags = try self.tagsByNoteIDs(db, noteIDs: rows.map(\.id))
            return rows.map { note in
                var copy = note
                copy.tags = tags[note.id] ?? []
                return copy
            }
        }
    }

    public func getNote(id: String) async throws -> NoteDetail? {
        try await database.async { db in
            let summary = try db.query("""
            SELECT n.id, n.title, n.folder_id, n.summary, n.revision, n.created_at, n.updated_at
            FROM notes n WHERE n.id = ?;
            """, [.text(id)]) { row in
                NoteSummary(
                    id: row.text(0),
                    title: row.text(1),
                    folderId: row.optionalText(2),
                    tags: [],
                    summary: row.text(3),
                    revision: row.int(4),
                    createdAt: row.text(5),
                    updatedAt: row.text(6)
                )
            }.first
            guard var found = summary else { return nil }
            found.tags = try self.tagsByNoteIDs(db, noteIDs: [id])[id] ?? []
            let html = try db.query("SELECT html FROM note_bodies WHERE note_id = ?;", [.text(id)]) { $0.text(0) }.first ?? ""
            return NoteDetail(summary: found, html: html)
        }
    }

    public func createNote(title: String = "", folderId: String? = nil, tagIds: [String] = [], html: String = "<p><br></p>") async throws -> NoteDetail {
        try await database.async { db in
            let now = DateHelper.nowISO()
            let id = UUID().uuidString.lowercased()
            let plain = TextUtilities.stripHTML(html)
            let summary = TextUtilities.snippet(plain)
            try db.transaction {
                try db.execute("INSERT INTO notes(id, title, folder_id, summary, revision, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?);", [
                    .text(id), .text(title), folderId.map { .text($0) } ?? .null, .text(summary), .int(1), .text(now), .text(now)
                ])
                try db.execute("INSERT INTO note_bodies(note_id, html) VALUES (?, ?);", [.text(id), .text(html)])
                let tags = try self.tagsText(db, tagIDs: tagIds)
                try self.replaceNoteTags(db, noteID: id, tagIds: tagIds)
                try db.execute("INSERT INTO note_search(note_id, title, body_text, tags_text, updated_at) VALUES (?, ?, ?, ?, ?);", [
                    .text(id), .text(title), .text(plain), .text(tags), .text(now)
                ])
            }
            let tagMap = try self.tagsByNoteIDs(db, noteIDs: [id])
            let noteSummary = NoteSummary(id: id, title: title, folderId: folderId, tags: tagMap[id] ?? [], summary: summary, revision: 1, createdAt: now, updatedAt: now)
            return NoteDetail(summary: noteSummary, html: html)
        }
    }

    private func replaceNoteTags(_ db: SQLiteConnection, noteID: String, tagIds: [String]) throws {
        try db.execute("DELETE FROM note_tags WHERE note_id = ?;", [.text(noteID)])
        for tagID in Set(tagIds) {
            try db.execute("INSERT OR IGNORE INTO note_tags(note_id, tag_id) VALUES (?, ?);", [.text(noteID), .text(tagID)])
        }
    }

    public func saveNote(id: String, title: String, folderId: String?, tagIds: [String], html: String, expectedRevision: Int) async throws -> NoteDetail {
        try await database.async { db in
            let saved = try db.transaction { () -> (revision: Int, summary: String, createdAt: String, now: String) in
                let current = try db.query("SELECT revision, created_at FROM notes WHERE id = ?;", [.text(id)]) { ($0.int(0), $0.text(1)) }.first
                guard let current else { throw HelloError("笔记不存在或已被删除") }
                if current.0 != expectedRevision {
                    throw SaveConflictError(currentRevision: current.0)
                }
                let now = DateHelper.nowISO()
                let revision = current.0 + 1
                let plain = TextUtilities.stripHTML(html)
                let summary = TextUtilities.snippet(plain)
                try db.execute("UPDATE notes SET title = ?, folder_id = ?, summary = ?, revision = ?, updated_at = ? WHERE id = ?;", [
                    .text(title), folderId.map { .text($0) } ?? .null, .text(summary), .int(revision), .text(now), .text(id)
                ])
                try db.execute("INSERT INTO note_bodies(note_id, html) VALUES (?, ?) ON CONFLICT(note_id) DO UPDATE SET html = excluded.html;", [.text(id), .text(html)])
                try self.replaceNoteTags(db, noteID: id, tagIds: tagIds)
                let tags = try self.tagsText(db, tagIDs: tagIds)
                try db.execute("INSERT INTO note_search(note_id, title, body_text, tags_text, updated_at) VALUES (?, ?, ?, ?, ?) ON CONFLICT(note_id) DO UPDATE SET title = excluded.title, body_text = excluded.body_text, tags_text = excluded.tags_text, updated_at = excluded.updated_at;", [
                    .text(id), .text(title), .text(plain), .text(tags), .text(now)
                ])
                return (revision, summary, current.1, now)
            }
            let tagMap = try self.tagsByNoteIDs(db, noteIDs: [id])
            let noteSummary = NoteSummary(
                id: id,
                title: title,
                folderId: folderId,
                tags: tagMap[id] ?? [],
                summary: saved.summary,
                revision: saved.revision,
                createdAt: saved.createdAt,
                updatedAt: saved.now
            )
            return NoteDetail(summary: noteSummary, html: html)
        }
    }

    public func deleteNote(id: String) async throws {
        try await database.async { db in
            try db.execute("DELETE FROM notes WHERE id = ?;", [.text(id)])
        }
    }

    public func saveNoteAsset(noteId: String, data: Data, mime: String, name: String) async throws -> String {
        try await database.async { db in
            let id = UUID().uuidString.lowercased()
            try db.execute("INSERT INTO note_assets(id, note_id, name, mime, byte_size, blob, created_at) VALUES (?, ?, ?, ?, ?, ?, ?);", [
                .text(id), .text(noteId), .text(name), .text(mime), .int(data.count), .blob(data), .text(DateHelper.nowISO())
            ])
            return id
        }
    }

    public func asset(id: String) async throws -> (mime: String, data: Data)? {
        try await database.async { db in
            try db.query("SELECT mime, blob FROM note_assets WHERE id = ?;", [.text(id)]) { row in
                (row.text(0), row.optionalBlob(1) ?? Data())
            }.first
        }
    }

    public func syncAsset(id: String, mime: String, data: Data) async throws -> (mime: String, data: Data)? {
        try await database.async { db in
            try db.query("SELECT mime, blob FROM note_assets WHERE id = ?;", [.text(id)]) { row in
                (row.text(0), row.optionalBlob(1) ?? Data())
            }.first
        }
    }

    public func pruneUnreferencedAssets(noteId: String, keepIDs: Set<String>) async throws {
        try await database.async { db in
            let existing = try db.query("SELECT id FROM note_assets WHERE note_id = ?;", [.text(noteId)]) { $0.text(0) }
            for id in existing where !keepIDs.contains(id) {
                try db.execute("DELETE FROM note_assets WHERE id = ?;", [.text(id)])
            }
        }
    }

    // MARK: - 待办

    private func mapTodo(_ row: SQLRow) -> TodoItem {
        TodoItem(
            id: row.text(0),
            title: row.text(1),
            notes: row.text(2),
            priority: TodoPriority(rawValue: row.text(3)) ?? .medium,
            importance: TodoImportance(rawValue: row.text(4)) ?? .normal,
            dueDate: row.optionalText(5),
            dueMinutes: row.optionalInt(6),
            reminderMinutes: row.optionalInt(7),
            repeatRule: RepeatRule(rawValue: row.text(8)) ?? .none,
            repeatUntil: row.optionalText(9),
            repeatVersion: row.int(10),
            seriesId: row.optionalText(11),
            completed: row.int(12) != 0,
            completedAt: row.optionalText(13),
            createdAt: row.text(14),
            updatedAt: row.text(15)
        )
    }

    private static let todoColumns = "id, title, notes, priority, importance, due_date, due_minutes, reminder_minutes, repeat_rule, repeat_until, repeat_version, series_id, completed, completed_at, created_at, updated_at"

    public func listTodos() async throws -> [TodoItem] {
        try await database.async { db in
            let items = try db.query("SELECT \(Self.todoColumns) FROM todos;") { row in self.mapTodo(row) }
            return Self.sortTodos(items)
        }
    }

    private static func sortTodos(_ items: [TodoItem]) -> [TodoItem] {
        let rank: [TodoPriority: Int] = [.high: 0, .medium: 1, .low: 2]
        return items.sorted { a, b in
            if a.completed != b.completed { return !a.completed && b.completed }
            let pa = rank[a.priority] ?? 1, pb = rank[b.priority] ?? 1
            if pa != pb { return pa < pb }
            let da = a.dueDate ?? "9999-99-99", dbv = b.dueDate ?? "9999-99-99"
            if da != dbv { return da < dbv }
            return a.createdAt < b.createdAt
        }
    }

    public func saveTodo(_ todo: TodoItem) async throws -> TodoItem {
        let title = todo.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw HelloError("待办标题不能为空") }
        var item = todo
        item.title = title
        item.updatedAt = DateHelper.nowISO()
        if item.seriesId == nil { item.seriesId = item.id }
        if item.repeatRule == .none, item.completed, item.completedAt == nil { item.completedAt = item.updatedAt }
        if item.repeatRule == .none, !item.completed { item.completedAt = nil }
        try await database.async { db in
            try db.execute("""
            INSERT INTO todos(\(Self.todoColumns)) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
              title = excluded.title, notes = excluded.notes, priority = excluded.priority, importance = excluded.importance,
              due_date = excluded.due_date, due_minutes = excluded.due_minutes, reminder_minutes = excluded.reminder_minutes,
              repeat_rule = excluded.repeat_rule, repeat_until = excluded.repeat_until, repeat_version = excluded.repeat_version,
              series_id = excluded.series_id, completed = excluded.completed, completed_at = excluded.completed_at, updated_at = excluded.updated_at;
            """, [
                .text(item.id), .text(item.title), .text(item.notes), .text(item.priority.rawValue), .text(item.importance.rawValue),
                item.dueDate.map { .text($0) } ?? .null, item.dueMinutes.map { .int($0) } ?? .null, item.reminderMinutes.map { .int($0) } ?? .null,
                .text(item.repeatRule.rawValue), item.repeatUntil.map { .text($0) } ?? .null, .int(item.repeatVersion), item.seriesId.map { .text($0) } ?? .null,
                .int(item.completed ? 1 : 0), item.completedAt.map { .text($0) } ?? .null, .text(item.createdAt), .text(item.updatedAt)
            ])
        }
        return item
    }

    public func deleteTodo(id: String) async throws {
        try await database.async { db in
            try db.execute("DELETE FROM todos WHERE id = ?;", [.text(id)])
        }
    }

    public func toggleTodoOccurrence(todoId: String, occurrenceDate: String, completed: Bool) async throws {
        try await database.async { db in
            try db.transaction {
                guard let row = try db.query("SELECT repeat_rule FROM todos WHERE id = ?;", [.text(todoId)]) { $0.text(0) }.first else { return }
                let now = DateHelper.nowISO()
                if row == RepeatRule.none.rawValue {
                    try db.execute("UPDATE todos SET completed = ?, completed_at = ?, updated_at = ? WHERE id = ?;", [.int(completed ? 1 : 0), completed ? .text(now) : .null, .text(now), .text(todoId)])
                } else if completed {
                    try db.execute("INSERT INTO todo_completions(todo_id, occurrence_date, completed_at) VALUES (?, ?, ?) ON CONFLICT(todo_id, occurrence_date) DO UPDATE SET completed_at = excluded.completed_at;", [.text(todoId), .text(occurrenceDate), .text(now)])
                } else {
                    try db.execute("DELETE FROM todo_completions WHERE todo_id = ? AND occurrence_date = ?;", [.text(todoId), .text(occurrenceDate)])
                }
            }
        }
    }

    public func allTodoCompletions() async throws -> [String: Set<String>] {
        try await database.async { db in
            var result: [String: Set<String>] = [:]
            for (todoID, date) in try db.query("SELECT todo_id, occurrence_date FROM todo_completions;", map: { ($0.text(0), $0.text(1)) }) {
                result[todoID, default: []].insert(date)
            }
            return result
        }
    }

    // MARK: - 日历日程

    private func mapEvent(_ row: SQLRow) -> CalendarEvent {
        CalendarEvent(
            id: row.text(0), title: row.text(1), notes: row.text(2),
            startDate: row.text(3), startMinutes: row.optionalInt(4),
            endDate: row.text(5), endMinutes: row.optionalInt(6),
            allDay: row.int(7) != 0, reminderMinutes: row.optionalInt(8),
            repeatRule: RepeatRule(rawValue: row.text(9)) ?? .none,
            repeatUntil: row.optionalText(10), repeatVersion: row.int(11), seriesId: row.optionalText(12),
            createdAt: row.text(13), updatedAt: row.text(14)
        )
    }

    private static let eventColumns = "id, title, notes, start_date, start_minutes, end_date, end_minutes, all_day, reminder_minutes, repeat_rule, repeat_until, repeat_version, series_id, created_at, updated_at"

    public func listEvents() async throws -> [CalendarEvent] {
        try await database.async { db in
            try db.query("SELECT \(Self.eventColumns) FROM calendar_events ORDER BY start_date, start_minutes;") { row in self.mapEvent(row) }
        }
    }

    public func saveEvent(_ event: CalendarEvent) async throws -> CalendarEvent {
        let title = event.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw HelloError("事项标题不能为空") }
        var item = event
        item.title = title
        if item.endDate < item.startDate { throw HelloError("结束日期不能早于开始日期") }
        if !item.allDay {
            guard let sm = item.startMinutes, let em = item.endMinutes else { throw HelloError("请设置开始和结束时间") }
            if item.endDate == item.startDate && em <= sm {
                throw HelloError("结束时间必须晚于开始时间")
            }
        }
        if item.seriesId == nil { item.seriesId = item.id }
        item.updatedAt = DateHelper.nowISO()
        try await database.async { db in
            try db.execute("""
            INSERT INTO calendar_events(\(Self.eventColumns)) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
              title = excluded.title, notes = excluded.notes, start_date = excluded.start_date, start_minutes = excluded.start_minutes,
              end_date = excluded.end_date, end_minutes = excluded.end_minutes, all_day = excluded.all_day, reminder_minutes = excluded.reminder_minutes,
              repeat_rule = excluded.repeat_rule, repeat_until = excluded.repeat_until, repeat_version = excluded.repeat_version,
              series_id = excluded.series_id, updated_at = excluded.updated_at;
            """, [
                .text(item.id), .text(item.title), .text(item.notes), .text(item.startDate), item.startMinutes.map { .int($0) } ?? .null,
                .text(item.endDate), item.endMinutes.map { .int($0) } ?? .null, .int(item.allDay ? 1 : 0), item.reminderMinutes.map { .int($0) } ?? .null,
                .text(item.repeatRule.rawValue), item.repeatUntil.map { .text($0) } ?? .null, .int(item.repeatVersion), item.seriesId.map { .text($0) } ?? .null,
                .text(item.createdAt), .text(item.updatedAt)
            ])
        }
        return item
    }

    public func deleteEvent(id: String) async throws {
        try await database.async { db in
            try db.execute("DELETE FROM calendar_events WHERE id = ?;", [.text(id)])
        }
    }

    /// 展开指定日期范围内的所有发生（待办 + 日程）
    public func calendarOccurrences(from: String, to: String) async throws -> [ItemOccurrence] {
        let range = from...to
        return try await database.async { db in
            // 只读取可能与目标日期范围相交的事项及完成记录，减少范围外数据加载
            let todos = try db.query("""
            SELECT \(Self.todoColumns) FROM todos
            WHERE due_date IS NOT NULL AND due_date != ''
              AND due_date <= ?
              AND (
                (repeat_rule = 'none' AND due_date >= ?)
                OR (repeat_rule != 'none' AND (repeat_until IS NULL OR repeat_until >= ?))
              );
            """, [.text(to), .text(from), .text(from)]) { row in
                self.mapTodo(row)
            }
            let events = try db.query("""
            SELECT \(Self.eventColumns) FROM calendar_events
            WHERE start_date <= ?
              AND (repeat_rule != 'none' OR end_date >= ?)
              AND (repeat_rule = 'none' OR repeat_until IS NULL OR repeat_until >= ?)
            ORDER BY start_date, start_minutes;
            """, [.text(to), .text(from), .text(from)]) { row in
                self.mapEvent(row)
            }
            var completions: [String: Set<String>] = [:]
            for (todoID, date) in try db.query(
                "SELECT todo_id, occurrence_date FROM todo_completions WHERE occurrence_date >= ? AND occurrence_date <= ?;",
                [.text(from), .text(to)],
                map: { ($0.text(0), $0.text(1)) }
            ) {
                completions[todoID, default: []].insert(date)
            }
            var result: [ItemOccurrence] = []
            for todo in todos {
                result.append(contentsOf: RecurrenceEngine.occurrences(for: todo, in: range, completedOccurrenceDates: completions[todo.id] ?? []))
            }
            for event in events {
                result.append(contentsOf: RecurrenceEngine.occurrences(for: event, in: range))
            }
            return result.sorted {
                if $0.startDate != $1.startDate { return $0.startDate < $1.startDate }
                let a = $0.startMinutes ?? -1, b = $1.startMinutes ?? -1
                if a != b { return a < b }
                return $0.title < $1.title
            }
        }
    }

    // MARK: - 提醒回执

    public func hasReminderReceipt(itemType: String, itemId: String, ruleVersion: Int, occurrenceKey: String, reminderAt: String) async throws -> Bool {
        try await database.async { db in
            let count = try db.query("SELECT COUNT(*) FROM reminder_receipts WHERE item_type = ? AND item_id = ? AND rule_version = ? AND occurrence_key = ? AND reminder_at = ?;", [
                .text(itemType), .text(itemId), .int(ruleVersion), .text(occurrenceKey), .text(reminderAt)
            ]) { $0.int(0) }.first ?? 0
            return count > 0
        }
    }

    public func recordReminderReceipt(itemType: String, itemId: String, ruleVersion: Int, occurrenceKey: String, reminderAt: String) async throws {
        try await database.async { db in
            try db.execute("INSERT OR IGNORE INTO reminder_receipts(item_type, item_id, rule_version, occurrence_key, reminder_at, fired_at) VALUES (?, ?, ?, ?, ?, ?);", [
                .text(itemType), .text(itemId), .int(ruleVersion), .text(occurrenceKey), .text(reminderAt), .text(DateHelper.nowISO())
            ])
        }
    }

    /// 批量写入提醒回执，合并为单个事务，避免一次排期产生几十次独立提交
    public func recordReminderReceipts(_ items: [(itemType: String, itemId: String, ruleVersion: Int, occurrenceKey: String, reminderAt: String)]) async throws {
        guard !items.isEmpty else { return }
        let now = DateHelper.nowISO()
        try await database.async { db in
            try db.transaction {
                for item in items {
                    try db.execute("INSERT OR IGNORE INTO reminder_receipts(item_type, item_id, rule_version, occurrence_key, reminder_at, fired_at) VALUES (?, ?, ?, ?, ?, ?);", [
                        .text(item.itemType), .text(item.itemId), .int(item.ruleVersion), .text(item.occurrenceKey), .text(item.reminderAt), .text(now)
                    ])
                }
            }
        }
    }

    // MARK: - 快捷链接

    private func mapQuickLink(_ row: SQLRow) -> QuickLink {
        QuickLink(
            id: row.text(0), name: row.text(1), url: row.text(2), group: row.text(3),
            sortOrder: row.int(4), lastOpenedAt: row.optionalText(5), createdAt: row.text(6), updatedAt: row.text(7),
            enabled: row.int(8) != 0,
            isGeneralSearch: row.int(9) != 0,
            openMultiple: row.int(10) != 0,
            openAppBundleId: row.text(11),
            iconColorHex: row.text(12),
            iconData: row.optionalBlob(13)
        )
    }

    public func listQuickLinks() async throws -> [QuickLink] {
        try await database.async { db in
            try db.query("SELECT id, name, url, group_name, sort_order, last_opened_at, created_at, updated_at, enabled, is_general_search, open_multiple, open_app_bundle_id, icon_color, icon_data FROM quick_links ORDER BY group_name COLLATE NOCASE, sort_order, name COLLATE NOCASE;") { row in
                self.mapQuickLink(row)
            }
        }
    }

    public func saveQuickLink(_ link: QuickLink) async throws -> QuickLink {
        let candidateLines: [String]
        if link.openMultiple {
            candidateLines = link.url.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        } else {
            candidateLines = [link.url.trimmingCharacters(in: .whitespacesAndNewlines)]
        }
        guard !candidateLines.isEmpty, candidateLines.allSatisfy({ TextUtilities.isValidQuickLinkURL($0) }) else {
            throw HelloError("请输入有效的网址")
        }
        var item = link
        item.name = link.name.trimmingCharacters(in: .whitespacesAndNewlines)
        item.url = link.openMultiple ? candidateLines.joined(separator: "\n") : (candidateLines.first ?? "")
        item.group = link.group.trimmingCharacters(in: .whitespacesAndNewlines)
        item.openAppBundleId = link.openAppBundleId.trimmingCharacters(in: .whitespacesAndNewlines)
        item.iconColorHex = link.iconColorHex.trimmingCharacters(in: .whitespacesAndNewlines)
        if !item.isSearchTemplate {
            item.isGeneralSearch = false
        }
        if item.name.isEmpty {
            let probe = (candidateLines.first ?? "").replacingOccurrences(of: "{query}", with: "hello")
            item.name = URL(string: probe)?.host ?? item.url
        }
        item.updatedAt = DateHelper.nowISO()
        let saved = try await database.async { db -> QuickLink in
            let exists = try db.query("SELECT COUNT(*) FROM quick_links WHERE id = ?;", [.text(item.id)]) { $0.int(0) }.first ?? 0
            var next = item
            if exists == 0 {
                let order = try db.query("SELECT COALESCE(MAX(sort_order), 0) + 1 FROM quick_links WHERE group_name = ?;", [.text(next.group)]) { $0.int(0) }.first ?? 1
                next.sortOrder = order
            }
            try db.execute("""
            INSERT INTO quick_links(id, name, url, group_name, sort_order, last_opened_at, created_at, updated_at, enabled, is_general_search, open_multiple, open_app_bundle_id, icon_color, icon_data)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
              name = excluded.name, url = excluded.url, group_name = excluded.group_name,
              sort_order = excluded.sort_order, last_opened_at = excluded.last_opened_at,
              updated_at = excluded.updated_at, enabled = excluded.enabled,
              is_general_search = excluded.is_general_search, open_multiple = excluded.open_multiple,
              open_app_bundle_id = excluded.open_app_bundle_id, icon_color = excluded.icon_color,
              icon_data = excluded.icon_data;
            """, [
                .text(next.id), .text(next.name), .text(next.url), .text(next.group), .int(next.sortOrder),
                next.lastOpenedAt.map { .text($0) } ?? .null, .text(next.createdAt), .text(next.updatedAt),
                .int(next.enabled ? 1 : 0), .int(next.isGeneralSearch ? 1 : 0), .int(next.openMultiple ? 1 : 0),
                .text(next.openAppBundleId), .text(next.iconColorHex),
                next.iconData.map { .blob($0) } ?? .null
            ])
            return next
        }
        return saved
    }

    public func deleteQuickLink(id: String) async throws {
        try await database.async { db in
            try db.execute("DELETE FROM quick_links WHERE id = ?;", [.text(id)])
        }
    }

    public func markQuickLinkOpened(id: String) async throws {
        try await database.async { db in
            let now = DateHelper.nowISO()
            try db.execute("UPDATE quick_links SET last_opened_at = ?, updated_at = ? WHERE id = ?;", [.text(now), .text(now), .text(id)])
        }
    }

    public func reorderQuickLinks(orderedIDs: [String]) async throws {
        try await database.async { db in
            try db.transaction {
                for (index, id) in orderedIDs.enumerated() {
                    try db.execute("UPDATE quick_links SET sort_order = ? WHERE id = ?;", [.int(index + 1), .text(id)])
                }
            }
        }
    }

    // MARK: - 统计

    public func dataCounts() async throws -> [String: Int] {
        try await database.async { db in
            var result: [String: Int] = [:]
            for (key, table) in [("logs", "logs"), ("notes", "notes"), ("todos", "todos"), ("events", "calendar_events"), ("quickLinks", "quick_links"), ("assets", "note_assets")] {
                result[key] = try db.query("SELECT COUNT(*) FROM \(table);") { $0.int(0) }.first ?? 0
            }
            return result
        }
    }
}
