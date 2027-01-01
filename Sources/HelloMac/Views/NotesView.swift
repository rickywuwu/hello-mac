import AppKit
import HelloMacCore
import SwiftUI

struct NotesView: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var vm: NotesViewModel
    @FocusState private var searchFocused: Bool
    @State private var highlightedNoteId: String?
    @State private var showNewFolder = false
    @State private var showNewTag = false
    @State private var showDeleteNote = false
    @State private var folderToDelete: Folder?
    @State private var tagToDelete: NoteTag?
    @State private var showFindReplace = false
    @State private var findBarGeneration = 0
    @State private var noteFindQuery = ""
    @State private var noteReplacement = ""
    @State private var noteFindResult = FindReplaceResult.empty
    @State private var noteShowsReplace = false
    @State private var lastNoteFindQuery = ""
    @State private var findRequestID = 0

    init(model: AppModel) {
        _vm = StateObject(wrappedValue: NotesViewModel(model: model))
    }

    var body: some View {
        errorAlertView
    }

    private var baseLayout: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width < 1180
            let sidebarWidth: CGFloat = compact ? 220 : 252
            let listWidth: CGFloat = compact ? 280 : 300
            HStack(spacing: 0) {
                sidebar(width: sidebarWidth)
                noteList(width: listWidth)
                detail
            }
        }
    }

    private var lifecycleView: some View {
        baseLayout
            .task {
                // 强引用持有 vm，确保切换页面后后台 flush 期间编辑器与草稿仍然存活
                model.flushActiveEditor = { [vm] in await vm.flushAll() }
                model.resetEditorCaches = { [vm] in vm.editor.clearSnapshotCache() }
                vm.applyTheme()
                await vm.bootstrapIfNeeded()
                if let pending = model.pendingNoteId {
                    model.pendingNoteId = nil
                    await vm.openNote(id: pending)
                }
            }
            .onDisappear {
                model.flushActiveEditor = nil
                model.resetEditorCaches = nil
            }
            .onAppear { syncNoteHighlight() }
            .onReceive(NotificationCenter.default.publisher(for: .helloFindRequested)) { _ in
                guard vm.selectedNote != nil else { return }
                showFindReplace = true
                findBarGeneration += 1
            }
            .onChange(of: noteFindQuery) { _ in
                findNoteMatch(direction: 1)
            }
            .onChange(of: vm.query) { _ in
                highlightedNoteId = nil
                vm.scheduleSearch()
            }
            .onChange(of: vm.folderFilter) { _ in
                highlightedNoteId = vm.notes.first?.id
            }
            .onChange(of: vm.selectedTagId) { _ in
                highlightedNoteId = vm.notes.first?.id
            }
            .onChange(of: vm.notes.map(\.id)) { _ in syncNoteHighlight() }
            .onChange(of: vm.selectedNote?.summary.id) { id in
                guard let id, vm.notes.contains(where: { $0.id == id }) else { return }
                highlightedNoteId = id
                if !noteFindQuery.isEmpty {
                    lastNoteFindQuery = ""
                    findNoteMatch(direction: 1)
                }
            }
            .onChange(of: model.notesVersion) { _ in Task { await vm.reloadAfterDataChange() } }
            .onChange(of: model.themeMode) { _ in vm.applyTheme() }
            .onChange(of: model.autoSaveInterval) { _ in vm.applyAutoSaveInterval() }
            .onChange(of: model.pendingNoteId) { pending in
                guard let pending else { return }
                model.pendingNoteId = nil
                Task { await vm.openNote(id: pending) }
            }
            .keyboardNavigation(allowsTextInputNavigation: searchFocused, handleNoteKey)
    }

    private var sheetView: some View {
        lifecycleView
            .sheet(isPresented: $showNewFolder) {
                NameInputSheet(title: "新建目录", placeholder: "目录名称", confirmTitle: "创建") { name in
                    Task { await vm.addFolder(name) }
                }
            }
            .sheet(isPresented: $showNewTag) {
                NameInputSheet(title: "新建标签", placeholder: "标签名称", confirmTitle: "创建") { name in
                    Task { await vm.addTag(name) }
                }
            }
    }

    private var deleteNoteAlertView: some View {
        sheetView
            .alert("删除笔记", isPresented: $showDeleteNote) {
                Button("取消", role: .cancel) {}
                Button("删除", role: .destructive) { Task { await vm.deleteCurrentNote() } }
            } message: {
                Text("确定删除「\(vm.selectedNote?.summary.displayTitle ?? "")」吗？笔记正文与图片将一并删除，无法恢复。")
            }
    }

    private var folderAlertView: some View {
        deleteNoteAlertView
            .alert("删除目录", isPresented: Binding(get: { folderToDelete != nil }, set: { if !$0 { folderToDelete = nil } }), presenting: folderToDelete) { folder in
                Button("取消", role: .cancel) { folderToDelete = nil }
                Button("删除", role: .destructive) {
                    Task { await vm.deleteFolder(folder.id); folderToDelete = nil }
                }
            } message: { folder in
                Text("确定删除目录「\(folder.name)」吗？目录内的笔记将移至未分类，不会删除笔记。")
            }
    }

    private var tagAlertView: some View {
        folderAlertView
            .alert("删除标签", isPresented: Binding(get: { tagToDelete != nil }, set: { if !$0 { tagToDelete = nil } }), presenting: tagToDelete) { tag in
                Button("取消", role: .cancel) { tagToDelete = nil }
                Button("删除", role: .destructive) {
                    Task { await vm.deleteTag(tag.id); tagToDelete = nil }
                }
            } message: { tag in
                Text("确定删除标签「\(tag.name)」吗？仅解除笔记关联，不会删除笔记。")
            }
    }

    private var errorAlertView: some View {
        tagAlertView
            .alert("操作失败", isPresented: Binding(get: { vm.errorMessage != nil }, set: { if !$0 { vm.errorMessage = nil } })) {
                Button("好", role: .cancel) { vm.errorMessage = nil }
            } message: {
                Text(vm.errorMessage ?? "")
            }
    }

    private func sidebar(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HelloPageHeader(title: "工作笔记") {
                Button {
                    Task { await vm.createNote() }
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(helloAccent)
                        .frame(width: 30, height: 30)
                        .background(helloAccentSoft, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain).helloPointer()
                .help("新建笔记")
            }

            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(helloSecondary).font(.system(size: 13))
                TextField("搜索标题、正文或标签…", text: $vm.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5))
                    .focused($searchFocused)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(helloSurface, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(helloBorder, lineWidth: 1))
            .padding(.horizontal, 12)
            .padding(.bottom, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    Text("目录").font(.system(size: 12, weight: .semibold)).foregroundStyle(helloSecondary).padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 3)
                    directoryRow(title: "全部笔记", icon: "tray.full", active: vm.folderFilter == .all, action: { Task { await vm.selectFolderFilter(.all) } }, onDelete: nil)
                    directoryRow(title: "未分类", icon: "tray", active: vm.folderFilter == .uncategorized, action: { Task { await vm.selectFolderFilter(.uncategorized) } }, onDelete: nil)
                    ForEach(vm.folders) { folder in
                        directoryRow(
                            title: folder.name,
                            icon: "folder",
                            active: vm.folderFilter == .folder(folder.id),
                            action: { Task { await vm.selectFolderFilter(.folder(folder.id)) } },
                            onDelete: { folderToDelete = folder }
                        )
                    }
                    Button {
                        showNewFolder = true
                    } label: {
                        Label("新建目录", systemImage: "folder.badge.plus").font(.system(size: 13))
                    }
                    .buttonStyle(.plain).helloPointer()
                    .foregroundStyle(helloSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)

                    Rectangle().fill(helloBorder).frame(height: 1).padding(.vertical, 10)

                    Text("标签").font(.system(size: 12, weight: .semibold)).foregroundStyle(helloSecondary).padding(.horizontal, 10).padding(.bottom, 3)
                    tagRow(title: "全部标签", active: vm.selectedTagId == nil, action: { Task { await vm.selectTagFilter(nil) } }, onDelete: nil)
                    ForEach(vm.tags) { tag in
                        tagRow(
                            title: "#\(tag.name)",
                            active: vm.selectedTagId == tag.id,
                            action: { Task { await vm.selectTagFilter(tag.id) } },
                            onDelete: { tagToDelete = tag }
                        )
                    }
                    Button {
                        showNewTag = true
                    } label: {
                        Label("新建标签", systemImage: "tag").font(.system(size: 13))
                    }
                    .buttonStyle(.plain).helloPointer()
                    .foregroundStyle(helloSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 16)
            }
        }
        .frame(width: width)
        .background(helloSidebar)
        .overlay(alignment: .trailing) { Rectangle().fill(helloBorder).frame(width: 1) }
    }

    private func directoryRow(title: String, icon: String, active: Bool, action: @escaping () -> Void, onDelete: (() -> Void)?) -> some View {
        HStack(spacing: 4) {
            Button(action: action) {
                HStack(spacing: 9) {
                    Image(systemName: icon).font(.system(size: 13)).foregroundStyle(active ? helloAccent : helloSecondary).frame(width: 18)
                    Text(title).font(.system(size: 14, weight: active ? .semibold : .regular)).foregroundStyle(active ? helloAccent : helloText).lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 8).fill(active ? helloAccentSoft : Color.clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).helloPointer()
            if let onDelete {
                Button(action: onDelete) {
                    Image(systemName: "minus.circle").font(.system(size: 12)).foregroundStyle(helloSecondary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain).helloPointer()
                .help("删除目录")
            }
        }
        .padding(.trailing, 4)
    }

    private func tagRow(title: String, active: Bool, action: @escaping () -> Void, onDelete: (() -> Void)?) -> some View {
        HStack(spacing: 4) {
            Button(action: action) {
                HStack(spacing: 9) {
                    Image(systemName: "tag").font(.system(size: 12)).foregroundStyle(active ? helloAccent : helloSecondary).frame(width: 18)
                    Text(title).font(.system(size: 14, weight: active ? .semibold : .regular)).foregroundStyle(active ? helloAccent : helloText).lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 8).fill(active ? helloAccentSoft : Color.clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).helloPointer()
            if let onDelete {
                Button(action: onDelete) {
                    Image(systemName: "minus.circle").font(.system(size: 12)).foregroundStyle(helloSecondary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain).helloPointer()
                .help("删除标签")
            }
        }
        .padding(.trailing, 4)
    }

    private func noteList(width: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(vm.query.isEmpty ? "笔记" : "搜索结果")
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(helloText)
                Text("\(vm.total)")
                    .font(.system(size: 12.5))
                    .foregroundStyle(helloSecondary)
                Spacer()
                if vm.loadingNotes {
                    ProgressView().controlSize(.mini)
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 56)
            Rectangle().fill(helloBorder).frame(height: 1)
            if vm.notes.isEmpty && !vm.loadingNotes {
                EmptyStateView(icon: "note.text", title: "把想法先放在这里", message: "方案、复盘和灵感，都可以慢慢写。点击左上角新建笔记。")
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(vm.notes) { note in
                                noteCard(note)
                                    .id(note.id)
                            }
                            if vm.notes.count < vm.total {
                                Button("加载更多") {
                                    Task { await vm.loadMore() }
                                }
                                .buttonStyle(.bordered).helloPointer()
                                .controlSize(.regular)
                                .padding(.vertical, 12)
                            }
                        }
                        .padding(10)
                    }
                    .onChange(of: highlightedNoteId) { id in
                        guard let id else { return }
                        withAnimation(.easeInOut(duration: 0.12)) {
                            proxy.scrollTo(id, anchor: .center)
                        }
                    }
                }
            }
        }
        .frame(width: width)
        .background(helloSurface)
        .overlay(alignment: .trailing) { Rectangle().fill(helloBorder).frame(width: 1) }
    }

    private func noteCard(_ note: NoteSummary) -> some View {
        let active = highlightedNoteId == note.id
        let folderName = note.folderId.flatMap { id in model.folders.first(where: { $0.id == id })?.name }
        return Button {
            highlightedNoteId = note.id
            Task { await vm.selectNote(note) }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text(note.displayTitle)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(helloText)
                    .lineLimit(1)
                Text(note.summary.isEmpty ? "暂无正文内容" : note.summary)
                    .font(.system(size: 12.5))
                    .foregroundStyle(helloSecondary)
                    .lineSpacing(2)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    if let folderName {
                        Text(folderName).font(.system(size: 11)).foregroundStyle(helloSecondary)
                    }
                    ForEach(note.tags.prefix(2)) { tag in
                        Text("#\(tag.name)").font(.system(size: 11)).foregroundStyle(helloAccent)
                    }
                    Spacer()
                    Text(DateHelper.relativeTime(note.updatedAt)).font(.system(size: 11)).foregroundStyle(helloSecondary.opacity(0.8))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 9).fill(active ? helloAccentSoft : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).helloPointer()
    }

    private func syncNoteHighlight() {
        let ids = vm.notes.map(\.id)
        if let current = highlightedNoteId, ids.contains(current) { return }
        if let selected = vm.selectedNote?.summary.id, ids.contains(selected) {
            highlightedNoteId = selected
        } else {
            highlightedNoteId = vm.notes.first?.id
        }
    }

    private func handleNoteKey(_ key: KeyboardNavigationKey) -> Bool {
        guard !vm.notes.isEmpty else { return false }
        switch key {
        case .up, .left:
            moveNoteHighlight(-1)
            return true
        case .down, .right:
            moveNoteHighlight(1)
            return true
        case .enter:
            guard let id = highlightedNoteId, let note = vm.notes.first(where: { $0.id == id }) else { return false }
            openNoteFromKeyboard(note)
            return true
        }
    }

    private func moveNoteHighlight(_ delta: Int) {
        let list = vm.notes
        guard !list.isEmpty else { return }
        if let id = highlightedNoteId, let index = list.firstIndex(where: { $0.id == id }) {
            let next = max(0, min(list.count - 1, index + delta))
            highlightedNoteId = list[next].id
        } else {
            highlightedNoteId = delta >= 0 ? list.first?.id : list.last?.id
        }
    }

    private func openNoteFromKeyboard(_ note: NoteSummary) {
        Task { @MainActor in
            await vm.selectNote(note)
            searchFocused = false
            NSApp.mainWindow?.makeFirstResponder(vm.editor.webView)
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let note = vm.selectedNote {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        TextField("无标题笔记", text: Binding(get: { vm.title }, set: { vm.title = $0; vm.scheduleMetadataSave() }))
                            .textFieldStyle(.plain)
                            .font(.system(size: 26, weight: .bold))
                            .foregroundStyle(helloText)
                        Spacer()
                        Text(vm.saveStatus)
                            .font(.system(size: 12.5))
                            .foregroundStyle(vm.saveState == "error" ? .red : helloSecondary)

                        Button {
                            showFindReplace = true
                            findBarGeneration += 1
                        } label: {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(helloSecondary)
                                .frame(width: 30, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .helloPointer()
                        .help("查找和替换（⌘F）")
                        .accessibilityLabel("查找和替换")
                    }
                    HStack(spacing: 10) {
                        Menu {
                            Button("未分类") { vm.setFolder(nil) }
                            Divider()
                            ForEach(vm.folders) { folder in
                                Button(folder.name) { vm.setFolder(folder.id) }
                            }
                        } label: {
                            Label(folderLabel(note.summary.folderId), systemImage: "folder")
                                .font(.system(size: 13))
                                .foregroundStyle(helloSecondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(helloSidebar, in: Capsule())
                        }
                        .menuStyle(.borderlessButton).helloPointer()
                        .fixedSize()

                        Menu {
                            if vm.tags.isEmpty {
                                Text("暂无标签")
                            }
                            ForEach(vm.tags) { tag in
                                Button((vm.selectedTagIds.contains(tag.id) ? "✓ " : "") + tag.name) { vm.toggleTag(tag.id) }
                            }
                            Divider()
                            Button("新建标签…") { showNewTag = true }
                        } label: {
                            Label(tagLabel, systemImage: "tag")
                                .font(.system(size: 13))
                                .foregroundStyle(helloSecondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(helloSidebar, in: Capsule())
                        }
                        .menuStyle(.borderlessButton).helloPointer()
                        .fixedSize()

                        Spacer()
                        Button(role: .destructive) {
                            showDeleteNote = true
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 13))
                                .foregroundStyle(helloSecondary)
                                .frame(width: 30, height: 28)
                        }
                        .buttonStyle(.plain).helloPointer()
                        .help("删除笔记")
                    }
                    if let conflict = vm.conflictMessage {
                        HStack(spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            Text(conflict).font(.system(size: 12))
                            Spacer()
                            Button("另存为副本") { Task { await vm.saveAsCopy() } }
                                .controlSize(.small)
                                .helloPointer()
                            Button("重新载入") { Task { await vm.reloadFromDatabaseDiscardingDraft() } }
                                .controlSize(.small)
                                .helloPointer()
                        }
                        .padding(9)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.10)))
                    }
                }
                .padding(.horizontal, 32)
                .padding(.top, 20)
                .padding(.bottom, 14)
                Rectangle().fill(helloBorder).frame(height: 1)
                if showFindReplace {
                    FindReplaceBar(
                        query: $noteFindQuery,
                        replacement: $noteReplacement,
                        showsReplace: $noteShowsReplace,
                        result: noteFindResult,
                        onPrevious: { findNoteMatch(direction: -1) },
                        onNext: { findNoteMatch(direction: 1) },
                        onReplace: replaceNoteCurrent,
                        onReplaceAll: replaceAllNoteMatches,
                        onClose: { showFindReplace = false }
                    )
                    .id(findBarGeneration)
                }
                ZStack {
                    EditorWebView(controller: vm.editor)
                    if vm.loadingNote {
                        ProgressView()
                    }
                }
            }
            .background(helloSurface)
        } else {
            EmptyStateView(icon: "note.text", title: "选择或新建一条笔记", message: "把想法、方案与复盘沉淀下来。支持图片、表格、代码块与列表。")
        }
    }

    private func findNoteMatch(direction: Int) {
        let query = noteFindQuery
        let restart = lastNoteFindQuery != query
        findRequestID += 1
        let requestID = findRequestID
        Task { @MainActor in
            let result = await vm.editor.find(query: query, direction: direction, restart: restart)
            guard requestID == findRequestID, query == noteFindQuery else { return }
            noteFindResult = result
            lastNoteFindQuery = query
        }
    }

    private func replaceNoteCurrent() {
        let query = noteFindQuery
        guard !query.isEmpty else { return }
        findRequestID += 1
        let requestID = findRequestID
        Task { @MainActor in
            let result = await vm.editor.replaceCurrent(query: query, replacement: noteReplacement)
            guard requestID == findRequestID, query == noteFindQuery else { return }
            noteFindResult = result
            lastNoteFindQuery = query
            if result.replaced > 0 {
                model.showToast("已替换 1 处，可用 ⌘Z 撤销")
            }
        }
    }

    private func replaceAllNoteMatches() {
        let query = noteFindQuery
        guard !query.isEmpty else { return }
        findRequestID += 1
        let requestID = findRequestID
        Task { @MainActor in
            let result = await vm.editor.replaceAll(query: query, replacement: noteReplacement)
            guard requestID == findRequestID, query == noteFindQuery else { return }
            noteFindResult = result
            lastNoteFindQuery = query
            if result.replaced > 0 {
                model.showToast("已替换 \(result.replaced) 处，可用 ⌘Z 撤销")
            }
        }
    }

    private func folderLabel(_ id: String?) -> String {
        guard let id, let folder = model.folders.first(where: { $0.id == id }) else { return "未分类" }
        return folder.name
    }

    private var tagLabel: String {
        let names = model.tags.filter { vm.selectedTagIds.contains($0.id) }.map(\.name)
        return names.isEmpty ? "标签" : names.joined(separator: ", ")
    }

}

struct NameInputSheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let placeholder: String
    let confirmTitle: String
    let onConfirm: (String) -> Void
    @State private var name = ""
    @State private var errorText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.system(size: 15, weight: .semibold))
            TextField(placeholder, text: $name)
                .textFieldStyle(.roundedBorder)
                .onSubmit { submit() }
            if !errorText.isEmpty {
                Text(errorText).font(.system(size: 12)).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .helloPointer()
                Button(confirmTitle) { submit() }
                    .buttonStyle(.borderedProminent)
                    .tint(helloAccent)
                    .helloPointer()
            }
        }
        .padding(20)
        .frame(width: 360)
    }

    private func submit() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorText = "名称不能为空"
            return
        }
        onConfirm(trimmed)
        dismiss()
    }
}
