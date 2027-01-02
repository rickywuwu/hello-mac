import AppKit
import Foundation
import HelloMacCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class NotesViewModel: ObservableObject {
    let model: AppModel
    let editor: EditorController

    @Published var notes: [NoteSummary] = []
    @Published var total = 0
    @Published var query = ""
    @Published var folderFilter: FolderFilter = .all
    @Published var selectedTagId: String? = nil
    @Published var selectedNote: NoteDetail?
    @Published var title = ""
    @Published var selectedFolderId: String? = nil
    @Published var selectedTagIds: Set<String> = []
    @Published var saveStatus = "自动保存"
    @Published var saveState = HelloEditorSaveState.idle
    @Published var loadingNotes = false
    @Published var loadingNote = false
    @Published var conflictMessage: String?
    @Published var errorMessage: String?

    private var searchTask: Task<Void, Never>?
    private var refreshGeneration = 0
    private var metadataTask: Task<Void, Never>?
    private var selectionTask: Task<Void, Never>?
    private var pendingSelection: (summary: NoteSummary, generation: Int)?
    private var selectionGeneration = 0
    private var loaded = false
    private var detailCache: [String: NoteDetail] = [:]
    private var detailCacheOrder: [String] = []
    private let detailCacheLimit = 8

    init(model: AppModel) {
        self.model = model
        self.editor = EditorController(repository: model.repository)
        self.editor.setAutoSaveInterval(model.autoSaveInterval)
        editor.saveHandler = { [weak self] noteId, html, expectedRevision, seq, sessionId in
            guard let self else { return EditorSaveResult(ok: false, revision: nil, error: "页面已关闭", isConflict: false) }
            return await self.saveFromEditor(noteId: noteId, html: html, expectedRevision: expectedRevision, seq: seq, sessionId: sessionId)
        }
        editor.onLoaded = { [weak self] _ in
            self?.saveStatus = "已打开"
            self?.saveState = .saved
        }
        editor.onDraftRestored = { [weak self] _ in
            self?.saveStatus = "已恢复未保存草稿"
            self?.saveState = .saving
        }
        editor.onBridgeError = { [weak self] message in
            self?.errorMessage = message
        }
        editor.onRequestImage = { [weak self] in
            self?.chooseImage()
        }
    }

    var folders: [Folder] { model.folders }
    var tags: [NoteTag] { model.tags }

    func bootstrapIfNeeded() async {
        guard !loaded else { return }
        loaded = true
        editor.setTheme(model.effectiveIsDark ? "dark" : "light")
        await refreshNotes()
        if selectedNote == nil, let first = notes.first {
            await selectNote(first)
        }
    }

    func reloadAfterDataChange() async {
        selectionGeneration += 1
        pendingSelection = nil
        if let previous = selectionTask {
            _ = await previous.value
        }
        editor.clearSnapshotCache()
        selectedNote = nil
        editor.unload()
        clearDetailCache()
        title = ""
        selectedFolderId = nil
        selectedTagIds = []
        conflictMessage = nil
        await refreshNotes()
        if let first = notes.first { await selectNote(first) }
    }

    private func cachedDetail(for id: String) -> NoteDetail? {
        guard let detail = detailCache[id] else { return nil }
        detailCacheOrder.removeAll { $0 == id }
        detailCacheOrder.append(id)
        return detail
    }

    private func storeDetail(_ detail: NoteDetail) {
        let id = detail.summary.id
        let htmlBytes = detail.html.utf8.count
        guard htmlBytes <= 4 * 1024 * 1024 else {
            removeCachedDetail(id)
            return
        }
        detailCache[id] = detail
        detailCacheOrder.removeAll { $0 == id }
        detailCacheOrder.append(id)
        while detailCacheOrder.count > detailCacheLimit {
            let evicted = detailCacheOrder.removeFirst()
            detailCache.removeValue(forKey: evicted)
        }
        var totalBytes = detailCache.values.reduce(0) { $0 + $1.html.utf8.count }
        while totalBytes > 8 * 1024 * 1024, detailCacheOrder.count > 1 {
            let evicted = detailCacheOrder.removeFirst()
            if let removed = detailCache.removeValue(forKey: evicted) {
                totalBytes -= removed.html.utf8.count
            }
        }
    }

    private func removeCachedDetail(_ id: String) {
        detailCache.removeValue(forKey: id)
        detailCacheOrder.removeAll { $0 == id }
    }

    private func clearDetailCache() {
        detailCache.removeAll()
        detailCacheOrder.removeAll()
    }

    private func editorRestorePayload(for detail: NoteDetail) async -> (snapshot: String?, draft: NoteDraft?) {
        let fingerprint = NoteSnapshotStore.fingerprint(detail.html)
        if let draft = await NoteDraftStore.shared.load(
            noteId: detail.summary.id,
            revision: detail.summary.revision,
            baseFingerprint: fingerprint
        ) {
            return (nil, draft)
        }
        let snapshot = await NoteSnapshotStore.shared.load(
            noteId: detail.summary.id,
            revision: detail.summary.revision,
            fingerprint: fingerprint
        )
        return (snapshot, nil)
    }

    func applyTheme() {
        editor.setTheme(model.effectiveIsDark ? "dark" : "light")
    }

    func scheduleSearch() {
        searchTask?.cancel()
        refreshGeneration += 1
        let generation = refreshGeneration
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 220_000_000)
            guard !Task.isCancelled else { return }
            await refreshNotes(generation: generation)
        }
    }

    func refreshNotes(append: Bool = false, generation: Int? = nil) async {
        let started = DispatchTime.now().uptimeNanoseconds
        let queryAtStart = query
        let folderAtStart = folderFilter
        let tagAtStart = selectedTagId
        let isCurrent = {
            (generation == nil || generation == self.refreshGeneration)
                && self.query == queryAtStart
                && self.folderFilter == folderAtStart
                && self.selectedTagId == tagAtStart
        }
        if !append { loadingNotes = true }
        defer {
            if isCurrent() {
                loadingNotes = false
            }
        }
        do {
            if !append {
                async let countTask = model.repository.countNotes(query: queryAtStart, filter: folderAtStart, tagId: tagAtStart)
                async let listTask = model.repository.listNotes(query: queryAtStart, filter: folderAtStart, tagId: tagAtStart, limit: 120, offset: 0)
                let count = try await countTask
                let list = try await listTask
                guard isCurrent() else { return }
                total = count
                notes = list
            } else {
                let more = try await model.repository.listNotes(query: queryAtStart, filter: folderAtStart, tagId: tagAtStart, limit: 120, offset: notes.count)
                guard isCurrent() else { return }
                let existing = Set(notes.map(\.id))
                notes.append(contentsOf: more.filter { !existing.contains($0.id) })
            }
            let durationMs = Int((DispatchTime.now().uptimeNanoseconds - started) / 1_000_000)
            OperationLog.shared.recordIfNeeded(module: "笔记", action: append ? "加载更多" : "加载列表", durationMs: durationMs, thresholdMs: 150)
        } catch {
            guard isCurrent() else { return }
            OperationLog.shared.record(module: "笔记", action: append ? "加载更多" : "加载列表", durationMs: Int((DispatchTime.now().uptimeNanoseconds - started) / 1_000_000), error: error.localizedDescription)
            errorMessage = error.localizedDescription
        }
    }

    func loadMore() async {
        guard notes.count < total else { return }
        await refreshNotes(append: true)
    }

    func selectFolderFilter(_ filter: FolderFilter) async {
        searchTask?.cancel()
        refreshGeneration += 1
        folderFilter = filter
        await refreshNotes()
    }

    func selectTagFilter(_ tagId: String?) async {
        searchTask?.cancel()
        refreshGeneration += 1
        selectedTagId = tagId
        await refreshNotes()
    }

    func selectNote(_ summary: NoteSummary) async {
        if selectedNote?.summary.id == summary.id {
            // 点回当前笔记时取消尚未完成的切换请求
            selectionGeneration += 1
            pendingSelection = nil
            loadingNote = false
            return
        }
        selectionGeneration += 1
        let generation = selectionGeneration
        // 只保留最后一次点击。正在 flush 的旧笔记不会被强行取消，但不会再把中间笔记加载进编辑器。
        pendingSelection = (summary, generation)
        guard selectionTask == nil else { return }
        let task = Task { [weak self] in
            guard let self else { return }
            await self.runSelectionWorker()
        }
        selectionTask = task
        await task.value
    }

    private func runSelectionWorker() async {
        defer { selectionTask = nil }
        while let request = pendingSelection {
            pendingSelection = nil
            await performSelectNote(request.summary, generation: request.generation)
        }
    }

    private func performSelectNote(_ summary: NoteSummary, generation: Int) async {
        let started = DispatchTime.now().uptimeNanoseconds
        guard generation == selectionGeneration else { return }
        if selectedNote?.summary.id == summary.id { return }
        loadingNote = true
        defer {
            if generation == selectionGeneration {
                loadingNote = false
            }
        }
        let cached = cachedDetail(for: summary.id)
        var fetchTask: Task<NoteDetail?, Error>?
        if cached == nil {
            let repository = model.repository
            let noteID = summary.id
            // 与旧笔记 flush 并行读取下一条笔记，减少切换等待
            fetchTask = Task { try await repository.getNote(id: noteID) }
        }
        guard await flushAll() else {
            fetchTask?.cancel()
            return
        }
        guard generation == selectionGeneration else {
            fetchTask?.cancel()
            return
        }
        do {
            let detail: NoteDetail
            if let cached {
                detail = cached
            } else {
                guard let loaded = try await fetchTask?.value else {
                    if generation == selectionGeneration {
                        errorMessage = "笔记不存在或已被删除"
                        await refreshNotes()
                    }
                    return
                }
                detail = loaded
            }
            guard generation == selectionGeneration else { return }
            let restore = await editorRestorePayload(for: detail)
            guard generation == selectionGeneration else { return }
            storeDetail(detail)
            selectedNote = detail
            title = detail.summary.title
            selectedFolderId = detail.summary.folderId
            selectedTagIds = Set(detail.summary.tags.map(\.id))
            conflictMessage = nil
            saveStatus = "已打开"
            saveState = .saved
            let durationMs = Int((DispatchTime.now().uptimeNanoseconds - started) / 1_000_000)
            OperationLog.shared.recordIfNeeded(
                module: "笔记",
                action: "打开",
                durationMs: durationMs,
                detail: "note=\(String(detail.summary.id.prefix(8))) cache=\(cached != nil ? "yes" : "no") snapshot=\(restore.snapshot != nil ? "yes" : "no") draft=\(restore.draft != nil ? "yes" : "no")",
                thresholdMs: 150
            )
            editor.load(note: detail, theme: model.effectiveIsDark ? "dark" : "light", snapshot: restore.snapshot, draft: restore.draft)
        } catch {
            guard generation == selectionGeneration else { return }
            OperationLog.shared.record(module: "笔记", action: "打开", durationMs: Int((DispatchTime.now().uptimeNanoseconds - started) / 1_000_000), error: error.localizedDescription, detail: "note=\(String(summary.id.prefix(8)))")
            errorMessage = error.localizedDescription
        }
    }

    func openNote(id: String) async {
        selectionGeneration += 1
        let generation = selectionGeneration
        pendingSelection = nil
        if let previous = selectionTask {
            _ = await previous.value
        }
        guard generation == selectionGeneration else { return }
        guard await flushAll() else { return }
        guard generation == selectionGeneration else { return }
        do {
            let detail: NoteDetail
            if let cached = cachedDetail(for: id) {
                detail = cached
            } else {
                guard let loaded = try await model.repository.getNote(id: id) else {
                    errorMessage = "笔记不存在或已被删除"
                    return
                }
                detail = loaded
                storeDetail(detail)
            }
            if selectedNote?.summary.id == id { return }
            let shouldRefreshList = !query.isEmpty || folderFilter != .all || selectedTagId != nil
            query = ""
            folderFilter = .all
            selectedTagId = nil
            // 快速打开通常已经处于“全部笔记、无搜索”的列表状态，
            // 不再为同一份列表重复执行 count + list 两次查询。
            if shouldRefreshList {
                await refreshNotes()
            }
            guard generation == selectionGeneration else { return }
            let restore = await editorRestorePayload(for: detail)
            guard generation == selectionGeneration else { return }
            selectedNote = detail
            title = detail.summary.title
            selectedFolderId = detail.summary.folderId
            selectedTagIds = Set(detail.summary.tags.map(\.id))
            conflictMessage = nil
            saveStatus = "已打开"
            saveState = .saved
            editor.load(note: detail, theme: model.effectiveIsDark ? "dark" : "light", snapshot: restore.snapshot, draft: restore.draft)
        } catch {
            guard generation == selectionGeneration else { return }
            OperationLog.shared.record(module: "笔记", action: "定位打开", error: error.localizedDescription, detail: "note=\(String(id.prefix(8)))")
            errorMessage = error.localizedDescription
        }
    }

    func createNote() async {
        guard await flushAll() else { return }
        let folderId: String?
        switch folderFilter {
        case .folder(let id): folderId = id
        default: folderId = nil
        }
        do {
            let created = try await model.createNote(title: "", folderId: folderId, tagIds: [])
            storeDetail(created)
            await refreshNotes()
            selectedNote = nil
            await selectNote(created.summary)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteCurrentNote() async {
        guard let note = selectedNote else { return }
        let id = note.summary.id
        do {
            try await model.deleteNote(id)
            removeCachedDetail(id)
            await NoteSnapshotStore.shared.remove(noteId: id)
            await NoteDraftStore.shared.remove(noteId: id)
            selectedNote = nil
            editor.unload()
            title = ""
            selectedFolderId = nil
            selectedTagIds = []
            conflictMessage = nil
            await refreshNotes()
            if let first = notes.first { await selectNote(first) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// 同步自动保存间隔设置到网页编辑器
    func applyAutoSaveInterval() {
        editor.setAutoSaveInterval(model.autoSaveInterval)
    }

    func scheduleMetadataSave() {
        metadataTask?.cancel()
        let interval = max(1, model.autoSaveInterval)
        metadataTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(interval) * 1_000_000_000)
            guard !Task.isCancelled else { return }
            await saveMetadataIfNeeded()
        }
    }

    func saveMetadataIfNeeded(flushEditor: Bool = true) async {
        if flushEditor {
            _ = await editor.flush()
        }
        guard let current = selectedNote else { return }
        let currentTagIDs = Set(current.summary.tags.map(\.id))
        let changed = current.summary.title != title
            || current.summary.folderId != selectedFolderId
            || currentTagIDs != selectedTagIds
        guard changed else { return }
        let started = DispatchTime.now().uptimeNanoseconds
        do {
            saveState = .saving
            saveStatus = "正在保存…"
            let saved = try await model.saveNote(
                id: current.summary.id,
                title: title,
                folderId: selectedFolderId,
                tagIds: Array(selectedTagIds),
                html: current.html,
                expectedRevision: current.summary.revision
            )
            selectedNote = saved
            storeDetail(saved)
            saveState = .saved
            saveStatus = "已保存 \(DateHelper.timeOfDay(from: DateHelper.dateFromISO(saved.summary.updatedAt) ?? Date()))"
            updateSummary(saved.summary)
            OperationLog.shared.recordIfNeeded(module: "笔记", action: "保存标题与标签", durationMs: Int((DispatchTime.now().uptimeNanoseconds - started) / 1_000_000), detail: "note=\(String(current.summary.id.prefix(8)))", thresholdMs: 250)
        } catch is SaveConflictError {
            OperationLog.shared.record(module: "笔记", action: "保存标题与标签", durationMs: Int((DispatchTime.now().uptimeNanoseconds - started) / 1_000_000), error: "内容冲突", detail: "note=\(String(current.summary.id.prefix(8)))")
            saveState = .error
            saveStatus = "内容已更新"
            conflictMessage = "笔记已在其他窗口更新。"
        } catch {
            OperationLog.shared.record(module: "笔记", action: "保存标题与标签", durationMs: Int((DispatchTime.now().uptimeNanoseconds - started) / 1_000_000), error: error.localizedDescription, detail: "note=\(String(current.summary.id.prefix(8)))")
            saveState = .error
            saveStatus = "保存失败"
            errorMessage = error.localizedDescription
        }
    }

    func toggleTag(_ tagId: String) {
        if selectedTagIds.contains(tagId) { selectedTagIds.remove(tagId) } else { selectedTagIds.insert(tagId) }
        scheduleMetadataSave()
    }

    func setFolder(_ folderId: String?) {
        selectedFolderId = folderId
        scheduleMetadataSave()
    }

    private func updateSummary(_ summary: NoteSummary) {
        if let index = notes.firstIndex(where: { $0.id == summary.id }) {
            notes[index] = summary
            notes.sort { $0.updatedAt > $1.updatedAt }
        }
    }

    private func saveFromEditor(noteId: String, html: String, expectedRevision: Int, seq: Int, sessionId: String) async -> EditorSaveResult {
        guard selectedNote?.summary.id == noteId else {
            return EditorSaveResult(ok: false, revision: nil, error: "笔记已切换", isConflict: false)
        }
        let started = DispatchTime.now().uptimeNanoseconds
        saveState = .saving
        saveStatus = "正在保存…"
        do {
            let saved = try await model.saveNote(
                id: noteId,
                title: title,
                folderId: selectedFolderId,
                tagIds: Array(selectedTagIds),
                html: html,
                expectedRevision: expectedRevision
            )
            selectedNote = saved
            storeDetail(saved)
            updateSummary(saved.summary)
            saveState = .saved
            saveStatus = "已保存 \(DateHelper.timeOfDay(from: DateHelper.dateFromISO(saved.summary.updatedAt) ?? Date()))"
            OperationLog.shared.recordIfNeeded(module: "笔记", action: "保存正文", durationMs: Int((DispatchTime.now().uptimeNanoseconds - started) / 1_000_000), detail: "note=\(String(noteId.prefix(8)))", thresholdMs: 300)
            return EditorSaveResult(ok: true, revision: saved.summary.revision, error: nil, isConflict: false)
        } catch is SaveConflictError {
            OperationLog.shared.record(module: "笔记", action: "保存正文", durationMs: Int((DispatchTime.now().uptimeNanoseconds - started) / 1_000_000), error: "内容冲突", detail: "note=\(String(noteId.prefix(8)))")
            saveState = .error
            saveStatus = "内容已更新"
            conflictMessage = "笔记已在其他窗口更新，草稿仍保留在编辑器中。"
            return EditorSaveResult(ok: false, revision: nil, error: "内容已更新", isConflict: true)
        } catch {
            OperationLog.shared.record(module: "笔记", action: "保存正文", durationMs: Int((DispatchTime.now().uptimeNanoseconds - started) / 1_000_000), error: error.localizedDescription, detail: "note=\(String(noteId.prefix(8)))")
            saveState = .error
            saveStatus = "保存失败"
            errorMessage = error.localizedDescription
            return EditorSaveResult(ok: false, revision: nil, error: error.localizedDescription, isConflict: false)
        }
    }

    func saveAsCopy() async {
        guard let current = selectedNote else { return }
        let html = await editor.snapshotHTML() ?? current.html
        do {
            let copyTitle = current.summary.displayTitle + " 副本"
            let created = try await model.createNote(title: copyTitle, folderId: selectedFolderId, tagIds: Array(selectedTagIds), html: html)
            storeDetail(created)
            conflictMessage = nil
            await refreshNotes()
            selectedNote = nil
            await selectNote(created.summary)
            model.showToast("已另存为副本")
        } catch {
            OperationLog.shared.record(module: "笔记", action: "另存为副本", error: error.localizedDescription)
            errorMessage = error.localizedDescription
        }
    }

    func reloadFromDatabaseDiscardingDraft() async {
        guard let id = selectedNote?.summary.id else { return }
        conflictMessage = nil
        selectedNote = nil
        if let detail = try? await model.repository.getNote(id: id) {
            storeDetail(detail)
            let restore = await editorRestorePayload(for: detail)
            selectedNote = detail
            title = detail.summary.title
            selectedFolderId = detail.summary.folderId
            selectedTagIds = Set(detail.summary.tags.map(\.id))
            editor.load(note: detail, theme: model.effectiveIsDark ? "dark" : "light", snapshot: restore.snapshot, draft: restore.draft)
            saveStatus = "已重新载入"
            saveState = .saved
        }
    }

    func insertImage(from url: URL) async {
        do {
            let data = try Data(contentsOf: url)
            let ext = url.pathExtension.lowercased()
            let mime: String
            switch ext {
            case "png": mime = "image/png"
            case "jpg", "jpeg": mime = "image/jpeg"
            case "gif": mime = "image/gif"
            case "webp": mime = "image/webp"
            case "heic": mime = "image/heic"
            default: mime = "image/png"
            }
            try await editor.insertImage(data: data, mime: mime, name: url.lastPathComponent)
            guard await editor.flush() else { return }
            if let current = selectedNote {
                let ids = Set(TextUtilities.extractAssetIDs(from: current.html))
                try? await model.repository.pruneUnreferencedAssets(noteId: current.summary.id, keepIDs: ids)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func chooseImage() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { [weak self] in
            await self?.insertImage(from: url)
        }
    }

    func flushAll() async -> Bool {
        let ok = await editor.flush()
        if ok {
            // 正文刚已完成 flush，元数据保存无需再次向编辑器取快照
            await saveMetadataIfNeeded(flushEditor: false)
        }
        return ok
    }

    func addFolder(_ name: String) async {
        do { try await model.createFolder(name) }
        catch { errorMessage = error.localizedDescription }
    }

    func deleteFolder(_ id: String) async {
        do {
            try await model.deleteFolder(id)
            if case .folder(let current) = folderFilter, current == id {
                folderFilter = .all
                await refreshNotes()
            }
        } catch { errorMessage = error.localizedDescription }
    }

    func addTag(_ name: String) async {
        do { _ = try await model.createTag(name) }
        catch { errorMessage = error.localizedDescription }
    }

    func deleteTag(_ id: String) async {
        do {
            try await model.deleteTag(id)
            if selectedTagId == id {
                selectedTagId = nil
                await refreshNotes()
            }
            if let current = selectedNote {
                selectedTagIds.remove(id)
                _ = current
            }
        } catch { errorMessage = error.localizedDescription }
    }
}
