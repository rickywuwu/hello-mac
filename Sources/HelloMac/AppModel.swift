import AppKit
import Foundation
import HelloMacCore
import SwiftUI

enum AppPage: String, CaseIterable, Identifiable {
    case logs
    case calendar
    case notes
    case todos
    case quickLinks

    var id: String { rawValue }

    var title: String {
        switch self {
        case .logs: return "工作小记"
        case .calendar: return "日历"
        case .notes: return "工作笔记"
        case .todos: return "待办"
        case .quickLinks: return "快速打开"
        }
    }

    var symbol: String {
        switch self {
        case .logs: return "text.book.closed"
        case .calendar: return "calendar"
        case .notes: return "note.text"
        case .todos: return "checklist"
        case .quickLinks: return "bolt.fill"
        }
    }
}

/// 应用级共享状态：设置、列表缓存与跨页动作
@MainActor
final class AppModel: ObservableObject {
    let database: Database
    let repository: Repository

    @Published var page: AppPage = .logs
    @Published var themeMode: String = "system"
    @Published var displayName: String = ""
    @Published var quickLinkHotkey: String = QuickLinkModifierOption.default.rawValue
    @Published var backupDirectory: String = defaultBackupDirectory()
    /// 自动保存间隔（秒），默认 10 秒，可在设置中调整为 5/30/60 秒
    @Published var autoSaveInterval: Int = 10

    static let autoSaveIntervalOptions = [5, 10, 30, 60]

    /// 自动保存间隔的展示文案
    static func autoSaveIntervalLabel(_ seconds: Int) -> String {
        seconds == 60 ? "1 分钟" : "\(seconds) 秒"
    }

    @Published var logs: [LogRecord] = []
    @Published var folders: [Folder] = []
    @Published var tags: [NoteTag] = []
    @Published var todos: [TodoItem] = []
    @Published var todoCompletions: [String: Set<String>] = [:]
    @Published var events: [CalendarEvent] = []
    @Published var quickLinks: [QuickLink] = []
    @Published var categoryLaunchGroups: Set<String> = []
    /// 只驱动笔记列表和当前编辑器的外部数据刷新，避免待办/日历写入触发整页重载。
    @Published var notesVersion: Int = 0
    /// 只驱动日历事项发生范围刷新，避免笔记或日志保存触发日期格重算。
    @Published var scheduleVersion: Int = 0
    @Published var pendingNoteId: String?
    @Published var pendingTodoId: String?
    @Published var pendingCalendarDate: String?

    @Published var selectedLogDate: String = DateHelper.todayKey()
    @Published var toastMessage: String?
    @Published var fatalError: String?

    /// 切换页面前用于请求当前编辑器 flush；由笔记页注册
    var flushActiveEditor: (() async -> Bool)?
    /// 恢复备份或外部重载后清除网页编辑器的内存快照
    var resetEditorCaches: (() -> Void)?
    /// 全局快捷键更新回调
    var hotKeyUpdater: ((String) -> Bool)?
    /// 快速打开选中日志/待办/笔记时唤起主窗口
    var onOpenMainWindow: (() -> Void)?
    /// 数据变更后通知提醒调度器重算
    var onDataChanged: (() -> Void)?

    private var toastToken = 0
    private var hasCompletedInitialDataLoad = false

    init(database: Database) {
        self.database = database
        self.repository = Repository(database: database)
        // 便于开发验证：HELLO_START_PAGE=notes 可直接启动到指定页面
        if let raw = ProcessInfo.processInfo.environment["HELLO_START_PAGE"], let startPage = AppPage(rawValue: raw) {
            self.page = startPage
        }
    }

