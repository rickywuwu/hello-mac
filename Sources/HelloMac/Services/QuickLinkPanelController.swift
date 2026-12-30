import AppKit
import HelloMacCore
import SwiftUI

enum QuickResultKind {
    case website
    case category
    case log
    case todo
    case note
}

enum QuickResultAction {
    case openLink(QuickLink, String?)
    case launchGroup(String)
    case openLog(String)
    case openTodo(String)
    case openNote(String)
}

struct QuickResult: Identifiable {
    let id: String
    let kind: QuickResultKind
    let title: String
    let subtitle: String
    let symbol: String
    let action: QuickResultAction
    var tintHex: String? = nil
    var iconData: Data? = nil
}

@MainActor
final class QuickLinkPanelModel: ObservableObject {
    @Published var query: String = ""
    @Published var results: [QuickResult] = []
    @Published var selectedIndex: Int = 0

    weak var appModel: AppModel?
    private var searchTask: Task<Void, Never>?
    private var searchToken = 0
    private var sourcesLoaded = false
    private var cachedLinks: [QuickLink] = []
    private var cachedLogs: [LogRecord] = []
    private var cachedTodos: [TodoItem] = []

    func load() async {
        await refreshSources()
        await rebuild()
    }

    /// 打开浮层时一次性读取网站、日志与待办，后续输入只增量查询笔记
    private func refreshSources() async {
        guard let appModel else { return }
        cachedLinks = (try? await appModel.repository.listQuickLinks()) ?? appModel.quickLinks
        cachedLogs = (try? await appModel.repository.listLogs()) ?? appModel.logs
        cachedTodos = (try? await appModel.repository.listTodos()) ?? appModel.todos
        sourcesLoaded = true
    }

