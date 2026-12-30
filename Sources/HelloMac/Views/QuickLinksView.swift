import AppKit
import HelloMacCore
import SwiftUI

let quickLinkPaletteHex = ["3370FF", "00B96B", "7B61FF", "FF7D00", "F54A45", "14C9C9"]

/// 根据文本生成稳定的默认图标颜色
func quickLinkAutoColorHex(for key: String) -> String {
    let sum = key.unicodeScalars.reduce(0) { ($0 + Int($1.value)) % 997 }
    return quickLinkPaletteHex[sum % quickLinkPaletteHex.count]
}

/// 将十六进制颜色转换为 SwiftUI Color
func quickLinkHexColor(_ hex: String) -> Color? {
    let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted).uppercased()
    guard cleaned.count == 6, let value = UInt32(cleaned, radix: 16) else { return nil }
    let r = Double((value >> 16) & 0xFF) / 255.0
    let g = Double((value >> 8) & 0xFF) / 255.0
    let b = Double(value & 0xFF) / 255.0
    return Color(red: r, green: g, blue: b)
}

func quickLinkIconColor(hex: String, fallback: String) -> Color {
    quickLinkHexColor(hex) ?? quickLinkHexColor(quickLinkAutoColorHex(for: fallback)) ?? helloAccent
}

/// 网页快开图标缓存：同一份图标二进制只解码一次，避免列表滚动或搜索时反复解码
final class QuickLinkIconCache {
    static let shared = QuickLinkIconCache()
    private let cache = NSCache<NSData, NSImage>()

    private init() {
        cache.countLimit = 200
    }

    func image(for data: Data?) -> NSImage? {
        guard let data, !data.isEmpty else { return nil }
        let key = data as NSData
        if let cached = cache.object(forKey: key) {
            return cached
        }
        guard let image = NSImage(data: data) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }
}

/// 网页快开图标：优先展示从网站抓取的真实图标，否则使用本地生成的彩色地球图标
struct QuickLinkIconBadge: View {
    let iconData: Data?
    let colorHex: String
    let fallback: String
    let size: CGFloat

    var body: some View {
        ZStack {
            if let image = QuickLinkIconCache.shared.image(for: iconData) {
                RoundedRectangle(cornerRadius: size * 0.26)
                    .fill(helloSurface)
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size * 0.72, height: size * 0.72)
                RoundedRectangle(cornerRadius: size * 0.26)
                    .stroke(helloBorder, lineWidth: 1)
            } else {
                RoundedRectangle(cornerRadius: size * 0.26)
                    .fill(quickLinkIconColor(hex: colorHex, fallback: fallback))
                Image(systemName: "globe")
                    .font(.system(size: size * 0.44, weight: .medium))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
    }
}

struct QuickLinksView: View {
    @EnvironmentObject var model: AppModel
    @State private var query = ""
    @State private var selectedCategory = "__all__"
    @State private var selectedLinkId: String?
    @State private var editingLink: QuickLink?
    @State private var isCreating = false
    @State private var deleteTarget: QuickLink?
    @State private var errorMessage: String?
    @State private var visibleLimit = 40

    private let pageSize = 40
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