    func bootstrap() async {
        let started = DispatchTime.now().uptimeNanoseconds
        await reloadSettings()
        let settingsDone = DispatchTime.now().uptimeNanoseconds
        await reloadAllData()
        applyTheme()
        notificationPermissionCheck()
        let finished = DispatchTime.now().uptimeNanoseconds
        let totalMs = Int((finished - started) / 1_000_000)
        let settingsMs = Int((settingsDone - started) / 1_000_000)
        let dataMs = Int((finished - settingsDone) / 1_000_000)
        OperationLog.shared.record(module: "启动", action: "完成", durationMs: totalMs, detail: "settings=\(settingsMs)ms data=\(dataMs)ms")
    }

    private func notificationPermissionCheck() {
        // 提醒权限在首次需要时请求；此处仅触发 UI 提示检查由设置页负责
    }

    func reloadAllData() async {
        let started = DispatchTime.now().uptimeNanoseconds
        do {
            async let logsTask = repository.listLogSummaries()
            async let foldersTask = repository.listFolders()
            async let tagsTask = repository.listTags()
            async let todosTask = repository.listTodos()
            async let completionsTask = repository.allTodoCompletions()
            async let eventsTask = repository.listEvents()
            async let quickLinksTask = repository.listQuickLinks()
            logs = try await logsTask
            folders = try await foldersTask
            tags = try await tagsTask
            todos = try await todosTask
            todoCompletions = try await completionsTask
            events = try await eventsTask
            quickLinks = try await quickLinksTask
            // 首次启动由各页面自行完成首次加载，不再递增版本触发笔记页重复重载
            let shouldNotify = hasCompletedInitialDataLoad
            hasCompletedInitialDataLoad = true
            if shouldNotify {
                notesVersion += 1
                scheduleVersion += 1
            }
            onDataChanged?()
            let durationMs = Int((DispatchTime.now().uptimeNanoseconds - started) / 1_000_000)
            OperationLog.shared.recordIfNeeded(module: "数据", action: "加载全部", durationMs: durationMs, thresholdMs: 150)
        } catch {
            hasCompletedInitialDataLoad = true
            let durationMs = Int((DispatchTime.now().uptimeNanoseconds - started) / 1_000_000)
            OperationLog.shared.record(module: "数据", action: "加载全部", durationMs: durationMs, error: error.localizedDescription)
            fatalError = error.localizedDescription
        }
    }

    func reloadSettings() async {
        do {
            let settings = try await repository.allSettings()
            themeMode = settings["theme"] ?? "system"
            displayName = settings["displayName"] ?? ""
            let storedQuickLinkHotkey = settings["quickLinkHotkey"]
            quickLinkHotkey = QuickLinkModifierOption.normalizedRaw(storedQuickLinkHotkey)
            if quickLinkHotkey != storedQuickLinkHotkey {
                try? await repository.setSetting("quickLinkHotkey", value: quickLinkHotkey)
            }
            backupDirectory = settings["backupDirectory"] ?? defaultBackupDirectory()
            let interval = Int(settings["autoSaveInterval"] ?? "") ?? 10
            autoSaveInterval = Self.autoSaveIntervalOptions.contains(interval) ? interval : 10
            let launchRaw = settings["quickLinkCategoryLaunch"] ?? "[]"
            if let data = launchRaw.data(using: .utf8), let list = try? JSONDecoder().decode([String].self, from: data) {
                categoryLaunchGroups = Set(list)
            } else {
                categoryLaunchGroups = []
            }
        } catch {
            OperationLog.shared.record(module: "设置", action: "读取设置", error: error.localizedDescription)
            showToast("读取设置失败")
        }
    }

    // MARK: - 主题

    func applyTheme() {
        switch themeMode {
        case "light":
            NSApp.appearance = NSAppearance(named: .aqua)
        case "dark":
            NSApp.appearance = NSAppearance(named: .darkAqua)
        default:
            NSApp.appearance = nil
        }
    }

    func setThemeMode(_ mode: String) async {
        themeMode = mode
        applyTheme()
        try? await repository.setSetting("theme", value: mode)
    }

    func cycleTheme() async {
        let next: String
        switch themeMode {
        case "system": next = "light"
        case "light": next = "dark"
        default: next = "system"
        }
        await setThemeMode(next)
    }