    func scheduleSearch() {
        searchTask?.cancel()
        searchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled else { return }
            await self?.rebuild()
        }
    }

    func rebuild() async {
        guard let appModel else { return }
        if !sourcesLoaded { await refreshSources() }
        searchToken += 1
        let token = searchToken
        let raw = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let keyword = raw.lowercased()

        let links = cachedLinks
        let logs = cachedLogs
        let todos = cachedTodos
        var notes: [NoteSummary] = []
        if !raw.isEmpty {
            notes = (try? await appModel.repository.listNotes(query: raw, limit: 5, offset: 0)) ?? []
        }
        guard token == searchToken else { return }

        var next: [QuickResult] = []
        let enabledLinks = links.filter(\.enabled)

        func matches(_ text: String) -> Bool {
            keyword.isEmpty || text.lowercased().contains(keyword)
        }

        func linkHost(_ link: QuickLink) -> String {
            let probe = (link.urlLines.first ?? link.url).replacingOccurrences(of: "{query}", with: "hello")
            return URL(string: probe)?.host ?? link.url
        }
        func sortLinks(_ items: [QuickLink]) -> [QuickLink] {
            items.sorted { a, b in
                let ao = a.lastOpenedAt ?? "", bo = b.lastOpenedAt ?? ""
                if ao != bo { return ao > bo }
                if a.group != b.group { return a.group.localizedCaseInsensitiveCompare(b.group) == .orderedAscending }
                if a.sortOrder != b.sortOrder { return a.sortOrder < b.sortOrder }
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
        }

        let matchedLinks = enabledLinks.filter { link in
            matches(link.name) || matches(link.url) || matches(link.group) || matches(linkHost(link))
        }
        let matchedIDs = Set(matchedLinks.map(\.id))
        // 通用搜索：URL 含 {query} 且开启「设为通用搜索」时，输入任意内容都会出现
        let fallbackLinks = raw.isEmpty ? [] : enabledLinks.filter {
            !matchedIDs.contains($0.id) && $0.isGeneralSearch && $0.isSearchTemplate
        }
        let orderedLinks = sortLinks(matchedLinks) + sortLinks(fallbackLinks)
        for link in orderedLinks.prefix(24) {
            let subtitle: String
            if link.isSearchTemplate && !raw.isEmpty {
                subtitle = "搜索「\(raw)」"
            } else if link.openMultiple && link.urlLines.count > 1 {
                subtitle = "\(linkHost(link)) 等 \(link.urlLines.count) 个网页"
            } else {
                subtitle = linkHost(link)
            }
            next.append(
                QuickResult(
                    id: "link-\(link.id)",
                    kind: .website,
                    title: link.name,
                    subtitle: subtitle,
                    symbol: "globe",
                    action: .openLink(link, raw.isEmpty ? nil : raw),
                    tintHex: link.iconColorHex,
                    iconData: link.iconData
                )
            )
        }

        let groups = Set(links.map(\.group).filter { !$0.isEmpty }).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        for group in groups where appModel.categoryLaunchGroups.contains(group) && matches(group) {
            let count = links.filter { $0.group == group && $0.enabled }.count
            next.append(
                QuickResult(
                    id: "group-\(group)",
                    kind: .category,
                    title: "分类启动 · \(group)",
                    subtitle: "一键打开 \(count) 个已启用网页",
                    symbol: "square.stack.3d.up",
                    action: .launchGroup(group)
                )
            )
        }

        if !raw.isEmpty {
            for log in logs.filter({ matches($0.date) || matches($0.content) }).prefix(5) {
                let snippet = log.content.replacingOccurrences(of: "\n", with: " ")
                next.append(
                    QuickResult(
                        id: "log-\(log.date)",
                        kind: .log,
                        title: DateHelper.displayDate(log.date),
                        subtitle: snippet.isEmpty ? "工作日志" : String(snippet.prefix(48)),
                        symbol: "text.book.closed",
                        action: .openLog(log.date)
                    )
                )
            }
            for todo in todos.filter({ matches($0.title) || matches($0.notes) }).prefix(5) {
                var subtitleParts: [String] = [todo.priority.fullLabel]
                if todo.importance != .normal { subtitleParts.append(todo.importance.label) }
                if let due = todo.dueDate {
                    subtitleParts.append("截止 \(DateHelper.displayDateTime(due, minutes: todo.dueMinutes))")
                }
                if todo.completed { subtitleParts.append("已完成") }
                next.append(
                    QuickResult(
                        id: "todo-\(todo.id)",
                        kind: .todo,
                        title: todo.title,
                        subtitle: subtitleParts.joined(separator: " · "),
                        symbol: "checkmark.circle",
                        action: .openTodo(todo.id)
                    )
                )
            }
            for note in notes {
                next.append(
                    QuickResult(
                        id: "note-\(note.id)",
                        kind: .note,
                        title: note.displayTitle,
                        subtitle: note.summary.isEmpty ? "工作笔记" : note.summary,
                        symbol: "note.text",
                        action: .openNote(note.id)
                    )
                )
            }
        }

        results = next
        if selectedIndex >= results.count {
            selectedIndex = max(0, results.count - 1)
        }
    }

    func moveSelection(_ delta: Int) {
        guard !results.isEmpty else {
            selectedIndex = 0
            return
        }
        selectedIndex = max(0, min(results.count - 1, selectedIndex + delta))
    }

    /// 网格区固定列数，与面板内 7 列磁贴布局一致
    let gridColumns = 7

    private var gridCount: Int {
        results.prefix { $0.kind == .website || $0.kind == .category }.count
    }

    /// 支持网格与列表区域的方向键导航：
    /// - 网格内左右移动同列、上下移动整行；最后一行向下进入列表
    /// - 列表中上下/左右移动相邻结果；首项向上返回网格最后一项
    func move(_ key: KeyboardNavigationKey) {
        guard !results.isEmpty else {
            selectedIndex = 0
            return
        }
        let index = max(0, min(results.count - 1, selectedIndex))
        let lineCount = gridCount

        if index < lineCount {
            let column = index % gridColumns
            switch key {
            case .left:
                if column > 0 { selectedIndex = index - 1 }
            case .right:
                if column + 1 < gridColumns && index + 1 < lineCount { selectedIndex = index + 1 }
            case .up:
                if index - gridColumns >= 0 { selectedIndex = index - gridColumns }
            case .down:
                if index + gridColumns < lineCount {
                    selectedIndex = index + gridColumns
                } else if lineCount < results.count {
                    selectedIndex = lineCount
                }
            case .enter:
                break
            }
        } else {
            switch key {
            case .up, .left:
                if index > lineCount {
                    selectedIndex = index - 1
                } else if lineCount > 0 {
                    selectedIndex = lineCount - 1
                }
            case .down, .right:
                if index + 1 < results.count { selectedIndex = index + 1 }
            case .enter:
                break
            }
        }
    }

    func selectedResult() -> QuickResult? {
        guard !results.isEmpty else { return nil }
        let index = max(0, min(results.count - 1, selectedIndex))
        return results[index]
    }

    func index(of result: QuickResult) -> Int {
        results.firstIndex(where: { $0.id == result.id }) ?? 0
    }
}

struct QuickLinkPanelView: View {
    @ObservedObject var model: QuickLinkPanelModel
    let onActivate: (QuickResult) -> Void
    let onCancel: () -> Void
    @FocusState private var searchFocused: Bool

