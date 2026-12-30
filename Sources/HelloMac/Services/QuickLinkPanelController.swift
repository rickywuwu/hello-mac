import AppKit
import HelloMacCore
import SwiftUI

@MainActor
final class QuickLinkPanelModel: ObservableObject {
    @Published var links: [QuickLink] = []
    @Published var query: String = ""
    @Published var selectedIndex: Int = 0

    var filtered: [QuickLink] {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base = links.filter { link in
            if keyword.isEmpty { return true }
            let host = URL(string: link.url)?.host?.lowercased() ?? ""
            return link.name.lowercased().contains(keyword)
                || link.group.lowercased().contains(keyword)
                || host.contains(keyword)
                || link.url.lowercased().contains(keyword)
        }
        return base.sorted { a, b in
            let ao = a.lastOpenedAt ?? "", bo = b.lastOpenedAt ?? ""
            if ao != bo { return ao > bo }
            if a.group != b.group { return a.group.localizedCompare(b.group) == .orderedAscending }
            if a.sortOrder != b.sortOrder { return a.sortOrder < b.sortOrder }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    func moveSelection(_ delta: Int) {
        let count = filtered.count
        guard count > 0 else {
            selectedIndex = 0
            return
        }
        selectedIndex = max(0, min(count - 1, selectedIndex + delta))
    }

    func selectedLink() -> QuickLink? {
        let list = filtered
        guard !list.isEmpty else { return nil }
        let index = max(0, min(list.count - 1, selectedIndex))
        return list[index]
    }
}

private final class QuickLinkSearchField: NSTextField {
    override func doCommand(by selector: Selector) {
        // 交给面板的本地键盘监听处理 Esc/回车/上下键
        switch selector {
        case #selector(NSResponder.cancelOperation(_:)), #selector(NSResponder.insertNewline(_:)):
            return
        default:
            super.doCommand(by: selector)
        }
    }
}

struct QuickLinkPanelView: View {
    @ObservedObject var model: QuickLinkPanelModel
    let onOpen: (QuickLink) -> Void
    let onCancel: () -> Void
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜索名称、分组或主机名…", text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 16))
                    .focused($searchFocused)
                    .onSubmit {
                        if let link = model.selectedLink() { onOpen(link) }
                    }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)

            Divider()

            if model.filtered.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "link.badge.plus").font(.system(size: 28)).foregroundStyle(.secondary)
                    Text(model.links.isEmpty ? "还没有快捷链接，请先在快捷链接页添加。" : "没有匹配的快捷链接")
                        .foregroundStyle(.secondary)
                        .font(.system(size: 13))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(Array(model.filtered.enumerated()), id: \.element.id) { index, link in
                                Button {
                                    onOpen(link)
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "link")
                                            .foregroundStyle(index == model.selectedIndex ? Color.accentColor : .secondary)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(link.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                            Text(URL(string: link.url)?.host ?? link.url)
                                                .font(.system(size: 11))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                        if !link.group.isEmpty {
                                            Text(link.group)
                                                .font(.system(size: 11))
                                                .foregroundStyle(.secondary)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Color.secondary.opacity(0.12), in: Capsule())
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8)
                                            .fill(index == model.selectedIndex ? Color.accentColor.opacity(0.15) : Color.clear)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .id(link.id)
                            }
                        }
                        .padding(8)
                    }
                    .onChange(of: model.selectedIndex) { newValue in
                        let list = model.filtered
                        if newValue >= 0, newValue < list.count {
                            withAnimation(.easeInOut(duration: 0.12)) {
                                proxy.scrollTo(list[newValue].id, anchor: .center)
                            }
                        }
                    }
                }
            }

            Divider()
            HStack(spacing: 12) {
                Text("↑↓ 选择 · ↩ 打开 · Esc 取消").font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Text("Hello 快捷链接").font(.system(size: 11)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .frame(width: 620, height: 420)
        .background(.regularMaterial)
        .onAppear {
            searchFocused = true
            model.selectedIndex = 0
        }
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
        let rect = NSRect(x: 0, y: 0, width: 620, height: 420)
        panel = QuickLinkPanel(contentRect: rect, styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        panel.title = "快捷链接"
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
            onOpen: { [weak self] link in self?.open(link) },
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
        Task { [weak self] in
            guard let self else { return }
            do {
                self.model.links = try await self.appModel.repository.listQuickLinks()
            } catch {
                self.model.links = []
            }
            self.model.query = ""
            self.model.selectedIndex = 0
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

    private func open(_ link: QuickLink) {
        hide()
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.appModel.openQuickLink(link)
            } catch {
                self.appModel.showToast(error.localizedDescription)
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
                if let link = self.model.selectedLink() {
                    self.open(link)
                    return nil
                }
            case 126: // Up
                self.model.moveSelection(-1)
                return nil
            case 125: // Down
                self.model.moveSelection(1)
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