    var effectiveIsDark: Bool {
        if themeMode == "dark" { return true }
        if themeMode == "light" { return false }
        return NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    // MARK: - 轻提示

    func showToast(_ message: String) {
        toastMessage = message
        toastToken += 1
        let token = toastToken
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            if let self, self.toastToken == token {
                self.toastMessage = nil
            }
        }
    }

    // MARK: - 设置写入

    func setDisplayName(_ value: String) async {
        displayName = value
        try? await repository.setSetting("displayName", value: value)
    }

    func setBackupDirectory(_ path: String) async {
        backupDirectory = path
        try? await repository.setSetting("backupDirectory", value: path)
    }

    func setQuickLinkHotkey(_ value: String) async -> Bool {
        let previous = quickLinkHotkey
        guard hotKeyUpdater?(value) ?? false else {
            quickLinkHotkey = previous
            return false
        }
        quickLinkHotkey = value
        try? await repository.setSetting("quickLinkHotkey", value: value)
        return true
    }

    /// 更新自动保存间隔并持久化到设置表
    func setAutoSaveInterval(_ seconds: Int) async {
        let value = Self.autoSaveIntervalOptions.contains(seconds) ? seconds : 10
        autoSaveInterval = value
        try? await repository.setSetting("autoSaveInterval", value: String(value))
    }

    // MARK: - 日志

    func saveLog(date: String, content: String, html: String, expectedRevision: Int?) async throws -> LogRecord {
        let saved = try await repository.saveLog(date: date, content: content, html: html, expectedRevision: expectedRevision)
        // 常驻列表只保留摘要字段，避免把全部富文本正文长期留在内存
        var cached = saved
        cached.html = ""
        if let index = logs.firstIndex(where: { $0.date == date }) {
            if saved.content.isEmpty { logs.remove(at: index) } else { logs[index] = cached }
        } else if !saved.content.isEmpty {
            logs.insert(cached, at: 0)
            logs.sort { $0.date > $1.date }
        }
        return saved
    }

    // MARK: - 目录与标签

    func createFolder(_ name: String) async throws {
        _ = try await repository.createFolder(name: name)
        folders = try await repository.listFolders()
    }

    func deleteFolder(_ id: String) async throws {
        try await repository.deleteFolder(id: id)
        folders = try await repository.listFolders()
    }

    func createTag(_ name: String) async throws {
        _ = try await repository.createTag(name: name)
        tags = try await repository.listTags()
    }

    func deleteTag(_ id: String) async throws {
        try await repository.deleteTag(id: id)
        tags = try await repository.listTags()
    }

    // MARK: - 笔记

    func createNote(title: String, folderId: String?, tagIds: [String], html: String = "<p><br></p>") async throws -> NoteDetail {
        try await repository.createNote(title: title, folderId: folderId, tagIds: tagIds, html: html)
    }

    func saveNote(id: String, title: String, folderId: String?, tagIds: [String], html: String, expectedRevision: Int) async throws -> NoteDetail {
        try await repository.saveNote(id: id, title: title, folderId: folderId, tagIds: tagIds, html: html, expectedRevision: expectedRevision)
    }

    func deleteNote(_ id: String) async throws {
        try await repository.deleteNote(id: id)
    }

    func saveNoteAsset(noteId: String, data: Data, mime: String, name: String) async throws -> String {
        try await repository.saveNoteAsset(noteId: noteId, data: data, mime: mime, name: name)
    }

    // MARK: - 待办

    /// 待办/日程写入后同步递增数据版本，让日历等页面及时刷新日期格标记与当日列表
    private func notifyScheduleChanged() {
        scheduleVersion += 1
        onDataChanged?()
    }

    /// 请求提醒调度器重新同步系统通知排期（例如用户刚授予通知权限后）
    func refreshReminders() {
        onDataChanged?()
    }

    func saveTodo(_ todo: TodoItem) async throws -> TodoItem {
        let saved = try await repository.saveTodo(todo)
        todos = try await repository.listTodos()
        todoCompletions = try await repository.allTodoCompletions()
        notifyScheduleChanged()
        return saved
    }