    private var gridResults: [QuickResult] {
        model.results.filter { $0.kind == .website || $0.kind == .category }
    }

    private var listResults: [QuickResult] {
        model.results.filter { $0.kind == .log || $0.kind == .todo || $0.kind == .note }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16))
                    .foregroundStyle(helloSecondary)
                TextField("搜索日志、待办、笔记、网站…", text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 20))
                    .focused($searchFocused)
                    .onSubmit {
                        if let result = model.selectedResult() { onActivate(result) }
                    }
                if !model.query.isEmpty {
                    Button {
                        model.query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(helloSecondary.opacity(0.7))
                    }
                    .buttonStyle(.plain).helloPointer()
                }
                Text("快速打开")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(helloAccent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(helloAccentSoft, in: Capsule())
            }
            .padding(.horizontal, 20)
            .frame(height: 64)
            Rectangle().fill(helloBorder).frame(height: 1)

            if model.results.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.system(size: 28)).foregroundStyle(helloSecondary)
                    Text(model.query.isEmpty ? "没有已启用的网页快开" : "没有找到匹配结果")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(helloText)
                    Text(model.query.isEmpty ? "在「快速打开」页面添加并启用网站。" : "试试搜索日志、待办、笔记或网站名称。")
                        .font(.system(size: 12))
                        .foregroundStyle(helloSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            if !gridResults.isEmpty {
                                sectionTitle(model.query.isEmpty ? "网页快开" : "网站与分类")
                                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: model.gridColumns), spacing: 8) {
                                    ForEach(gridResults) { result in
                                        resultTile(result)
                                    }
                                }
                            }
                            if !listResults.isEmpty {
                                sectionTitle("搜索结果")
                                VStack(spacing: 3) {
                                    ForEach(listResults) { result in
                                        resultRow(result)
                                    }
                                }
                            }
                        }
                        .padding(14)
                    }
                    .onChange(of: model.selectedIndex) { newValue in
                        guard newValue >= 0, newValue < model.results.count else { return }
                        withAnimation(.easeInOut(duration: 0.12)) {
                            proxy.scrollTo(model.results[newValue].id, anchor: .center)
                        }
                    }
                }
            }

            Rectangle().fill(helloBorder).frame(height: 1)
            HStack(spacing: 10) {
                Text("↑↓←→ 选择 · ↩ 打开 · Esc 取消")
                    .font(.system(size: 12))
                    .foregroundStyle(helloSecondary)
                Spacer()
                Text("\(model.results.count) 项结果")
                    .font(.system(size: 12))
                    .foregroundStyle(helloSecondary)
            }
            .padding(.horizontal, 18)
            .frame(height: 38)
        }
        .frame(width: 780, height: 580)
        .background(helloSurface)
        .onAppear {
            searchFocused = true
            model.selectedIndex = 0
        }
        .onChange(of: model.query) { _ in
            model.selectedIndex = 0
            model.scheduleSearch()
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(helloSecondary)
            .padding(.horizontal, 2)
    }

    private func resultTile(_ result: QuickResult) -> some View {
        let selected = model.index(of: result) == model.selectedIndex
        let titleColor = selected ? helloAccent : helloText
        let iconBackground: Color
        switch result.kind {
        case .category: iconBackground = helloAccent
        default:
            if let hex = result.tintHex, let custom = quickLinkHexColor(hex) {
                iconBackground = custom
            } else {
                iconBackground = tileColor(for: result.title)
            }
        }
        return Button {
            onActivate(result)
        } label: {
            VStack(spacing: 6) {
                if result.kind != .category, let iconData = result.iconData, let image = NSImage(data: iconData) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10)
                            .fill(helloSurface)
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 27, height: 27)
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(helloBorder, lineWidth: 1)
                    }
                    .frame(width: 38, height: 38)
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10)
                            .fill(iconBackground)
                        Image(systemName: result.kind == .category ? result.symbol : "globe")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(.white)
                    }
                    .frame(width: 38, height: 38)
                }
                Text(result.title)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(titleColor)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 4)
            .background(
                RoundedRectangle(cornerRadius: 9)
                    .fill(selected ? helloAccentSoft : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9)
                    .stroke(selected ? helloAccent.opacity(0.35) : Color.clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).helloPointer()
        .id(result.id)
        .help("\(result.title) — \(result.subtitle)")
    }

    private func resultRow(_ result: QuickResult) -> some View {
        let selected = model.index(of: result) == model.selectedIndex
        let kindLabel: String
        let color: Color
        switch result.kind {
        case .log:
            kindLabel = "日志"; color = .orange
        case .todo:
            kindLabel = "待办"; color = helloAccent
        default:
            kindLabel = "笔记"; color = .green
        }
        return Button {
            onActivate(result)
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8).fill(color.opacity(0.14))
                    Image(systemName: result.symbol)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(color)
                }
                .frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 3) {
                    Text(result.title)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(selected ? helloAccent : helloText)
                        .lineLimit(1)
                    Text(result.subtitle)
                        .font(.system(size: 12.5))
                        .foregroundStyle(helloSecondary)
                        .lineLimit(1)
                }
                Spacer()
                Text(kindLabel)
                    .font(.system(size: 11.5))
                    .foregroundStyle(helloSecondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(helloSidebar, in: Capsule())
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 8).fill(selected ? helloAccentSoft : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).helloPointer()
        .id(result.id)
    }

    private func tileColor(for text: String) -> Color {
        let palette: [Color] = [
            Color(red: 0.2, green: 0.44, blue: 1.0),
            Color(red: 0.0, green: 0.72, blue: 0.42),
            Color(red: 0.48, green: 0.38, blue: 1.0),
            Color(red: 1.0, green: 0.49, blue: 0.0),
            Color(red: 0.96, green: 0.29, blue: 0.27),
            Color(red: 0.08, green: 0.79, blue: 0.79),
        ]
        let sum = text.unicodeScalars.reduce(0) { ($0 + Int($1.value)) % 997 }
        return palette[sum % palette.count]
    }
}

