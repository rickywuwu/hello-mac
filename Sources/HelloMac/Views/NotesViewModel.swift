import AppKit
import Foundation
import HelloMacCore
import SwiftUI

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
    @Published var saveState = "idle"
    @Published var loadingNotes = false
    @Published var loadingNote = false
    @Published var conflictMessage: String?
    @Published var errorMessage: String?

    private var searchTask: Task<Void, Never>?
    private var metadataTask: Task<Void, Never>?
    private var loaded = false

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
            self?.saveState = "saved"
        }
        editor.onBridgeError = { [weak self] message in
            self?.errorMessage = message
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
        selectedNote = nil
        editor.unload()
        title = ""
        selectedFolderId = nil
        selectedTagIds = []
        conflictMessage = nil
        await refreshNotes()
        if let first = notes.first { await selectNote(first) }
    }

    func applyTheme() {
        editor.setTheme(model.effectiveIsDark ? "dark" : "light")
    }

    func scheduleSearch() {
        searchTask?.cancel()
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 220_000_000)
            guard !Task.isCancelled else { return }
            await refreshNotes()
        }
    }

    func refreshNotes(append: Bool = false) async {
        if !append { loadingNotes = true }
        defer { loadingNotes = false }
        do {
            if !append {
                async let countTask = model.repository.countNotes(query: query, filter: folderFilter, tagId: selectedTagId)
                async let listTask = model.repository.listNotes(query: query, filter: folderFilter, tagId: selectedTagId, limit: 120, offset: 0)
                total = try await countTask
                notes = try await listTask
            } else {
                let more = try await model.repository.listNotes(query: query, filter: folderFilter, tagId: selectedTagId, limit: 120, offset: notes.count)
                let existing = Set(notes.map(\.id))
                notes.append(contentsOf: more.filter { !existing.contains($0.id) })
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadMore() async {
        guard notes.count < total else { return }
        await refreshNotes(append: true)
    }

    func selectFolderFilter(_ filter: FolderFilter) async {
        folderFilter = filter
        await refreshNotes()
    }

    func selectTagFilter(_ tagId: String?) async {
        selectedTagId = tagId
        await refreshNotes()
    }

    func selectNote(_ summary: NoteSummary) async {
        if selectedNote?.summary.id == summary.id { return }
        guard await flushAll() else { return }
        loadingNote = true
        defer { loadingNote = false }
        do {
            guard let detail = try await model.repository.getNote(id: summary.id) else {
                errorMessage = "笔记不存在或已被删除"
                await refreshNotes()
                return
            }
            selectedNote = detail
            title = detail.summary.title
            selectedFolderId = detail.summary.folderId
            selectedTagIds = Set(detail.summary.tags.map(\.id))
            conflictMessage = nil
            saveStatus = "已打开"
            saveState = "saved"
            editor.load(note: detail, theme: model.effectiveIsDark ? "dark" : "light")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func openNote(id: String) async {
        guard await flushAll() else { return }
        do {
            guard let detail = try await model.repository.getNote(id: id) else {
                errorMessage = "笔记不存在或已被删除"
                return
            }
            if selectedNote?.summary.id == id { return }
            query = ""
            folderFilter = .all
            selectedTagId = nil
            await refreshNotes()
            selectedNote = detail
            title = detail.summary.title
            selectedFolderId = detail.summary.folderId
            selectedTagIds = Set(detail.summary.tags.map(\.id))
            conflictMessage = nil
            saveStatus = "已打开"
            saveState = "saved"
            editor.load(note: detail, theme: model.effectiveIsDark ? "dark" : "light")
        } catch {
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
        do {
            saveState = "saving"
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
            saveState = "saved"
            saveStatus = "已保存 \(DateHelper.timeOfDay(from: DateHelper.dateFromISO(saved.summary.updatedAt) ?? Date()))"
            updateSummary(saved.summary)
        } catch let conflict as SaveConflictError {
            saveState = "error"
            saveStatus = "保存冲突"
            conflictMessage = "笔记已被其他操作修改（当前版本 \(conflict.currentRevision)）。"
        } catch {
            saveState = "error"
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
        saveState = "saving"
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
            updateSummary(saved.summary)
            saveState = "saved"
            saveStatus = "已保存 \(DateHelper.timeOfDay(from: DateHelper.dateFromISO(saved.summary.updatedAt) ?? Date()))"
            return EditorSaveResult(ok: true, revision: saved.summary.revision, error: nil, isConflict: false)
        } catch let conflict as SaveConflictError {
            saveState = "error"
            saveStatus = "保存冲突"
            conflictMessage = "笔记已被其他操作修改（当前版本 \(conflict.currentRevision)）。当前草稿仍保留在编辑器中。"
            return EditorSaveResult(ok: false, revision: nil, error: "保存冲突", isConflict: true)
        } catch {
            saveState = "error"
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
            conflictMessage = nil
            await refreshNotes()
            selectedNote = nil
            await selectNote(created.summary)
            model.showToast("已另存为副本")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func reloadFromDatabaseDiscardingDraft() async {
        guard let id = selectedNote?.summary.id else { return }
        conflictMessage = nil
        selectedNote = nil
        if let detail = try? await model.repository.getNote(id: id) {
            selectedNote = detail
            title = detail.summary.title
            selectedFolderId = detail.summary.folderId
            selectedTagIds = Set(detail.summary.tags.map(\.id))
            editor.load(note: detail, theme: model.effectiveIsDark ? "dark" : "light")
            saveStatus = "已重新载入"
            saveState = "saved"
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