    func deleteTodo(_ id: String) async throws {
        try await repository.deleteTodo(id: id)
        todos = try await repository.listTodos()
        todoCompletions = try await repository.allTodoCompletions()
        notifyScheduleChanged()
    }

    func toggleTodo(todoId: String, occurrenceDate: String, completed: Bool) async throws {
        try await repository.toggleTodoOccurrence(todoId: todoId, occurrenceDate: occurrenceDate, completed: completed)
        todos = try await repository.listTodos()
        todoCompletions = try await repository.allTodoCompletions()
        notifyScheduleChanged()
    }

    // MARK: - 日程

    func saveEvent(_ event: CalendarEvent) async throws -> CalendarEvent {
        let saved = try await repository.saveEvent(event)
        events = try await repository.listEvents()
        notifyScheduleChanged()
        return saved
    }

    func deleteEvent(_ id: String) async throws {
        try await repository.deleteEvent(id: id)
        events = try await repository.listEvents()
        notifyScheduleChanged()
    }

    // MARK: - 快捷链接

    func saveQuickLink(_ link: QuickLink) async throws -> QuickLink {
        let saved = try await repository.saveQuickLink(link)
        quickLinks = try await repository.listQuickLinks()
        return saved
    }

    func deleteQuickLink(_ id: String) async throws {
        try await repository.deleteQuickLink(id: id)
        quickLinks = try await repository.listQuickLinks()
    }

    func reorderQuickLinks(_ orderedIDs: [String]) async throws {
        try await repository.reorderQuickLinks(orderedIDs: orderedIDs)
        quickLinks = try await repository.listQuickLinks()
    }