final class QuickLinkPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class QuickLinkPanelController: NSObject, NSWindowDelegate {
    private let panel: QuickLinkPanel
    private let model = QuickLinkPanelModel()
    private let appModel: AppModel
    private var keyMonitor: Any?
    private var previousApp: NSRunningApplication?

    init(appModel: AppModel) {
        self.appModel = appModel
        let rect = NSRect(x: 0, y: 0, width: 780, height: 580)
        panel = QuickLinkPanel(contentRect: rect, styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        model.appModel = appModel
        panel.title = "快速打开"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.delegate = self
        panel.isReleasedWhenClosed = false
        let root = QuickLinkPanelView(
            model: model,
            onActivate: { [weak self] result in self?.activate(result) },
            onCancel: { [weak self] in self?.cancel() }
        )
        panel.contentView = NSHostingView(rootView: root)
    }

    func toggle() {
        if panel.isVisible {
            cancel()
        } else {
            show()
        }
    }

    func show() {
        previousApp = NSWorkspace.shared.frontmostApplication
        model.query = ProcessInfo.processInfo.environment["HELLO_QUICK_QUERY"] ?? ""
        model.selectedIndex = 0
        Task { [weak self] in
            guard let self else { return }
            await self.model.load()
            self.panel.center()
            if let screen = NSScreen.main {
                let frame = screen.visibleFrame
                let size = self.panel.frame.size
                self.panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.maxY - size.height - 120))
            }
            self.panel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            self.installKeyMonitor()
        }
    }

    func hide() {
        removeKeyMonitor()
        panel.orderOut(nil)
    }

    func cancel() {
        hide()
        previousApp?.activate(options: [.activateIgnoringOtherApps])
    }

    private func activate(_ result: QuickResult) {
        hide()
        Task { [weak self] in
            guard let self else { return }
            switch result.action {
            case .openLink(let link, let query):
                do {
                    try await self.appModel.openQuickLink(link, query: query)
                } catch {
                    self.appModel.showToast(error.localizedDescription)
                }
            case .launchGroup(let group):
                await self.appModel.openQuickLinkGroup(group)
            case .openLog(let date):
                self.appModel.openLogFromQuickSearch(date: date)
            case .openTodo(let id):
                self.appModel.openTodoFromQuickSearch(id: id)
            case .openNote(let id):
                self.appModel.openNoteFromQuickSearch(id: id)
            }
        }
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel.isVisible else { return event }
            switch event.keyCode {
            case 53: // Esc
                self.cancel()
                return nil
            case 36, 76: // Return / Enter
                if let result = self.model.selectedResult() {
                    self.activate(result)
                    return nil
                }
            case 126: // Up
                self.model.move(.up)
                return nil
            case 125: // Down
                self.model.move(.down)
                return nil
            case 123: // Left
                self.model.move(.left)
                return nil
            case 124: // Right
                self.model.move(.right)
                return nil
            default:
                break
            }
            return event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard panel.isVisible else { return }
        hide()
    }
}
