import XCTest
@testable import HelloMacCore

final class HelloMacTests: XCTestCase {
    private func makeRepository() throws -> (Repository, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hello-mac-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let dbURL = root.appendingPathComponent("Hello.sqlite3")
        let database = try Database(url: dbURL)
        return (Repository(database: database), root)
    }

    func testOperationLogAndNoteSnapshotStore() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hello-oplog-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = NoteSnapshotStore(directoryURL: root.appendingPathComponent("snapshots", isDirectory: true))
        let snapshot = "{\"type\":\"paragraph\",\"children\":[{\"text\":\"测试\"}]}"
        let fingerprint = NoteSnapshotStore.fingerprint("<p>测试</p>")
        await store.save(noteId: "note-1", revision: 3, fingerprint: fingerprint, snapshot: snapshot)
        let loaded = await store.load(noteId: "note-1", revision: 3, fingerprint: fingerprint)
        XCTAssertEqual(loaded, snapshot)
        let stale = await store.load(noteId: "note-1", revision: 2, fingerprint: fingerprint)
        XCTAssertNil(stale)
        let changedContent = await store.load(noteId: "note-1", revision: 3, fingerprint: NoteSnapshotStore.fingerprint("<p>已恢复的新正文</p>"))
        XCTAssertNil(changedContent)
        await store.remove(noteId: "note-1")
        let removed = await store.load(noteId: "note-1", revision: 3, fingerprint: fingerprint)
        XCTAssertNil(removed)

