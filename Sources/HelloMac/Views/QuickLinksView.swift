import HelloMacCore
import SwiftUI

struct QuickLinksView: View {
    @EnvironmentObject var model: AppModel
    @State private var query = ""
    @State private var selectedCategory = "__all__"
    @State private var selectedLinkId: String?
    @State private var editingLink: QuickLink?
    @State private var isCreating = false
    @State private var deleteTarget: QuickLink?
    @State private var errorMessage: String?

    private let allKey = "__all__"
    private let ungroupedKey = "__ungrouped__"

    private var groups: [String] {
        Array(Set(model.quickLinks.map(\.group).filter { !$0.isEmpty }))
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    private var selectedGroupName: String? {
        if selectedCategory == allKey || selectedCategory == ungroupedKey { return nil }
        return groups.contains(selectedCategory) ? selectedCategory : nil
    }

    private var filtered: [QuickLink] {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return model.quickLinks.filter { link in
            let categoryMatch: Bool
            switch selectedCategory {
            case allKey: categoryMatch = true
            case ungroupedKey: categoryMatch = link.group.isEmpty
            default: categoryMatch = link.group == selectedCategory
            }
            guard categoryMatch else { return false }
            guard !keyword.isEmpty else { return true }
            let host = URL(string: link.url)?.host?.lowercased() ?? ""
            return link.name.lowercased().contains(keyword)
                || link.url.lowercased().contains(keyword)
                || link.group.lowercased().contains(keyword)
                || host.contains(keyword)
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            categorySidebar
            VStack(spacing: 0) {
                topBar
                content
                bottomBar
            }
        }
        .background(helloCanvas)
        .onAppear { syncSelection() }
        .onChange(of: query) { _ in syncSelection() }
        .onChange(of: selectedCategory) { _ in syncSelection() }
        .onChange(of: model.quickLinks.map(\.id)) { _ in syncSelection() }
        .keyboardNavigation(handleKey)
        .sheet(isPresented: $isCreating) {
            QuickLinkEditorSheet(link: nil, defaultGroup: selectedGroupName ?? "") { link in
                Task {
                    do { _ = try await model.saveQuickLink(link) }
                    catch { errorMessage = error.localizedDescription }
                }
            }
            .environmentObject(model)
        }
        .sheet(item: $editingLink) { link in
            QuickLinkEditorSheet(link: link) { updated in
                Task {
                    do { _ = try await model.saveQuickLink(updated) }
                    catch { errorMessage = error.localizedDescription }
                }
            }
            .environmentObject(model)
        }
        .alert("删除网页快开", isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }), presenting: deleteTarget) { link in
            Button("取消", role: .cancel) { deleteTarget = nil }
            Button("删除", role: .destructive) {
                Task {
                    do { try await model.deleteQuickLink(link.id); deleteTarget = nil }
                    catch { errorMessage = error.localizedDescription }
                }
            }
        } message: { link in
            Text("确定删除「\(link.name)」吗？")
        }
        .alert("操作失败", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
    }