    /// 按网页快开配置打开单个 URL，指定浏览器不存在时自动回退系统默认浏览器
    private func openQuickLinkURL(_ url: URL, bundleId: String) -> Bool {
        if !bundleId.isEmpty, let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) {
            NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration()) { _, error in
                if error != nil {
                    _ = NSWorkspace.shared.open(url)
                }
            }
            return true
        }
        return NSWorkspace.shared.open(url)
    }

    func openQuickLink(_ link: QuickLink, query: String? = nil) async throws {
        let urls = TextUtilities.resolveQuickLinkURLs(link, query: query)
        guard !urls.isEmpty else {
            throw HelloError("网址无效")
        }
        var opened = 0
        for url in urls {
            if openQuickLinkURL(url, bundleId: link.openAppBundleId) {
                opened += 1
            }
        }
        guard opened > 0 else {
            throw HelloError("无法打开链接，请检查系统默认浏览器")
        }
        try? await repository.markQuickLinkOpened(id: link.id)
        quickLinks = try await repository.listQuickLinks()
    }

    func openQuickLinkGroup(_ group: String) async {
        let targets = quickLinks.filter { $0.group == group && $0.enabled }
        guard !targets.isEmpty else {
            showToast("该分类下没有启用的网站")
            return
        }
        var opened = 0
        for link in targets {
            let urls = TextUtilities.resolveQuickLinkURLs(link)
            var linkOpened = false
            for url in urls where openQuickLinkURL(url, bundleId: link.openAppBundleId) {
                opened += 1
                linkOpened = true
            }
            if linkOpened {
                try? await repository.markQuickLinkOpened(id: link.id)
            }
        }
        quickLinks = (try? await repository.listQuickLinks()) ?? quickLinks
        showToast(opened > 0 ? "已打开 \(opened) 个网页" : "没有可打开的网页")
    }

    func setCategoryLaunch(group: String, enabled: Bool) async {
        guard !group.isEmpty else { return }
        if enabled {
            categoryLaunchGroups.insert(group)
        } else {
            categoryLaunchGroups.remove(group)
        }
        if let data = try? JSONEncoder().encode(Array(categoryLaunchGroups).sorted()),
           let raw = String(data: data, encoding: .utf8) {
            try? await repository.setSetting("quickLinkCategoryLaunch", value: raw)
        }
    }

    func openLogFromQuickSearch(date: String) {
        selectedLogDate = date
        page = .logs
        onOpenMainWindow?()
    }

    func openNoteFromQuickSearch(id: String) {
        pendingNoteId = id
        page = .notes
        onOpenMainWindow?()
    }

    func openTodoFromQuickSearch(id: String) {
        pendingTodoId = id
        page = .todos
        onOpenMainWindow?()
    }

    func openScheduledItem(itemType: String, itemId: String, occurrenceDate: String) {
        if itemType == CalendarItemKind.todo.rawValue {
            pendingTodoId = itemId
            page = .todos
        } else {
            pendingCalendarDate = occurrenceDate
            page = .calendar
        }
        onOpenMainWindow?()
    }

    // MARK: - 备份导出

    func exportFullBackup() async throws -> URL {
        let started = DispatchTime.now().uptimeNanoseconds
        do {
            if let flush = flushActiveEditor {
                guard await flush() else {
                    throw HelloError("当前笔记尚未保存，已取消导出")
                }
            }
            let url = try await BackupService.exportSnapshot(repository: repository, to: URL(fileURLWithPath: backupDirectory, isDirectory: true))
            let durationMs = Int((DispatchTime.now().uptimeNanoseconds - started) / 1_000_000)
            OperationLog.shared.recordIfNeeded(module: "备份", action: "导出完整备份", durationMs: durationMs, thresholdMs: 300)
            return url
        } catch {
            OperationLog.shared.record(module: "备份", action: "导出完整备份", durationMs: Int((DispatchTime.now().uptimeNanoseconds - started) / 1_000_000), error: error.localizedDescription)
            throw error
        }
    }

    func exportMarkdownArchive() async throws -> URL {
        let started = DispatchTime.now().uptimeNanoseconds
        do {
            if let flush = flushActiveEditor {
                guard await flush() else {
                    throw HelloError("当前笔记尚未保存，已取消导出")
                }
            }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let root = URL(fileURLWithPath: backupDirectory, isDirectory: true)
                .appendingPathComponent("导出文档-\(formatter.string(from: Date()))", isDirectory: true)
            _ = try await MarkdownExporter.exportToDirectory(repository: repository, directory: root)
            let durationMs = Int((DispatchTime.now().uptimeNanoseconds - started) / 1_000_000)
            OperationLog.shared.recordIfNeeded(module: "备份", action: "导出文档", durationMs: durationMs, thresholdMs: 300)
            return root
        } catch {
            OperationLog.shared.record(module: "备份", action: "导出文档", durationMs: Int((DispatchTime.now().uptimeNanoseconds - started) / 1_000_000), error: error.localizedDescription)
            throw error
        }
    }

    func restoreBackup(from folder: URL) async throws -> BackupManifest {
        let started = DispatchTime.now().uptimeNanoseconds
        do {
            if let flush = flushActiveEditor {
                guard await flush() else {
                    throw HelloError("当前笔记尚未保存，已取消恢复")
                }
            }
            let manifest = try await BackupService.restoreBackup(repository: repository, from: folder)
            await NoteSnapshotStore.shared.removeAll()
            await NoteDraftStore.shared.removeAll()
            resetEditorCaches?()
            await reloadSettings()
            await reloadAllData()
            applyTheme()
            let durationMs = Int((DispatchTime.now().uptimeNanoseconds - started) / 1_000_000)
            OperationLog.shared.recordIfNeeded(module: "备份", action: "恢复备份", durationMs: durationMs, detail: "notes=\(manifest.notes) logs=\(manifest.logs)", thresholdMs: 300)
            return manifest
        } catch {
            OperationLog.shared.record(module: "备份", action: "恢复备份", durationMs: Int((DispatchTime.now().uptimeNanoseconds - started) / 1_000_000), error: error.localizedDescription)
            throw error
        }
    }
}
