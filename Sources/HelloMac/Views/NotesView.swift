import AppKit
import HelloMacCore
import SwiftUI
import UniformTypeIdentifiers

struct NotesView: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var vm: NotesViewModel
    @State private var showNewFolder = false
    @State private var showNewTag = false
    @State private var showDeleteNote = false
    @State private var folderToDelete: Folder?
    @State private var tagToDelete: NoteTag?

    init(model: AppModel) {
        _vm = StateObject(wrappedValue: NotesViewModel(model: model))
    }

    var body: some View {
        errorAlertView
    }

    private var baseLayout: some View {
        HStack(spacing: 0) {
            sidebar
            noteList
            detail
        }
    }

    private var lifecycleView: some View {
        baseLayout
            .task {
                model.flushActiveEditor = { [weak vm] in await vm?.flushAll() ?? true }
                vm.applyTheme()
                await vm.bootstrapIfNeeded()
                if let pending = model.pendingNoteId {
                    model.pendingNoteId = nil
                    await vm.openNote(id: pending)
                }
            }
            .onDisappear {
                model.flushActiveEditor = nil
            }
            .onChange(of: vm.query) { _ in vm.scheduleSearch() }
            .onChange(of: model.dataVersion) { _ in Task { await vm.reloadAfterDataChange() } }
            .onChange(of: model.themeMode) { _ in vm.applyTheme() }
            .onChange(of: model.pendingNoteId) { pending in
                guard let pending else { return }
                model.pendingNoteId = nil
                Task { await vm.openNote(id: pending) }
            }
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

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("工作笔记")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(helloText)
                Spacer()
                Button {
                    Task { await vm.createNote() }
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 13))
                        .foregroundStyle(helloAccent)
                        .frame(width: 26, height: 26)
                        .background(helloAccentSoft, in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help("新建笔记")
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 10)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(helloSecondary).font(.system(size: 12))
                TextField("搜索标题、正文或标签…", text: $vm.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(helloSurface, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(helloBorder, lineWidth: 1))
            .padding(.horizontal, 10)
            .padding(.bottom, 10)

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    Text("目录").font(.system(size: 11, weight: .medium)).foregroundStyle(helloSecondary).padding(.horizontal, 8).padding(.top, 6).padding(.bottom, 2)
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
                        Label("新建目录", systemImage: "folder.badge.plus").font(.system(size: 12))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(helloSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)

                    Rectangle().fill(helloBorder).frame(height: 1).padding(.vertical, 8)

                    Text("标签").font(.system(size: 11, weight: .medium)).foregroundStyle(helloSecondary).padding(.horizontal, 8).padding(.bottom, 2)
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
                        Label("新建标签", systemImage: "tag").font(.system(size: 12))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(helloSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                }
                .padding(.horizontal, 4)
                .padding(.bottom, 12)
            }
        }
        .frame(width: 228)
        .background(helloSidebar)
        .overlay(alignment: .trailing) { Rectangle().fill(helloBorder).frame(width: 1) }
    }

    private func directoryRow(title: String, icon: String, active: Bool, action: @escaping () -> Void, onDelete: (() -> Void)?) -> some View {
        HStack(spacing: 4) {
            Button(action: action) {
                HStack(spacing: 8) {
                    Image(systemName: icon).font(.system(size: 12)).foregroundStyle(active ? helloAccent : helloSecondary).frame(width: 16)
                    Text(title).font(.system(size: 13, weight: active ? .semibold : .regular)).foregroundStyle(active ? helloAccent : helloText).lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 6).fill(active ? helloAccentSoft : Color.clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let onDelete {
                Button(action: onDelete) {
                    Image(systemName: "minus.circle").font(.system(size: 11)).foregroundStyle(helloSecondary)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .help("删除目录")
            }
        }
        .padding(.trailing, 2)
    }

    private func tagRow(title: String, active: Bool, action: @escaping () -> Void, onDelete: (() -> Void)?) -> some View {
        HStack(spacing: 4) {
            Button(action: action) {
                HStack(spacing: 8) {
                    Image(systemName: "tag").font(.system(size: 11)).foregroundStyle(active ? helloAccent : helloSecondary).frame(width: 16)
                    Text(title).font(.system(size: 13, weight: active ? .semibold : .regular)).foregroundStyle(active ? helloAccent : helloText).lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 6).fill(active ? helloAccentSoft : Color.clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let onDelete {
                Button(action: onDelete) {
                    Image(systemName: "minus.circle").font(.system(size: 11)).foregroundStyle(helloSecondary)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .help("删除标签")
            }
        }
        .padding(.trailing, 2)
    }

    private var noteList: some View {
        VStack(spacing: 0) {
            HStack {
                Text(vm.query.isEmpty ? "笔记" : "搜索结果")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(helloText)
                Text("\(vm.total)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(helloSecondary)
                Spacer()
                if vm.loadingNotes {
                    ProgressView().controlSize(.mini)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 48)
            Rectangle().fill(helloBorder).frame(height: 1)
            if vm.notes.isEmpty && !vm.loadingNotes {
                EmptyStateView(icon: "note.text", title: "没有笔记", message: "点击左上角新建笔记，或调整搜索与筛选条件。")
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(vm.notes) { note in
                            noteCard(note)
                        }
                        if vm.notes.count < vm.total {
                            Button("加载更多") {
                                Task { await vm.loadMore() }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .padding(.vertical, 10)
                        }
                    }
                    .padding(8)
                }
            }
        }
        .frame(width: 256)
        .background(helloSurface)
        .overlay(alignment: .trailing) { Rectangle().fill(helloBorder).frame(width: 1) }
    }

    private func noteCard(_ note: NoteSummary) -> some View {
        let active = vm.selectedNote?.summary.id == note.id
        let folderName = note.folderId.flatMap { id in model.folders.first(where: { $0.id == id })?.name }
        return Button {
            Task { await vm.selectNote(note) }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(note.displayTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(helloText)
                    .lineLimit(1)
                Text(note.summary.isEmpty ? "暂无正文内容" : note.summary)
                    .font(.system(size: 11.5))
                    .foregroundStyle(helloSecondary)
                    .lineLimit(2)
                HStack(spacing: 5) {
                    if let folderName {
                        Text(folderName).font(.system(size: 10.5)).foregroundStyle(helloSecondary)
                    }
                    ForEach(note.tags.prefix(2)) { tag in
                        Text("#\(tag.name)").font(.system(size: 10)).foregroundStyle(helloAccent)
                    }
                    Spacer()
                    Text(DateHelper.relativeTime(note.updatedAt)).font(.system(size: 10)).foregroundStyle(helloSecondary.opacity(0.8))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 7).fill(active ? helloAccentSoft : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var detail: some View {
        if let note = vm.selectedNote {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        TextField("无标题笔记", text: Binding(get: { vm.title }, set: { vm.title = $0; vm.scheduleMetadataSave() }))
                            .textFieldStyle(.plain)
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(helloText)
                        Spacer()
                        Text(vm.saveStatus)
                            .font(.system(size: 11.5))
                            .foregroundStyle(vm.saveState == "error" ? .red : helloSecondary)
                    }
                    HStack(spacing: 8) {
                        Menu {
                            Button("未分类") { vm.setFolder(nil) }
                            Divider()
                            ForEach(vm.folders) { folder in
                                Button(folder.name) { vm.setFolder(folder.id) }
                            }
                        } label: {
                            Label(folderLabel(note.summary.folderId), systemImage: "folder")
                                .font(.system(size: 12))
                                .foregroundStyle(helloSecondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(helloSidebar, in: Capsule())
                        }
                        .menuStyle(.borderlessButton)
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
                                .font(.system(size: 12))
                                .foregroundStyle(helloSecondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(helloSidebar, in: Capsule())
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()

                        Spacer()
                        Button {
                            chooseImage()
                        } label: {
                            Label("插入图片", systemImage: "photo")
                                .font(.system(size: 12))
                                .foregroundStyle(helloSecondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)
                        .help("插入图片")
                        Button(role: .destructive) {
                            showDeleteNote = true
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 12))
                                .foregroundStyle(helloSecondary)
                                .frame(width: 26, height: 24)
                        }
                        .buttonStyle(.plain)
                        .help("删除笔记")
                    }
                    if let conflict = vm.conflictMessage {
                        HStack(spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            Text(conflict).font(.system(size: 12))
                            Spacer()
                            Button("另存为副本") { Task { await vm.saveAsCopy() } }
                                .controlSize(.small)
                            Button("重新载入") { Task { await vm.reloadFromDatabaseDiscardingDraft() } }
                                .controlSize(.small)
                        }
                        .padding(9)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.10)))
                    }
                }
                .padding(.horizontal, 28)
                .padding(.top, 16)
                .padding(.bottom, 12)
                Rectangle().fill(helloBorder).frame(height: 1)
                ZStack {
                    EditorWebView(controller: vm.editor)
                    if vm.loadingNote {
                        ProgressView()
                    }
                }
            }
            .background(helloSurface)
        } else {
            EmptyStateView(icon: "note.text", title: "选择或新建一条笔记", message: "支持图片、表格、代码块与列表，内容仅保存在本机。")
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

    private func chooseImage() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        if panel.runModal() == .OK, let url = panel.url {
            Task { await vm.insertImage(from: url) }
        }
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
                Button(confirmTitle) { submit() }
                    .buttonStyle(.borderedProminent)
                    .tint(helloAccent)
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