    private var visibleLinks: [QuickLink] {
        Array(filtered.prefix(visibleLimit))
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
        .onAppear {
            syncSelection()
            if ProcessInfo.processInfo.environment["HELLO_OPEN_QUICK_EDITOR"] == "1" {
                isCreating = true
            }
        }
        .onChange(of: query) { _ in
            visibleLimit = pageSize
            syncSelection()
        }
        .onChange(of: selectedCategory) { _ in
            visibleLimit = pageSize
            syncSelection()
        }
        .onChange(of: model.quickLinks.map(\.id)) { _ in syncSelection() }
        .keyboardNavigation(allowsTextInputNavigation: true, handleKey)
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
            HStack(spacing: 8) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(helloAccent)
                Text("网页快开")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(helloText)
            }
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    Text("自定义")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(helloSecondary)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 5)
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
                .padding(.horizontal, 8)
                .padding(.bottom, 16)
            }
        }
        .frame(width: 228)
        .background(helloSidebar)
        .overlay(alignment: .trailing) { Rectangle().fill(helloBorder).frame(width: 1) }
    }

    private func categoryRow(title: String, icon: String, key: String, count: Int) -> some View {
        let active = selectedCategory == key
        return Button {
            selectedCategory = key
        } label: {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 13))
                    .foregroundStyle(active ? helloAccent : helloSecondary)
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 14, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? helloAccent : helloText)
                    .lineLimit(1)
                Spacer()
                Text("\(count)")
                    .font(.system(size: 12))
                    .foregroundStyle(active ? helloAccent.opacity(0.8) : helloSecondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 8).fill(active ? helloAccentSoft : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).helloPointer()
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13))
                    .foregroundStyle(helloSecondary)
                TextField("查找网页…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(helloCanvas, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(helloBorder, lineWidth: 1))
            .frame(maxWidth: 420)
            Spacer()
            HStack(spacing: 6) {
                Image(systemName: "keyboard")
                Text("↑↓←→ 选择 · ↩ 打开")
            }
            .font(.system(size: 12))
            .foregroundStyle(helloSecondary)
        }
        .padding(.horizontal, 24)
        .frame(height: 64)
        .background(helloSurface)
        .overlay(alignment: .bottom) { Rectangle().fill(helloBorder).frame(height: 1) }
    }

    @ViewBuilder
    private var content: some View {
        if filtered.isEmpty {
            EmptyStateView(
                icon: "bolt.fill",
                title: query.isEmpty ? "还没有网页快开" : "没有匹配的网页",
                message: "点击右下角「新增网页快开」添加常用网址。"
            )
            .background(helloCanvas)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 12) {
                        VStack(spacing: 0) {
                            ForEach(Array(visibleLinks.enumerated()), id: \.element.id) { index, link in
                                row(link)
                                if index < visibleLinks.count - 1 {
                                    Rectangle().fill(helloBorder).frame(height: 1).padding(.leading, 62)
                                }
                            }
                        }
                        .background(helloSurface, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(helloBorder, lineWidth: 1))
                        .shadow(color: Color.black.opacity(0.04), radius: 10, x: 0, y: 3)
                        if filtered.count > visibleLimit {
                            Button("加载更多") {
                                visibleLimit = min(filtered.count, visibleLimit + pageSize)
                            }
                            .buttonStyle(.bordered).helloPointer()
                            .controlSize(.regular)
                        }
                    }
                    .padding(24)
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
        return HStack(spacing: 14) {
            QuickLinkIconBadge(iconData: link.iconData, colorHex: link.iconColorHex, fallback: link.name, size: 40)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(link.name)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(helloText)
                        .lineLimit(1)
                    if !link.group.isEmpty {
                        rowTag(link.group, color: helloSecondary)
                    }
                    if link.isGeneralSearch {
                        rowTag("通用搜索", color: helloAccent)
                    } else if link.isSearchTemplate {
                        rowTag("搜索模板", color: helloAccent)
                    }
                    if link.openMultiple {
                        rowTag("多网页", color: .orange)
                    }
                }
                Text(rowSubtitle(link))
                    .font(.system(size: 12.5))
                    .foregroundStyle(helloSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 12)
            if let opened = link.lastOpenedAt, !opened.isEmpty {
                Text("最近 \(DateHelper.relativeTime(opened))")
                    .font(.system(size: 12))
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
                    .font(.system(size: 14))
                    .foregroundStyle(helloSecondary)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton).helloPointer()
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
            .toggleStyle(.switch).helloPointer()
            .controlSize(.mini)
            Text(link.enabled ? "启用" : "停用")
                .font(.system(size: 12.5))
                .foregroundStyle(link.enabled ? helloText : helloSecondary)
                .frame(width: 32, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(selected ? helloAccentSoft.opacity(0.75) : Color.clear)
        .contentShape(Rectangle())
        .id(link.id)
        .helloPointer()
        .onTapGesture {
            selectedLinkId = link.id
        }
        .onTapGesture(count: 2) {
            open(link)
        }
    }

    private func syncSelection() {
        let ids = Set(filtered.map(\.id))
        if let current = selectedLinkId, ids.contains(current) {
            ensureVisibleLink(current)
            return
        }
        selectedLinkId = filtered.first?.id
    }

    /// 键盘导航到分页外的网页时自动展开下一批
    private func ensureVisibleLink(_ id: String) {
        guard let index = filtered.firstIndex(where: { $0.id == id }) else { return }
        if index >= visibleLimit {
            visibleLimit = min(filtered.count, ((index / pageSize) + 1) * pageSize)
        }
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
            ensureVisibleLink(list[next].id)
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
                Text("一键打开该分类")
                    .font(.system(size: 13.5))
                    .foregroundStyle(selectedGroupName == nil ? helloSecondary : helloText)
            }
            .toggleStyle(.switch).helloPointer()
            .controlSize(.small)
            .disabled(selectedGroupName == nil)
            Spacer()
            Button {
                isCreating = true
            } label: {
                Label("新增网页快开", systemImage: "plus")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(helloAccent, in: RoundedRectangle(cornerRadius: 9))
            }
            .buttonStyle(.plain).helloPointer()
        }
        .padding(.horizontal, 24)
        .frame(height: 64)
        .background(helloSurface)
        .overlay(alignment: .top) { Rectangle().fill(helloBorder).frame(height: 1) }
    }

    private func rowTag(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 1.5)
            .background((color == helloSecondary ? helloSidebar : color.opacity(0.12)), in: Capsule())
            .lineLimit(1)
    }

    private func rowSubtitle(_ link: QuickLink) -> String {
        if link.openMultiple && link.urlLines.count > 1 {
            let first = link.urlLines.first ?? link.url
            return "\(first) 等 \(link.urlLines.count) 个网页"
        }
        return link.url
    }
}