    private var categorySidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "bolt.horizontal.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(helloAccent)
                Text("网页快开")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(helloText)
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    Text("自定义")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(helloSecondary)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 4)
                    categoryRow(title: "全部网站", icon: "square.grid.2x2", key: allKey, count: model.quickLinks.count)
                    categoryRow(title: "未分组", icon: "tray", key: ungroupedKey, count: model.quickLinks.filter { $0.group.isEmpty }.count)
                    ForEach(groups, id: \.self) { group in
                        categoryRow(
                            title: group,
                            icon: "folder",
                            key: group,
                            count: model.quickLinks.filter { $0.group == group }.count
                        )
                    }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 12)
            }
        }
        .frame(width: 196)
        .background(helloSidebar)
        .overlay(alignment: .trailing) { Rectangle().fill(helloBorder).frame(width: 1) }
    }

    private func categoryRow(title: String, icon: String, key: String, count: Int) -> some View {
        let active = selectedCategory == key
        return Button {
            selectedCategory = key
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12))
                    .foregroundStyle(active ? helloAccent : helloSecondary)
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 13, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? helloAccent : helloText)
                    .lineLimit(1)
                Spacer()
                Text("\(count)")
                    .font(.system(size: 11))
                    .foregroundStyle(helloSecondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 7).fill(active ? helloAccentSoft : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(helloSecondary)
                TextField("查找网页…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(helloCanvas, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(helloBorder, lineWidth: 1))
            .frame(maxWidth: 360)
            Spacer()
            HStack(spacing: 5) {
                Image(systemName: "keyboard")
                Text("↑↓←→ 选择 · ↩ 打开 · 全局快速打开 \(HotKeyOption.option(for: model.quickLinkHotkey).label)")
            }
            .font(.system(size: 11.5))
            .foregroundStyle(helloSecondary)
        }
        .padding(.horizontal, 20)
        .frame(height: 54)
        .background(helloSurface)
        .overlay(alignment: .bottom) { Rectangle().fill(helloBorder).frame(height: 1) }
    }

    @ViewBuilder
    private var content: some View {
        if filtered.isEmpty {
            EmptyStateView(
                icon: "bolt.horizontal",
                title: query.isEmpty ? "还没有网页快开" : "没有匹配的网页",
                message: "点击右下角「新增网页快开」添加常用网址，支持分类、启用开关与分类一键启动。"
            )
            .background(helloCanvas)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(filtered.enumerated()), id: \.element.id) { index, link in
                            row(link)
                            if index < filtered.count - 1 {
                                Rectangle().fill(helloBorder).frame(height: 1).padding(.leading, 62)
                            }
                        }
                    }
                    .background(helloSurface, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(helloBorder, lineWidth: 1))
                    .padding(18)
                }
                .background(helloCanvas)
                .onChange(of: selectedLinkId) { id in
                    guard let id else { return }
                    withAnimation(.easeInOut(duration: 0.12)) {
                        proxy.scrollTo(id, anchor: .center)
                    }
                }
            }
        }
    }

    private func row(_ link: QuickLink) -> some View {
        let selected = selectedLinkId == link.id
        return HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 9)
                    .fill(iconColor(for: link.name))
                Image(systemName: "globe")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white)
            }
            .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(link.name)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(helloText)
                        .lineLimit(1)
                    if !link.group.isEmpty {
                        Text(link.group)
                            .font(.system(size: 10.5))
                            .foregroundStyle(helloSecondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(helloSidebar, in: Capsule())
                    }
                }
                Text(link.url)
                    .font(.system(size: 11.5))
                    .foregroundStyle(helloSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 12)
            if let opened = link.lastOpenedAt, !opened.isEmpty {
                Text("最近 \(DateHelper.relativeTime(opened))")
                    .font(.system(size: 11))
                    .foregroundStyle(helloSecondary)
            }
            Menu {
                Button("打开") {
                    Task {
                        do { try await model.openQuickLink(link) }
                        catch { errorMessage = error.localizedDescription }
                    }
                }
                Button("复制网址") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(link.url, forType: .string)
                    model.showToast("网址已复制")
                }
                Button("编辑") {
                    editingLink = link
                }
                Divider()
                Button("删除", role: .destructive) {
                    deleteTarget = link
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13))
                    .foregroundStyle(helloSecondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Toggle("", isOn: Binding(get: { link.enabled }, set: { value in
                var updated = link
                updated.enabled = value
                Task {
                    do { _ = try await model.saveQuickLink(updated) }
                    catch { errorMessage = error.localizedDescription }
                }
            }))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
            Text(link.enabled ? "启用" : "停用")
                .font(.system(size: 11.5))
                .foregroundStyle(link.enabled ? helloText : helloSecondary)
                .frame(width: 30, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(selected ? helloAccentSoft.opacity(0.75) : Color.clear)
        .contentShape(Rectangle())
        .id(link.id)
        .onTapGesture {
            selectedLinkId = link.id
        }
        .onTapGesture(count: 2) {
            open(link)
        }
    }

    private func syncSelection() {
        let ids = Set(filtered.map(\.id))
        if let current = selectedLinkId, ids.contains(current) { return }
        selectedLinkId = filtered.first?.id
    }

    private func handleKey(_ key: KeyboardNavigationKey) -> Bool {
        guard !filtered.isEmpty else { return false }
        switch key {
        case .up, .left:
            moveSelection(-1)
            return true
        case .down, .right:
            moveSelection(1)
            return true
        case .enter:
            guard let id = selectedLinkId, let link = filtered.first(where: { $0.id == id }) else { return false }
            open(link)
            return true
        }
    }

    private func moveSelection(_ delta: Int) {
        let list = filtered
        guard !list.isEmpty else { return }
        if let id = selectedLinkId, let index = list.firstIndex(where: { $0.id == id }) {
            let next = max(0, min(list.count - 1, index + delta))
            selectedLinkId = list[next].id
        } else {
            selectedLinkId = delta >= 0 ? list.first?.id : list.last?.id
        }
    }

    private func open(_ link: QuickLink) {
        Task {
            do { try await model.openQuickLink(link) }
            catch { errorMessage = error.localizedDescription }
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 12) {
            Toggle(isOn: Binding(
                get: {
                    guard let group = selectedGroupName else { return false }
                    return model.categoryLaunchGroups.contains(group)
                },
                set: { value in
                    guard let group = selectedGroupName else { return }
                    Task { await model.setCategoryLaunch(group: group, enabled: value) }
                }
            )) {
                Text("开启分类启动（一键打开该分类下的所有网页）")
                    .font(.system(size: 12.5))
                    .foregroundStyle(selectedGroupName == nil ? helloSecondary : helloText)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .disabled(selectedGroupName == nil)

            if let group = selectedGroupName, !model.categoryLaunchGroups.contains(group) {
                Text("在快速打开中搜索「\(group)」即可看到分类启动")
                    .font(.system(size: 11))
                    .foregroundStyle(helloSecondary)
                    .lineLimit(1)
            }
            Spacer()
            Button {
                isCreating = true
            } label: {
                Label("新增网页快开", systemImage: "plus")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(helloAccent, in: RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20)
        .frame(height: 56)
        .background(helloSurface)
        .overlay(alignment: .top) { Rectangle().fill(helloBorder).frame(height: 1) }
    }

    private func iconColor(for name: String) -> Color {
        let palette: [Color] = [
            Color(red: 0.2, green: 0.44, blue: 1.0),
            Color(red: 0.0, green: 0.72, blue: 0.42),
            Color(red: 0.48, green: 0.38, blue: 1.0),
            Color(red: 1.0, green: 0.49, blue: 0.0),
            Color(red: 0.96, green: 0.29, blue: 0.27),
            Color(red: 0.08, green: 0.79, blue: 0.79),
        ]
        let sum = name.unicodeScalars.reduce(0) { ($0 + Int($1.value)) % 997 }
        return palette[sum % palette.count]
    }
}

struct QuickLinkEditorSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let link: QuickLink?
    var defaultGroup: String = ""
    let onSave: (QuickLink) -> Void
    @State private var name = ""
    @State private var urlString = ""
    @State private var group = ""
    @State private var errorText = ""
    @State private var initialized = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(link == nil ? "新增网页快开" : "编辑网页快开").font(.system(size: 16, weight: .semibold))
            TextField("名称（可选，默认取主机名）", text: $name).textFieldStyle(.roundedBorder)
            TextField("https://example.com", text: $urlString).textFieldStyle(.roundedBorder)
            TextField("分类（可选，例如：开发工具）", text: $group).textFieldStyle(.roundedBorder)
            if !errorText.isEmpty {
                Text(errorText).font(.system(size: 12)).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("保存") {
                    let trimmedURL = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard TextUtilities.isValidQuickLinkURL(trimmedURL) else {
                        errorText = "请输入合法的 HTTP(S) 地址（需包含主机名，不能包含账号密码）"
                        return
                    }
                    var item = link ?? QuickLink(name: name, url: trimmedURL, group: group)
                    item.name = name
                    item.url = trimmedURL
                    item.group = group
                    onSave(item)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(helloAccent)
            }
        }
        .padding(22)
        .frame(width: 460)
        .onAppear {
            guard !initialized else { return }
            initialized = true
            if let link {
                name = link.name
                urlString = link.url
                group = link.group
            } else {
                group = defaultGroup
            }
        }
    }
}