        let logger = OperationLog(directoryURL: root.appendingPathComponent("logs", isDirectory: true))
        logger.record(module: "测试", action: "慢操作", durationMs: 180, detail: "note=12345678")
        logger.recordIfNeeded(module: "测试", action: "快速操作", durationMs: 10, thresholdMs: 120)
        logger.flush()
        let text = await logger.exportText()
        XCTAssertTrue(text.contains("慢操作"))
        XCTAssertTrue(text.contains("duration=180ms"))
        XCTAssertFalse(text.contains("快速操作"))
    }

    func testNoteDraftStoreBindsDraftToRevisionAndFingerprint() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hello-draft-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = NoteDraftStore(directoryURL: root.appendingPathComponent("drafts", isDirectory: true))
        let snapshot = "{\"type\":\"paragraph\",\"children\":[{\"text\":\"未保存\"}]}"
        let fingerprint = NoteSnapshotStore.fingerprint("<p>基础正文</p>")

        await store.save(
            noteId: "note-draft",
            sessionId: "session-1",
            revision: 4,
            seq: 7,
            baseFingerprint: fingerprint,
            snapshot: snapshot
        )
        let loaded = await store.load(noteId: "note-draft", revision: 4, baseFingerprint: fingerprint)
        XCTAssertEqual(loaded?.snapshot, snapshot)
        XCTAssertEqual(loaded?.seq, 7)
        let staleRevision = await store.load(noteId: "note-draft", revision: 3, baseFingerprint: fingerprint)
        XCTAssertNil(staleRevision)
        let changedBase = await store.load(noteId: "note-draft", revision: 4, baseFingerprint: NoteSnapshotStore.fingerprint("<p>已更新</p>"))
        XCTAssertNil(changedBase)

        await store.save(
            noteId: "note-draft",
            sessionId: "session-1",
            revision: 4,
            seq: 9,
            baseFingerprint: fingerprint,
            snapshot: snapshot + "-new"
        )
        await store.remove(noteId: "note-draft", throughSeq: 7)
        let newerDraft = await store.load(noteId: "note-draft", revision: 4, baseFingerprint: fingerprint)
        XCTAssertNotNil(newerDraft)

        await store.remove(noteId: "note-draft")
        let removed = await store.load(noteId: "note-draft", revision: 4, baseFingerprint: fingerprint)
        XCTAssertNil(removed)
    }

    func testUtilitiesAndHTMLMarkdown() {
        XCTAssertEqual(DateHelper.addDays(1, to: "2026-12-31"), "2027-01-01")
        XCTAssertEqual(DateHelper.daysBetween("2026-12-28", "2027-01-02"), 5)
        let cells = DateHelper.monthCells(year: 2026, month: 12)
        XCTAssertEqual(cells.count, 42)
        XCTAssertEqual(cells.first?.key, "2026-11-30")
        XCTAssertEqual(TextUtilities.stripHTML("<p>你好<br>世界</p><p><strong>粗体</strong></p>"), "你好\n世界\n粗体")
        XCTAssertEqual(TextUtilities.stripHTML("<P>A<BR />B</P><div>C&nbsp;D &amp; E</div>"), "A\nB\nC D & E")
        XCTAssertEqual(TextUtilities.snippet("一二三四五\n六", length: 5), "一二三四五…")
        XCTAssertEqual(TextUtilities.extractAssetIDs(from: "<p><img src=\"hello-asset://a1\"><img src=\"hello-asset://a2\"></p>"), ["a1", "a2"])
        XCTAssertTrue(TextUtilities.isValidQuickLinkURL("https://github.com/rickywuwu/hello"))
        XCTAssertFalse(TextUtilities.isValidQuickLinkURL("javascript:alert(1)"))
        XCTAssertFalse(TextUtilities.isValidQuickLinkURL("file:///tmp/a"))
        XCTAssertFalse(TextUtilities.isValidQuickLinkURL("https://user:pass@example.com"))
        let markdown = MarkdownExporter.htmlToMarkdown("<h2>标题</h2><p><strong>加粗</strong>与<a href=\"https://example.com\">链接</a></p><ul><li>条目</li></ul>")
        XCTAssertTrue(markdown.contains("## 标题"))
        XCTAssertTrue(markdown.contains("**加粗**"))
        XCTAssertTrue(markdown.contains("[链接](https://example.com)"))
        XCTAssertTrue(markdown.contains("- 条目"))
    }

    func testRecurrenceRules() {
        XCTAssertEqual(RecurrenceEngine.occurrenceDates(anchor: "2026-12-28", rule: .none, until: nil, range: "2026-12-01"..."2026-12-31"), ["2026-12-28"])
        XCTAssertEqual(RecurrenceEngine.occurrenceDates(anchor: "2026-12-28", rule: .daily, until: nil, range: "2026-12-28"..."2026-12-31"), ["2026-12-28", "2026-12-29", "2026-12-30", "2026-12-31"])
        let weekdays = RecurrenceEngine.occurrenceDates(anchor: "2026-12-28", rule: .weekdays, until: nil, range: "2026-12-28"..."2027-01-03")
        XCTAssertEqual(weekdays, ["2026-12-28", "2026-12-29", "2026-12-30", "2026-12-31", "2027-01-01"])
        let monthly = RecurrenceEngine.occurrenceDates(anchor: "2026-01-31", rule: .monthly, until: "2026-04-30", range: "2026-01-01"..."2026-06-30")
        XCTAssertEqual(monthly, ["2026-01-31", "2026-02-28", "2026-03-31", "2026-04-30"])
        let weekly = RecurrenceEngine.occurrenceDates(anchor: "2026-12-28", rule: .weekly, until: nil, range: "2026-12-28"..."2027-01-11")
        XCTAssertEqual(weekly, ["2026-12-28", "2027-01-04", "2027-01-11"])
    }

    func testRecurringTodoCompletionPerOccurrence() async throws {
        let (repo, root) = try makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }
        let todo = try await repo.saveTodo(TodoItem(title: "每日复盘", dueDate: "2026-12-28", repeatRule: .daily))
        try await repo.toggleTodoOccurrence(todoId: todo.id, occurrenceDate: "2026-12-28", completed: true)
        let completions = try await repo.allTodoCompletions()
        XCTAssertTrue(completions[todo.id]?.contains("2026-12-28") == true)
        let occurrences = try await repo.calendarOccurrences(from: "2026-12-28", to: "2026-12-29")
        XCTAssertEqual(occurrences.count, 2)
        XCTAssertTrue(occurrences[0].completed)
        XCTAssertFalse(occurrences[1].completed)
        try await repo.toggleTodoOccurrence(todoId: todo.id, occurrenceDate: "2026-12-28", completed: false)
        let after = try await repo.allTodoCompletions()
        XCTAssertTrue(after[todo.id]?.isEmpty ?? true)
    }

    func testTodoKeepsMultilineContent() async throws {
        let (repo, root) = try makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }

        let content = "整理方案\n记录风险与结论\n\n留一个后续动作"
        let saved = try await repo.saveTodo(TodoItem(title: content))
        let loaded = try await repo.listTodos().first { $0.id == saved.id }

        XCTAssertEqual(loaded?.title, content)
    }

    func testReminderDateAndReceipts() async throws {
        let (repo, root) = try makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }
        let todo = TodoItem(title: "提醒待办", dueDate: "2026-12-30", dueMinutes: 600, reminderMinutes: 15)
        let todoOccurrences = RecurrenceEngine.occurrences(for: todo, in: "2026-12-30"..."2026-12-30", completedOccurrenceDates: [])
        XCTAssertEqual(todoOccurrences.count, 1)
        let todoReminder = try XCTUnwrap(RecurrenceEngine.reminderDate(for: todoOccurrences[0]))
        let expectedTodo = try XCTUnwrap(DateHelper.dateTime(from: "2026-12-30", minutes: 585))
        XCTAssertEqual(todoReminder.timeIntervalSince1970, expectedTodo.timeIntervalSince1970, accuracy: 1)

        let allDayEvent = CalendarEvent(title: "全天日程", startDate: "2026-12-30", endDate: "2026-12-30", allDay: true, reminderMinutes: 0)
        let eventOccurrences = RecurrenceEngine.occurrences(for: allDayEvent, in: "2026-12-30"..."2026-12-30")
        XCTAssertEqual(eventOccurrences.count, 1)
        let eventReminder = try XCTUnwrap(RecurrenceEngine.reminderDate(for: eventOccurrences[0]))
        let expectedEvent = try XCTUnwrap(DateHelper.dateTime(from: "2026-12-30", minutes: 9 * 60))
        XCTAssertEqual(eventReminder.timeIntervalSince1970, expectedEvent.timeIntervalSince1970, accuracy: 1)
        XCTAssertNil(RecurrenceEngine.reminderDate(for: ItemOccurrence(
            kind: .todo, itemId: todo.id, title: todo.title, notes: "", occurrenceDate: "2026-12-30",
            startDate: "2026-12-30", startMinutes: 600, endDate: "2026-12-30", endMinutes: 600,
            allDay: false, completed: false, reminderMinutes: nil, repeatRule: .none, repeatVersion: 1
        )))

        let reminderKey = String(Int(todoReminder.timeIntervalSince1970))
        let hasBefore = try await repo.hasReminderReceipt(itemType: "todo", itemId: todo.id, ruleVersion: 1, occurrenceKey: "2026-12-30", reminderAt: reminderKey)
        XCTAssertFalse(hasBefore)
        try await repo.recordReminderReceipt(itemType: "todo", itemId: todo.id, ruleVersion: 1, occurrenceKey: "2026-12-30", reminderAt: reminderKey)
        let hasAfter = try await repo.hasReminderReceipt(itemType: "todo", itemId: todo.id, ruleVersion: 1, occurrenceKey: "2026-12-30", reminderAt: reminderKey)
        XCTAssertTrue(hasAfter)
    }

    func testEventValidationAndCrossDayExpansion() async throws {
        let (repo, root) = try makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }
        var event = CalendarEvent(title: "出差", startDate: "2026-12-29", endDate: "2026-12-31", allDay: true)
        event = try await repo.saveEvent(event)
        let occurrences = try await repo.calendarOccurrences(from: "2026-12-28", to: "2027-01-02")
        XCTAssertEqual(occurrences.count, 1)
        XCTAssertEqual(occurrences[0].startDate, "2026-12-29")
        XCTAssertEqual(occurrences[0].endDate, "2026-12-31")
        let invalid = CalendarEvent(title: "会议", startDate: "2026-12-29", startMinutes: 600, endDate: "2026-12-29", endMinutes: 600, allDay: false)
        do {
            _ = try await repo.saveEvent(invalid)
            XCTFail("结束时间应晚于开始时间")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("晚于"))
        }
        var valid = invalid
        valid.allDay = true
        let saved = try await repo.saveEvent(valid)
        XCTAssertEqual(saved.allDay, true)
    }

    func testLogsAndRevisionConflict() async throws {
        let (repo, root) = try makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }
        let saved = try await repo.saveLog(date: "2026-12-30", content: "第一版", expectedRevision: nil)
        XCTAssertEqual(saved.revision, 1)
        let updated = try await repo.saveLog(date: "2026-12-30", content: "第二版", expectedRevision: 1)
        XCTAssertEqual(updated.revision, 2)
        do {
            _ = try await repo.saveLog(date: "2026-12-30", content: "冲突覆盖", expectedRevision: 1)
            XCTFail("应检测到 revision 冲突")
        } catch let conflict as SaveConflictError {
            XCTAssertEqual(conflict.currentRevision, 2)
        }
        let richHTML = "<p><b>粗体</b></p>"
        let rich = try await repo.saveLog(date: "2026-12-30", content: "粗体", html: richHTML, expectedRevision: 2)
        XCTAssertEqual(rich.revision, 3)
        XCTAssertEqual(rich.html, richHTML)
        let loadedRich = try await repo.log(date: "2026-12-30")
        XCTAssertEqual(loadedRich?.content, "粗体")
        XCTAssertEqual(loadedRich?.html, richHTML)
        let summaries = try await repo.listLogSummaries()
        XCTAssertEqual(summaries.first?.content, "粗体")
        XCTAssertEqual(summaries.first?.html, "")
        XCTAssertEqual(summaries.first?.revision, 3)
        let cleared = try await repo.saveLog(date: "2026-12-30", content: "  ", expectedRevision: nil)
        XCTAssertEqual(cleared.revision, 0)
        let log = try await repo.log(date: "2026-12-30")
        XCTAssertNil(log)
    }

    func testNotesPagingSearchFoldersTagsAssetsAndConflict() async throws {
        let (repo, root) = try makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try await repo.createFolder(name: "工作")
        let tag = try await repo.createTag(name: "方案")
        do {
            _ = try await repo.createFolder(name: "工作")
            XCTFail("应拒绝重名目录")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("同名"))
        }
        let note = try await repo.createNote(title: "架构设计", folderId: folder.id, tagIds: [tag.id], html: "<p>状态机与流程设计</p>")
        let other = try await repo.createNote(title: "杂记", folderId: nil, tagIds: [], html: "<p>其他内容</p>")
        var count = try await repo.countNotes(query: "", filter: .all)
        XCTAssertEqual(count, 2)
        count = try await repo.countNotes(query: "状态机", filter: .all)
        XCTAssertEqual(count, 1)
        count = try await repo.countNotes(query: "", filter: .folder(folder.id))
        XCTAssertEqual(count, 1)
        count = try await repo.countNotes(query: "", filter: .uncategorized)
        XCTAssertEqual(count, 1)
        count = try await repo.countNotes(query: "", filter: .all, tagId: tag.id)
        XCTAssertEqual(count, 1)
        let page1 = try await repo.listNotes(limit: 1, offset: 0)
        let page2 = try await repo.listNotes(limit: 1, offset: 1)
        XCTAssertEqual(page1.count + page2.count, 2)
        XCTAssertNotEqual(page1[0].id, page2[0].id)
        let searched = try await repo.listNotes(query: "方案")
        XCTAssertTrue(searched.contains { $0.id == note.summary.id })

        let saved = try await repo.saveNote(id: note.summary.id, title: "架构设计 v2", folderId: folder.id, tagIds: [tag.id], html: "<p>更新后的正文</p>", expectedRevision: 1)
        XCTAssertEqual(saved.summary.revision, 2)
        do {
            _ = try await repo.saveNote(id: note.summary.id, title: "冲突", folderId: nil, tagIds: [], html: "<p>x</p>", expectedRevision: 1)
            XCTFail("应拒绝旧 revision")
        } catch let conflict as SaveConflictError {
            XCTAssertEqual(conflict.currentRevision, 2)
        }

        let assetID = try await repo.saveNoteAsset(noteId: note.summary.id, data: Data([0x89, 0x50, 0x4E, 0x47]), mime: "image/png", name: "pic.png")
        let asset = try await repo.asset(id: assetID)
        XCTAssertEqual(asset?.mime, "image/png")
        XCTAssertEqual(asset?.data.count, 4)
        do {
            _ = try await repo.saveNoteAsset(
                noteId: note.summary.id,
                data: Data(repeating: 0, count: 10 * 1024 * 1024 + 1),
                mime: "image/png",
                name: "too-large.png"
            )
            XCTFail("应拒绝超过单张图片大小上限的资源")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("10 MB"))
        }
        try await repo.pruneUnreferencedAssets(noteId: note.summary.id, keepIDs: [])
        let removed = try await repo.asset(id: assetID)
        XCTAssertNil(removed)

        try await repo.deleteFolder(id: folder.id)
        let afterFolder = try await repo.getNote(id: note.summary.id)
        XCTAssertNil(afterFolder?.summary.folderId)
        try await repo.deleteTag(id: tag.id)
        let afterTag = try await repo.getNote(id: note.summary.id)
        XCTAssertTrue(afterTag?.summary.tags.isEmpty ?? false)
        try await repo.deleteNote(id: other.summary.id)
        let finalCount = try await repo.countNotes(query: "", filter: .all)
        XCTAssertEqual(finalCount, 1)
    }

    func testQuickLinkEnabledAndV1Migration() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hello-mac-migrate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let dbURL = root.appendingPathComponent("Hello.sqlite3")
        do {
            let old = try SQLiteConnection(url: dbURL)
            try old.execScript("""
            CREATE TABLE quick_links (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                url TEXT NOT NULL,
                group_name TEXT NOT NULL DEFAULT '',
                sort_order INTEGER NOT NULL DEFAULT 0,
                last_opened_at TEXT,
                created_at TEXT NOT NULL,
                updated_at TEXT NOT NULL
            );
            """)
            try old.execute("INSERT INTO quick_links(id, name, url, group_name, sort_order, created_at, updated_at) VALUES ('old', 'Old', 'https://example.com', 'G', 1, '2026-01-01T00:00:00.000Z', '2026-01-01T00:00:00.000Z');")
            try old.setUserVersion(1)
        }
        let database = try Database(url: dbURL)
        let repo = Repository(database: database)
        let version = try database.sync { try $0.userVersion() }
        XCTAssertEqual(version, 5)
        let oldLinks = try await repo.listQuickLinks()
        XCTAssertEqual(oldLinks.first?.enabled, true)
        XCTAssertEqual(oldLinks.first?.isGeneralSearch, false)
        XCTAssertEqual(oldLinks.first?.openMultiple, false)
        XCTAssertNil(oldLinks.first?.iconData)
        var link = try await repo.saveQuickLink(QuickLink(name: "New", url: "https://example.org", group: "G"))
        XCTAssertTrue(link.enabled)
        link.enabled = false
        link.isGeneralSearch = true
        link.openMultiple = true
        link.url = "https://www.baidu.com/s?wd={query}\nhttps://www.google.com/search?q={query}"
        link.openAppBundleId = "com.apple.Safari"
        link.iconColorHex = "3370FF"
        link.iconData = Data([0x89, 0x50, 0x4E, 0x47])
        _ = try await repo.saveQuickLink(link)
        let listed = try await repo.listQuickLinks()
        let saved = listed.first(where: { $0.id == link.id })
        XCTAssertEqual(saved?.enabled, false)
        XCTAssertEqual(saved?.isGeneralSearch, true)
        XCTAssertEqual(saved?.openMultiple, true)
        XCTAssertEqual(saved?.openAppBundleId, "com.apple.Safari")
        XCTAssertEqual(saved?.iconColorHex, "3370FF")
        XCTAssertEqual(saved?.iconData, Data([0x89, 0x50, 0x4E, 0x47]))

        XCTAssertTrue(TextUtilities.isValidQuickLinkURL("https://www.baidu.com/s?wd={query}"))
        let template = QuickLink(name: "百度", url: "https://www.baidu.com/s?wd={query}", isGeneralSearch: true)
        let resolved = TextUtilities.resolveQuickLinkURLs(template, query: "你好 & hi")
        XCTAssertEqual(resolved.first?.absoluteString.contains("wd=%E4%BD%A0%E5%A5%BD%20%26%20hi"), true)
        let multi = QuickLink(name: "多网页", url: "https://a.example.com\nhttps://b.example.com", openMultiple: true)
        XCTAssertEqual(TextUtilities.resolveQuickLinkURLs(multi).count, 2)
    }

    func testQuickLinksAndBackupRestore() async throws {
        let (repo, root) = try makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try await repo.createFolder(name: "资料")
        let link = try await repo.saveQuickLink(QuickLink(name: "GitHub", url: "https://github.com/rickywuwu/hello", group: "开发"))
        XCTAssertEqual(link.name, "GitHub")
        do {
            _ = try await repo.saveQuickLink(QuickLink(name: "坏链接", url: "javascript:alert(1)"))
            XCTFail("应拒绝非法链接")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("有效"))
        }
        _ = try await repo.createNote(title: "备份笔记", folderId: nil, tagIds: [], html: "<p>备份内容</p>")
        _ = try await repo.saveTodo(TodoItem(title: "备份待办", dueDate: "2026-12-30"))
        _ = try await repo.saveEvent(CalendarEvent(title: "备份日程", startDate: "2026-12-30", endDate: "2026-12-30", allDay: true))

        let exported = try await BackupService.exportSnapshot(repository: repo, to: root.appendingPathComponent("exports"))
        let validated = try BackupService.validateBackupFolder(exported)
        XCTAssertEqual(validated.snapshotURL.lastPathComponent, BackupService.snapshotFilename)
        XCTAssertFalse(FileManager.default.fileExists(atPath: exported.appendingPathComponent("Hello.sqlite3").path))
        XCTAssertEqual(validated.manifest.notes, 1)
        XCTAssertEqual(validated.manifest.todos, 1)
        XCTAssertEqual(validated.manifest.events, 1)
        XCTAssertEqual(validated.manifest.quickLinks, 1)

        // 兼容旧版 Hello.sqlite3 备份目录
        let legacyFolder = root.appendingPathComponent("legacy-backup")
        try FileManager.default.createDirectory(at: legacyFolder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            at: validated.snapshotURL,
            to: legacyFolder.appendingPathComponent(BackupService.legacySnapshotFilename)
        )
        try FileManager.default.copyItem(
            at: exported.appendingPathComponent("manifest.json"),
            to: legacyFolder.appendingPathComponent("manifest.json")
        )
        let legacyValidated = try BackupService.validateBackupFolder(legacyFolder)
        XCTAssertEqual(legacyValidated.snapshotURL.lastPathComponent, BackupService.legacySnapshotFilename)

        let notesBefore = try await repo.listNotes()
        try await repo.deleteNote(id: notesBefore[0].id)
        try await repo.deleteQuickLink(id: link.id)
        _ = try await BackupService.restoreBackup(repository: repo, from: exported)
        let notesAfter = try await repo.listNotes()
        let linksAfter = try await repo.listQuickLinks()
        let todosAfter = try await repo.listTodos()
        XCTAssertEqual(notesAfter.count, 1)
        XCTAssertEqual(linksAfter.count, 1)
        XCTAssertEqual(todosAfter.count, 1)

        let markdownDir = root.appendingPathComponent("markdown")
        let count = try await MarkdownExporter.exportToDirectory(repository: repo, directory: markdownDir)
        XCTAssertGreaterThan(count, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: markdownDir.appendingPathComponent("notes/未分类").path))
    }

    func testWorldClockOffsetsCrossDayAndDaylightSaving() {
        // 北京 2026-12-31 23:19：首尔已进入次日，洛杉矶仍在当天。
        let winter = ISO8601DateFormatter().date(from: "2026-12-31T15:19:00Z")!
        let winterReadings = WorldClockReading.readings(at: winter)
        XCTAssertEqual(winterReadings.map(\.city), ["北京", "首尔", "洛杉矶"])
        XCTAssertEqual(winterReadings[0].time, "23:19")
        XCTAssertEqual(winterReadings[0].hourOffset, 0)
        XCTAssertEqual(winterReadings[0].dayOffset, 0)
        XCTAssertEqual(winterReadings[1].time, "00:19")
        XCTAssertEqual(winterReadings[1].date, "1月1日 周五")
        XCTAssertEqual(winterReadings[1].hourOffset, 1)
        XCTAssertEqual(winterReadings[1].dayOffset, 1)
        XCTAssertEqual(winterReadings[2].time, "07:19")
        XCTAssertEqual(winterReadings[2].date, "12月31日 周四")
        XCTAssertEqual(winterReadings[2].hourOffset, -16)
        XCTAssertEqual(winterReadings[2].dayOffset, 0)

        // 北美夏令时期间洛杉矶与北京相差 15 小时，且日期回到前一日。
        let summer = ISO8601DateFormatter().date(from: "2026-07-01T04:00:00Z")!
        let summerReadings = WorldClockReading.readings(at: summer)
        XCTAssertEqual(summerReadings[2].time, "21:00")
        XCTAssertEqual(summerReadings[2].date, "6月30日 周二")
        XCTAssertEqual(summerReadings[2].hourOffset, -15)
        XCTAssertEqual(summerReadings[2].dayOffset, -1)
    }

    func testDatabaseRecoversPreRestoreSnapshotWhenMainMissing() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hello-restore-recover-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let mainURL = root.appendingPathComponent("Hello.sqlite3")
        let backupURL = root.appendingPathComponent("Hello.pre-restore-\(UUID().uuidString.lowercased()).sqlite3")
        do {
            let database = try Database(url: backupURL)
            let repo = Repository(database: database)
            _ = try await repo.saveLog(date: "2026-12-31", content: "恢复快照内容", expectedRevision: nil)
            _ = try await database.async { try $0.execute("PRAGMA wal_checkpoint(TRUNCATE);") }
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: backupURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: mainURL.path))

        let recoveredDatabase = try Database(url: mainURL)
        let recoveredRepo = Repository(database: recoveredDatabase)
        let log = try await recoveredRepo.log(date: "2026-12-31")
        XCTAssertEqual(log?.content, "恢复快照内容")
    }

    func testDatabaseFailedRestoreKeepsOriginalData() async throws {
        let (repo, root) = try makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try await repo.saveLog(date: "2026-12-30", content: "原始数据", expectedRevision: nil)
        let badSource = root.appendingPathComponent("bad-backup.sqlite3")
        try Data("not a sqlite database".utf8).write(to: badSource)
        do {
            try await repo.database.replaceDatabase(with: badSource)
            XCTFail("无效备份文件应恢复失败")
        } catch {
            // 预期校验失败
        }
        let log = try await repo.log(date: "2026-12-30")
        XCTAssertEqual(log?.content, "原始数据")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("Hello.sqlite3").path))
    }

    func testDatabaseErrorsDoNotExposeRawSQLiteMessage() async throws {
        let (repo, root) = try makeRepository()
        defer { try? FileManager.default.removeItem(at: root) }
        do {
            _ = try await repo.database.async { db in
                try db.query("SELECT * FROM missing_table;") { $0.text(0) }
            }
            XCTFail("查询不存在的表应失败")
        } catch {
            XCTAssertFalse(error.localizedDescription.contains("no such table"))
            XCTAssertFalse(error.localizedDescription.contains("missing_table"))
            XCTAssertTrue(error.localizedDescription.contains("数据读取失败"))
        }
    }

    func testEditorBridgeSnapshotDecodesSerializedFlushPayload() throws {
        let json = #"{"noteId":"note-1","sessionId":"session-1","seq":7,"revision":3,"html":"<p>内容</p>","dirty":true}"#
        let snapshot = try XCTUnwrap(EditorBridgeSnapshot(json: json))
        XCTAssertEqual(snapshot.noteId, "note-1")
        XCTAssertEqual(snapshot.sessionId, "session-1")
        XCTAssertEqual(snapshot.seq, 7)
        XCTAssertEqual(snapshot.revision, 3)
        XCTAssertEqual(snapshot.html, "<p>内容</p>")
        XCTAssertTrue(snapshot.dirty)
    }
}
