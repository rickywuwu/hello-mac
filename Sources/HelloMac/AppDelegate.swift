import AppKit
import HelloMacCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var model: AppModel?
    private var mainWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var quickLinkPanel: QuickLinkPanelController?
    private var reminderScheduler: ReminderScheduler?
    private var statusItem: NSStatusItem?
    private var worldClockStatusItem: NSStatusItem?
    private var worldClockTimer: Timer?
    private var worldClockMenuItems: [NSMenuItem] = []
    private let worldClockZones: [(label: String, city: String, identifier: String)] = [
        ("中国", "北京", "Asia/Shanghai"),
        ("韩国", "首尔", "Asia/Seoul"),
        ("美西", "洛杉矶", "America/Los_Angeles"),
    ]
    private var doubleModifierLocalMonitor: Any?
    private var doubleModifierGlobalMonitor: Any?
    private var keyResetMonitor: Any?
    private var modifierTapOption = QuickLinkModifierOption.default
    private var modifierDown = false
    private var modifierDownAt: TimeInterval = 0
    private var lastModifierReleaseAt: TimeInterval?
    private var terminating = false
    private var hideObserver: NSObjectProtocol?
    private var terminateTimeoutWorkItem: DispatchWorkItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        do {
            let url = Repository.defaultDatabaseURL()
            let database = try Database(url: url)
            let model = AppModel(database: database)
            self.model = model
            quickLinkPanel = QuickLinkPanelController(appModel: model)
            let scheduler = ReminderScheduler(repository: model.repository)
            scheduler.appModel = model
            reminderScheduler = scheduler
            model.onDataChanged = { [weak scheduler] in
                scheduler?.reschedule()
            }
            model.onOpenMainWindow = { [weak self] in
                self?.showMainWindow()
            }
            model.hotKeyUpdater = { [weak self] shortcut in
                self?.configureQuickLinkShortcut(shortcut) ?? false
            }
            buildMenu()
            buildStatusItem()
            buildWorldClockStatusItem()
            showMainWindow()
            installDoubleModifierMonitor()
            hideObserver = NotificationCenter.default.addObserver(forName: NSApplication.didHideNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in _ = await self?.model?.flushActiveEditor?() }
            }
            Task { @MainActor in
                await model.bootstrap()
                _ = configureQuickLinkShortcut(model.quickLinkHotkey)
                scheduler.start()
                if ProcessInfo.processInfo.environment["HELLO_OPEN_QUICK_PANEL"] == "1" {
                    quickLinkPanel?.show()
                }
                if ProcessInfo.processInfo.environment["HELLO_OPEN_SETTINGS"] == "1" {
                    showSettingsWindow()
                }
            }
        } catch {
            OperationLog.shared.record(module: "启动", action: "打开数据", error: error.localizedDescription)
            let alert = NSAlert()
            alert.alertStyle = .critical
            alert.messageText = "Hello 无法启动"
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "退出")
            alert.runModal()
            NSApp.terminate(nil)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showMainWindow() }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if terminating { return .terminateNow }
        guard let model else { return .terminateNow }
        let shouldWait = model.flushActiveEditor != nil
        guard shouldWait else { return .terminateNow }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.terminating else { return }
            self.terminating = true
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        terminateTimeoutWorkItem?.cancel()
        terminateTimeoutWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: work)
        Task { @MainActor [weak self] in
            guard let self else { return }
            let ok = await model.flushActiveEditor?() ?? true
            self.terminateTimeoutWorkItem?.cancel()
            if self.terminating { return }
            self.terminating = true
            NSApp.reply(toApplicationShouldTerminate: ok)
            if !ok {
                self.terminating = false
                let alert = NSAlert()
                alert.messageText = "保存尚未完成"
                alert.informativeText = "内容尚未成功保存，已取消退出。请检查后重试。"
                alert.runModal()
            }
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        OperationLog.shared.record(module: "启动", action: "退出")
        OperationLog.shared.flush()
        worldClockTimer?.invalidate()
        worldClockTimer = nil
        if let hideObserver {
            NotificationCenter.default.removeObserver(hideObserver)
        }
        if let doubleModifierLocalMonitor {
            NSEvent.removeMonitor(doubleModifierLocalMonitor)
        }
        if let doubleModifierGlobalMonitor {
            NSEvent.removeMonitor(doubleModifierGlobalMonitor)
        }
        if let keyResetMonitor {
            NSEvent.removeMonitor(keyResetMonitor)
        }
    }

    // MARK: - 主窗口与设置窗口

    private func showMainWindow() {
        guard let model else { return }
        if let mainWindow {
            mainWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let root = MainView().environmentObject(model)
        let hosting = NSHostingView(rootView: root)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1320, height: 860),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Hello"
        window.minSize = NSSize(width: 1060, height: 680)
        window.contentView = hosting
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("HelloMainWindow")
        // 旧显示器布局失效时，避免主窗口恢复到不可见的屏幕外
        let hasVisibleArea = NSScreen.screens.contains { screen in
            let intersection = screen.visibleFrame.intersection(window.frame)
            return !intersection.isNull && intersection.width > 120 && intersection.height > 120
        }
        if !hasVisibleArea {
            window.center()
        }
        mainWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === mainWindow {
            sender.orderOut(nil)
            return false
        }
        return true
    }

    func showSettingsWindow() {
        guard let model else { return }
        if let settingsWindow {
            settingsWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let hosting = NSHostingView(rootView: SettingsView().environmentObject(model))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 700),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "设置"
        window.minSize = NSSize(width: 620, height: 540)
        window.contentView = hosting
        window.isReleasedWhenClosed = false
        settingsWindow = window
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func openSettingsAction() {
        showSettingsWindow()
    }

    @objc private func openQuickLinksAction() {
        quickLinkPanel?.toggle()
    }

    @objc private func showMainWindowAction() {
        showMainWindow()
    }

    @objc private func quitAction() {
        NSApp.terminate(nil)
    }

    // MARK: - 菜单、状态栏与快捷键

    private func buildMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "关于 Hello", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let prefs = appMenu.addItem(withTitle: "设置…", action: #selector(openSettingsAction), keyEquivalent: ",")
        prefs.target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隐藏 Hello", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "隐藏其他", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "全部显示", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let quit = appMenu.addItem(withTitle: "退出 Hello", action: #selector(quitAction), keyEquivalent: "q")
        quit.target = self
        appMenuItem.submenu = appMenu

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu

        let viewMenuItem = NSMenuItem()
        mainMenu.addItem(viewMenuItem)
        let viewMenu = NSMenu(title: "显示")
        let ql = viewMenu.addItem(withTitle: "快捷链接", action: #selector(openQuickLinksAction), keyEquivalent: "k")
        ql.keyEquivalentModifierMask = [.command, .shift]
        ql.target = self
        let showMain = viewMenu.addItem(withTitle: "显示主窗口", action: #selector(showMainWindowAction), keyEquivalent: "0")
        showMain.target = self
        viewMenuItem.submenu = viewMenu

        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "缩放", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenuItem.submenu = windowMenu
        NSApp.windowsMenu = windowMenu

        NSApp.mainMenu = mainMenu
    }

    private func buildStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            if let image = NSImage(systemSymbolName: "note.text", accessibilityDescription: "Hello") {
                image.isTemplate = true
                button.image = image
            } else {
                button.title = "Hello"
            }
        }
        let menu = NSMenu()
        let show = menu.addItem(withTitle: "显示 Hello", action: #selector(showMainWindowAction), keyEquivalent: "")
        show.target = self
        let ql = menu.addItem(withTitle: "快捷链接", action: #selector(openQuickLinksAction), keyEquivalent: "")
        ql.target = self
        menu.addItem(.separator())
        let quit = menu.addItem(withTitle: "退出 Hello", action: #selector(quitAction), keyEquivalent: "")
        quit.target = self
        item.menu = menu
        statusItem = item
    }

    /// 在菜单栏直接展示三地的小时和分钟；点击后用原生菜单查看地点与日期，避免再占用一个窗口。
    private func buildWorldClockStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = item.button else { return }
        if let image = NSImage(systemSymbolName: "clock", accessibilityDescription: "世界时间") {
            image.isTemplate = true
            button.image = image
            button.imagePosition = .imageLeading
        }
        button.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        button.toolTip = "中国、韩国、美西当前时间"
        button.setAccessibilityLabel("世界时间")

        let menu = NSMenu(title: "世界时间")
        menu.autoenablesItems = false
        let title = NSMenuItem(title: "世界时间", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        for _ in worldClockZones {
            let row = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            row.isEnabled = false
            worldClockMenuItems.append(row)
            menu.addItem(row)
        }
        menu.addItem(.separator())
        let show = menu.addItem(withTitle: "显示 Hello", action: #selector(showMainWindowAction), keyEquivalent: "")
        show.target = self
        let quickLinks = menu.addItem(withTitle: "快捷链接", action: #selector(openQuickLinksAction), keyEquivalent: "")
        quickLinks.target = self
        item.menu = menu
        worldClockStatusItem = item
        updateWorldClock()
        worldClockTimer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateWorldClock()
            }
        }
        if let worldClockTimer {
            RunLoop.main.add(worldClockTimer, forMode: .common)
        }
    }

    private func updateWorldClock() {
        let now = Date()
        let times = worldClockZones.map { zone in
            "\(shortClockLabel(for: zone.identifier, date: now))"
        }
        worldClockStatusItem?.button?.title = times.joined(separator: "  ")
        worldClockStatusItem?.button?.setAccessibilityValue(times.joined(separator: "，"))
        for (index, zone) in worldClockZones.enumerated() where index < worldClockMenuItems.count {
            let time = shortClockLabel(for: zone.identifier, date: now)
            let date = dateLabel(for: zone.identifier, date: now)
            worldClockMenuItems[index].title = "\(zone.label) · \(zone.city)    \(time)  \(date)"
        }
    }

    private func shortClockLabel(for identifier: String, date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: identifier)
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    private func dateLabel(for identifier: String, date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: identifier)
        formatter.dateFormat = "M月d日 EEEE"
        return formatter.string(from: date)
    }

    private func configureQuickLinkShortcut(_ shortcut: String) -> Bool {
        guard let option = QuickLinkModifierOption(rawValue: shortcut) else { return false }
        modifierTapOption = option
        resetModifierTap()
        return true
    }

    private func installDoubleModifierMonitor() {
        doubleModifierLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            Task { @MainActor in self?.handleModifierFlagsChanged(event) }
            return event
        }
        // Hello 退到后台后由全局 monitor 接收同一类 flagsChanged 事件，仍调用同一个处理函数。
        doubleModifierGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            Task { @MainActor in self?.handleModifierFlagsChanged(event) }
        }
        keyResetMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            Task { @MainActor in self?.resetModifierTap() }
            return event
        }
    }

    private func resetModifierTap() {
        modifierDown = false
        lastModifierReleaseAt = nil
    }

    private func handleModifierFlagsChanged(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let option = modifierTapOption
        guard option.keyCodes.contains(event.keyCode) else { return }
        if flags == option.flags {
            if !modifierDown {
                modifierDown = true
                modifierDownAt = event.timestamp
            }
            return
        }
        if flags.isEmpty && modifierDown {
            let now = event.timestamp
            let shortPress = now - modifierDownAt <= 0.6
            modifierDown = false
            if shortPress {
                if let last = lastModifierReleaseAt, now - last <= 0.35 {
                    lastModifierReleaseAt = nil
                    quickLinkPanel?.toggle()
                } else {
                    lastModifierReleaseAt = now
                }
            } else {
                lastModifierReleaseAt = nil
            }
            return
        }
        if flags != option.flags {
            resetModifierTap()
        }
    }
}