struct QuickLinkBrowserOption: Identifiable, Hashable {
    let id: String
    let name: String
}

/// 枚举系统已安装的浏览器（默认浏览器 + 可处理 https 的应用）
func installedQuickLinkBrowsers() -> [QuickLinkBrowserOption] {
    guard let probe = URL(string: "https://example.com") else { return [] }
    let appURLs = NSWorkspace.shared.urlsForApplications(toOpen: probe)
    var seen = Set<String>()
    var result: [QuickLinkBrowserOption] = []
    for appURL in appURLs {
        guard let bundleId = Bundle(url: appURL)?.bundleIdentifier else { continue }
        guard seen.insert(bundleId).inserted else { continue }
        let displayName = (Bundle(url: appURL)?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (Bundle(url: appURL)?.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? appURL.deletingPathExtension().lastPathComponent
        result.append(QuickLinkBrowserOption(id: bundleId, name: displayName))
    }
    return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
}

struct QuickLinkEditorSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let link: QuickLink?
    var defaultGroup: String = ""
    let onSave: (QuickLink) -> Void

    @State private var name = ""
    @State private var urlText = ""
    @State private var group = ""
    @State private var isCreatingGroup = false
    @State private var newGroup = ""
    @State private var isGeneralSearch = false
    @State private var openMultiple = false
    @State private var openAppBundleId = ""
    @State private var iconColorHex = ""
    @State private var iconData: Data?
    @State private var isFetchingIcon = false
    @State private var browsers: [QuickLinkBrowserOption] = []
    @State private var showGroupMenu = false
    @State private var showOpenModeMenu = false
    @State private var errorText = ""
    @State private var initialized = false

    private var groupOptions: [String] {
        var values = Set(model.quickLinks.map(\.group).filter { !$0.isEmpty })
        if !defaultGroup.isEmpty { values.insert(defaultGroup) }
        if !group.isEmpty { values.insert(group) }
        return values.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    private var effectiveGroup: String {
        if isCreatingGroup {
            return newGroup.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return group
    }

    private var hasQueryTemplate: Bool {
        urlText.contains("{query}")
    }

    private var iconFallbackKey: String {
        let firstLine = urlText.components(separatedBy: .newlines).first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let host = URL(string: firstLine.replacingOccurrences(of: "{query}", with: "hello"))?.host ?? ""
        if !name.trimmingCharacters(in: .whitespaces).isEmpty { return name }
        return host.isEmpty ? firstLine : host
    }

    private var openModeLabel: String {
        if openAppBundleId.isEmpty { return "系统默认浏览器打开" }
        return browsers.first(where: { $0.id == openAppBundleId })?.name ?? "系统默认浏览器打开"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text(link == nil ? "新增网页快开" : "编辑网页快开")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(helloText)
                Spacer()
                Text("网页快开")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(helloAccent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(helloAccentSoft, in: Capsule())
            }

            // 分类选择
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    showGroupMenu = true
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("分类").font(.system(size: 12.5, weight: .medium)).foregroundStyle(helloSecondary)
                            Text(effectiveGroup.isEmpty ? "未分组" : effectiveGroup)
                                .font(.system(size: 14))
                                .foregroundStyle(helloText)
                        }
                        Spacer()
                        Image(systemName: "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(helloSecondary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(helloCanvas, in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(helloBorder, lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).helloPointer()
                .popover(isPresented: $showGroupMenu, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        dropdownItem("未分组", selected: group.isEmpty && !isCreatingGroup) {
                            group = ""
                            isCreatingGroup = false
                            showGroupMenu = false
                        }
                        ForEach(groupOptions, id: \.self) { option in
                            dropdownItem(option, selected: group == option && !isCreatingGroup) {
                                group = option
                                isCreatingGroup = false
                                showGroupMenu = false
                            }
                        }
                        Divider().padding(.vertical, 4)
                        dropdownItem("新建分类…", icon: "folder.badge.plus", selected: false) {
                            isCreatingGroup = true
                            newGroup = ""
                            showGroupMenu = false
                        }
                    }
                    .padding(6)
                    .frame(minWidth: 230)
                    .background(helloSurface)
                }

                if isCreatingGroup {
                    TextField("输入新分类名称", text: $newGroup)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(helloCanvas, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(helloAccent.opacity(0.45), lineWidth: 1))
                }
            }

            // 图标 + 快开名称
            HStack(alignment: .center, spacing: 14) {
                Button {
                    cycleIconColor()
                } label: {
                    ZStack {
                        if let nsImage = QuickLinkIconCache.shared.image(for: iconData) {
                            RoundedRectangle(cornerRadius: 12)
                                .fill(helloSurface)
                            Image(nsImage: nsImage)
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fit)
                                .frame(width: 36, height: 36)
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(helloBorder, lineWidth: 1)
                        } else {
                            RoundedRectangle(cornerRadius: 12)
                                .fill(quickLinkIconColor(hex: iconColorHex, fallback: iconFallbackKey))
                            Image(systemName: "globe")
                                .font(.system(size: 22, weight: .medium))
                                .foregroundStyle(.white)
                        }
                    }
                    .frame(width: 52, height: 52)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "photo")
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(helloSecondary)
                            .frame(width: 18, height: 18)
                            .background(helloSurface, in: Circle())
                            .overlay(Circle().stroke(helloBorder, lineWidth: 1))
                            .offset(x: 4, y: 4)
                    }
                }
                .buttonStyle(.plain).helloPointer()
                .help("更换图标配色")

                VStack(alignment: .leading, spacing: 8) {
                    Text("快开名称").font(.system(size: 12.5, weight: .medium)).foregroundStyle(helloSecondary)
                    TextField("输入快开名称", text: $name)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14.5))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 11)
                        .background(helloCanvas, in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(helloBorder, lineWidth: 1))
                }
            }

            // 网页地址 + 获取图标
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .top, spacing: 8) {
                    Group {
                        if openMultiple {
                            ZStack(alignment: .topLeading) {
                                if urlText.isEmpty {
                                    Text("输入网址，每行一个，例如 https://…")
                                        .font(.system(size: 13))
                                        .foregroundStyle(helloSecondary)
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 10)
                                }
                                TextEditor(text: $urlText)
                                    .font(.system(size: 13))
                                    .scrollContentBackground(.hidden)
                                    .padding(6)
                                    .frame(height: 96)
                            }
                        } else {
                            TextField("输入网址，例如 https://…", text: $urlText)
                                .textFieldStyle(.plain)
                                .font(.system(size: 14))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 11)
                        }
                    }
                    .background(helloCanvas, in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(helloBorder, lineWidth: 1))

                    Button {
                        fetchIconFromWebsite()
                    } label: {
                        HStack(spacing: 5) {
                            if isFetchingIcon {
                                ProgressView().controlSize(.mini)
                                Text("获取中…")
                            } else {
                                Label("获取图标", systemImage: "photo.badge.plus")
                            }
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(helloAccent)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 9)
                        .background(helloAccentSoft.opacity(0.65), in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain).helloPointer()
                    .disabled(isFetchingIcon)
                    .help("自动获取网站图标")
                }
                Text(openMultiple
                     ? "每行一个网址，打开时会全部打开。"
                     : "把网址中的搜索词换成 {query} 即可设为搜索，例如 https://www.baidu.com/s?wd={query}")
                    .font(.system(size: 11.5))
                    .foregroundStyle(helloSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // 通用搜索
            Toggle(isOn: $isGeneralSearch) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("设为通用搜索")
                        .font(.system(size: 13))
                        .foregroundStyle(helloText)
                    Text("在快速打开中输入任意内容即可匹配")
                        .font(.system(size: 11.5))
                        .foregroundStyle(helloSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.checkbox).helloPointer()
            .disabled(!hasQueryTemplate)
            .opacity(hasQueryTemplate ? 1 : 0.55)
            .onChange(of: urlText) { _ in
                if !hasQueryTemplate { isGeneralSearch = false }
            }

            // 打开方式
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    showOpenModeMenu = true
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("打开方式").font(.system(size: 12.5, weight: .medium)).foregroundStyle(helloSecondary)
                            Text(openModeLabel)
                                .font(.system(size: 14))
                                .foregroundStyle(helloText)
                        }
                        Spacer()
                        Image(systemName: "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(helloSecondary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(helloCanvas, in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(helloBorder, lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).helloPointer()
                .popover(isPresented: $showOpenModeMenu, arrowEdge: .bottom) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            dropdownItem("系统默认浏览器打开", selected: openAppBundleId.isEmpty) {
                                openAppBundleId = ""
                                showOpenModeMenu = false
                            }
                            if !browsers.isEmpty {
                                Divider().padding(.vertical, 4)
                                ForEach(browsers) { browser in
                                    dropdownItem(browser.name, selected: openAppBundleId == browser.id) {
                                        openAppBundleId = browser.id
                                        showOpenModeMenu = false
                                    }
                                }
                            }
                        }
                        .padding(6)
                    }
                    .frame(width: 260)
                    .frame(maxHeight: 280)
                    .background(helloSurface)
                }

                Text("找不到时使用系统默认浏览器")
                    .font(.system(size: 11.5))
                    .foregroundStyle(helloSecondary)
            }

            // 同时打开多个网页
            Toggle(isOn: $openMultiple) {
                Text("同时打开多个网页")
                    .font(.system(size: 13))
                    .foregroundStyle(helloText)
            }
            .toggleStyle(.checkbox).helloPointer()

            if !errorText.isEmpty {
                Text(errorText)
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(.plain).helloPointer()
                    .font(.system(size: 13))
                    .foregroundStyle(helloText)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                    .background(helloSurface, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(helloBorder, lineWidth: 1))
                Button("确定") { save() }
                    .buttonStyle(.plain).helloPointer()
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 7)
                    .background(helloAccent, in: RoundedRectangle(cornerRadius: 7))
            }
            .padding(.top, 2)
        }
        .padding(28)
        .frame(width: 620)
        .background(helloSurface)
        .onAppear {
            browsers = installedQuickLinkBrowsers()
            guard !initialized else { return }
            initialized = true
            if let link {
                name = link.name
                urlText = link.url
                group = link.group
                isGeneralSearch = link.isGeneralSearch
                openMultiple = link.openMultiple
                openAppBundleId = link.openAppBundleId
                iconColorHex = link.iconColorHex
                iconData = link.iconData
            } else {
                group = defaultGroup
                if let prefilled = ProcessInfo.processInfo.environment["HELLO_QUICK_EDITOR_URL"] {
                    urlText = prefilled
                }
            }
            if ProcessInfo.processInfo.environment["HELLO_QUICK_EDITOR_AUTOFETCH"] == "1" {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    fetchIconFromWebsite()
                }
            }
        }
    }

    private func dropdownItem(_ title: String, icon: String? = nil, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: selected ? "checkmark" : "circle")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(selected ? helloAccent : Color.clear)
                    .frame(width: 14)
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 11))
                        .foregroundStyle(helloSecondary)
                        .frame(width: 14)
                }
                Text(title)
                    .font(.system(size: 12.5))
                    .foregroundStyle(helloText)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(selected ? helloAccentSoft : Color.clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).helloPointer()
    }

    private func cycleIconColor() {
        let current = iconColorHex.isEmpty ? quickLinkAutoColorHex(for: iconFallbackKey) : iconColorHex.uppercased()
        let index = quickLinkPaletteHex.firstIndex(where: { $0.uppercased() == current }) ?? -1
        iconColorHex = quickLinkPaletteHex[(index + 1) % quickLinkPaletteHex.count]
    }

    private func fetchIconFromWebsite() {
        let firstLine = urlText.components(separatedBy: .newlines).first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !firstLine.isEmpty else {
            errorText = "请先输入网页地址"
            return
        }
        guard TextUtilities.isValidQuickLinkURL(firstLine) else {
            errorText = "请输入有效的网址后再获取图标"
            return
        }
        isFetchingIcon = true
        errorText = ""
        Task { @MainActor in
            do {
                let data = try await QuickLinkIconFetcher.fetchIcon(for: firstLine)
                iconData = data
                isFetchingIcon = false
            } catch {
                isFetchingIcon = false
                errorText = error.localizedDescription
            }
        }
    }

    private func save() {
        let lines: [String]
        if openMultiple {
            lines = urlText.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        } else {
            lines = [urlText.trimmingCharacters(in: .whitespacesAndNewlines)]
        }
        guard !lines.isEmpty, lines.allSatisfy({ !$0.isEmpty }) else {
            errorText = "请输入网页地址"
            return
        }
        guard lines.allSatisfy({ TextUtilities.isValidQuickLinkURL($0) }) else {
            errorText = "请输入有效的网址"
            return
        }
        if isGeneralSearch && !urlText.contains("{query}") {
            errorText = "请先在网址中包含 {query}"
            return
        }
        let finalGroup = effectiveGroup
        if isCreatingGroup && finalGroup.isEmpty {
            errorText = "请输入新分类名称"
            return
        }
        let finalName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var item = link ?? QuickLink(name: finalName, url: lines[0], group: finalGroup)
        item.name = finalName
        item.url = openMultiple ? lines.joined(separator: "\n") : lines[0]
        item.group = finalGroup
        item.isGeneralSearch = isGeneralSearch
        item.openMultiple = openMultiple
        item.openAppBundleId = openAppBundleId
        item.iconColorHex = iconColorHex
        item.iconData = iconData
        onSave(item)
        dismiss()
    }
}
