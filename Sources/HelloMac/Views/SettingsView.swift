import AppKit
import HelloMacCore
import SwiftUI
import UserNotifications

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var displayName = ""
    @State private var counts: [String: Int] = [:]
    @State private var notificationStatus = "检查中…"
    @State private var scheduledSummary = "已排期提醒：检查中…"
    @State private var busy = false
    @State private var statusText = ""
    @State private var testStatus = ""
    @State private var sendingTest = false
    @State private var restoreCandidate: URL?
    @State private var restoreManifest: BackupManifest?
    @State private var errorMessage: String?
    @State private var nameTask: Task<Void, Never>?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("设置")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(helloText)
                    Text("个性化、提醒与本地数据管理")
                        .font(.system(size: 13.5))
                        .foregroundStyle(helloSecondary)
                }

                section("外观") {
                    Picker("主题", selection: Binding(get: { model.themeMode }, set: { value in
                        Task { await model.setThemeMode(value) }
                    })) {
                        Text("跟随系统").tag("system")
                        Text("浅色").tag("light")
                        Text("深色").tag("dark")
                    }
                    .pickerStyle(.segmented).helloPointer()
                    .frame(maxWidth: 420)
                }

                section("基础") {
                    HStack(spacing: 12) {
                        Text("问候语称呼").frame(width: 120, alignment: .leading)
                        TextField("可选，例如：Ricky", text: $displayName)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 13.5))
                            .frame(maxWidth: 300)
                            .onChange(of: displayName) { newValue in
                                nameTask?.cancel()
                                nameTask = Task {
                                    try? await Task.sleep(nanoseconds: 350_000_000)
                                    guard !Task.isCancelled else { return }
                                    await model.setDisplayName(newValue)
                                }
                            }
                    }
                    HStack(spacing: 12) {
                        Text("快捷链接快捷键").frame(width: 120, alignment: .leading)
                        Picker("", selection: Binding(get: { model.quickLinkHotkey }, set: { value in
                            Task {
                                let ok = await model.setQuickLinkHotkey(value)
                                if !ok { model.showToast("该快捷键已被占用，已保留原绑定") }
                            }
                        })) {
                            ForEach(HotKeyOption.allCases) { option in
                                Text(option.label).tag(option.rawValue)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 190)
                        Text("前台也可在 350ms 内双击 Command 唤起")
                            .font(.system(size: 12.5))
                            .foregroundStyle(helloSecondary)
                    }
                }

                section("自动保存") {
                    HStack(spacing: 12) {
                        Text("自动保存间隔").frame(width: 120, alignment: .leading)
                        Picker("", selection: Binding(get: { model.autoSaveInterval }, set: { value in
                            Task { await model.setAutoSaveInterval(value) }
                        })) {
                            ForEach(AppModel.autoSaveIntervalOptions, id: \.self) { seconds in
                                Text(AppModel.autoSaveIntervalLabel(seconds)).tag(seconds)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .helloPointer()
                        .frame(maxWidth: 360)
                    }
                    Text("工作日志与工作笔记在输入后按该间隔写入本地 SQLite；降低保存频率可减少磁盘写入与笔记搜索索引重建。切换页面时会在后台立即保存而不阻塞界面，退出前会等待保存完成，不会丢失已输入内容。")
                        .font(.system(size: 12.5))
                        .foregroundStyle(helloSecondary)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }

                section("消息提醒") {
                    HStack(spacing: 12) {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(notificationStatus == "已允许" || notificationStatus == "临时允许" ? Color.green : Color.orange)
                                .frame(width: 7, height: 7)
                            Text("系统通知权限：\(notificationStatus)")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(helloText)
                        }
                        Spacer()
                        Button("请求权限") {
                            requestNotificationPermission()
                        }
                        .helloPointer()
                        Button("打开系统设置") {
                            openNotificationSystemSettings()
                        }
                        .helloPointer()
                    }
                    HStack(spacing: 8) {
                        Image(systemName: "clock.badge.checkmark")
                            .font(.system(size: 12.5))
                            .foregroundStyle(helloSecondary)
                        Text(scheduledSummary)
                            .font(.system(size: 12.5))
                            .foregroundStyle(helloSecondary)
                    }
                    HStack(spacing: 10) {
                        Button {
                            sendTestReminder()
                        } label: {
                            Label("发送测试提醒", systemImage: "bell.badge")
                        }
                        .helloPointer()
                        .disabled(sendingTest)
                        if !testStatus.isEmpty {
                            Text(testStatus)
                                .font(.system(size: 12.5))
                                .foregroundStyle(testStatus.contains("失败") || testStatus.contains("未开启") ? .red : helloSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Text("提醒由 macOS 系统通知中心定时发送：到点后应用前台会显示横幅并播放提示音，应用退出后已排期的提醒仍会按时送达。若收不到提醒，请先确认系统通知权限已允许，再用「发送测试提醒」验证。")
                        .font(.system(size: 12.5))
                        .foregroundStyle(helloSecondary)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }

                section("数据备份与导出") {
                    HStack(spacing: 12) {
                        Text("备份目录").frame(width: 120, alignment: .leading)
                        Text(model.backupDirectory)
                            .font(.system(size: 13))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                        Spacer()
                        Button("选择目录") { chooseBackupDirectory() }
                            .helloPointer()
                    }
                    Text("当前数据：日志 \(counts["logs"] ?? 0) 篇 · 笔记 \(counts["notes"] ?? 0) 条 · 待办 \(counts["todos"] ?? 0) 项 · 日程 \(counts["events"] ?? 0) 项 · 快捷链接 \(counts["quickLinks"] ?? 0) 条 · 图片 \(counts["assets"] ?? 0) 张")
                        .font(.system(size: 13))
                        .foregroundStyle(helloSecondary)
                    HStack(spacing: 10) {
                        Button {
                            Task { await exportSnapshot() }
                        } label: {
                            Label("导出完整备份", systemImage: "archivebox")
                        }
                        .helloPointer()
                        .disabled(busy)
                        Button {
                            Task { await exportMarkdown() }
                        } label: {
                            Label("导出 Markdown", systemImage: "doc.text")
                        }
                        .helloPointer()
                        .disabled(busy)
                        Button {
                            chooseRestoreFolder()
                        } label: {
                            Label("导入恢复", systemImage: "arrow.counterclockwise")
                        }
                        .helloPointer()
                        .disabled(busy)
                    }
                    if busy {
                        ProgressView().controlSize(.small)
                    }
                    if !statusText.isEmpty {
                        Text(statusText)
                            .font(.system(size: 12.5))
                            .foregroundStyle(helloSecondary)
                            .textSelection(.enabled)
                    }
                    Text("完整备份包含独立快照 Hello.hellobackup 与 manifest.json（兼容导入旧版 Hello.sqlite3）；Markdown 适合阅读归档，不承担完整恢复。恢复前会先校验完整性、版本与外键，并自动保留恢复前快照。")
                        .font(.system(size: 12.5))
                        .foregroundStyle(helloSecondary)
                        .lineSpacing(3)
                }

                Text("Hello \(AppInfo.versionLabel) · 纯本地、离线可用的 macOS 工作台 · 作者：Ricky")
                    .font(.system(size: 12.5))
                    .foregroundStyle(helloSecondary.opacity(0.75))
            }
            .padding(32)
            .frame(maxWidth: 760, alignment: .leading)
        }
        .background(helloCanvas)
        .onAppear {
            displayName = model.displayName
            refreshCounts()
            refreshNotificationStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshNotificationStatus()
        }
        .onChange(of: model.displayName) { newValue in
            if newValue != displayName { displayName = newValue }
        }
        .alert("恢复备份", isPresented: Binding(get: { restoreCandidate != nil }, set: { if !$0 { restoreCandidate = nil; restoreManifest = nil } })) {
            Button("取消", role: .cancel) {
                restoreCandidate = nil
                restoreManifest = nil
            }
            Button("覆盖并恢复", role: .destructive) {
                if let folder = restoreCandidate { Task { await restore(folder) } }
            }
        } message: {
            if let manifest = restoreManifest {
                Text("将恢复：日志 \(manifest.logs) 篇、笔记 \(manifest.notes) 条、待办 \(manifest.todos) 项、日程 \(manifest.events) 项、快捷链接 \(manifest.quickLinks) 条、图片 \(manifest.assets) 张。将覆盖当前全部数据，确定继续吗？")
            } else {
                Text("确定使用该备份覆盖当前数据吗？")
            }
        }
        .alert("操作失败", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(helloText)
            content()
                .font(.system(size: 13.5))
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(helloSurface))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(helloBorder, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.035), radius: 8, x: 0, y: 2)
    }

    private func requestNotificationPermission() {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            DispatchQueue.main.async {
                switch settings.authorizationStatus {
                case .denied:
                    testStatus = "通知权限已被关闭，请在系统设置中开启 Hello 通知"
                    openNotificationSystemSettings()
                default:
                    center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in
                        DispatchQueue.main.async {
                            model.refreshReminders()
                            refreshNotificationStatus()
                            testStatus = "权限请求已完成，可点击「发送测试提醒」验证效果"
                        }
                    }
                }
            }
        }
    }

    private func openNotificationSystemSettings() {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.rickywuwu.hello.native"
        let raw = "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(bundleID)"
        if let url = URL(string: raw) {
            NSWorkspace.shared.open(url)
        }
    }

    private func sendTestReminder() {
        sendingTest = true
        testStatus = ""
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, error in
            DispatchQueue.main.async {
                refreshNotificationStatus()
                if let error {
                    testStatus = "请求通知权限失败：\(error.localizedDescription)"
                    sendingTest = false
                    return
                }
                guard granted else {
                    testStatus = "通知权限未开启，请点击「打开系统设置」允许 Hello 通知"
                    sendingTest = false
                    return
                }
                model.refreshReminders()
                let content = UNMutableNotificationContent()
                content.title = "Hello 测试提醒"
                content.subtitle = "定时提醒工作正常"
                content.body = "这是一条验证系统通知权限与提醒调度的测试通知。"
                content.sound = .default
                let request = UNNotificationRequest(
                    identifier: "hello-reminder-test-\(UUID().uuidString)",
                    content: content,
                    trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
                )
                center.add(request) { addError in
                    DispatchQueue.main.async {
                        if let addError {
                            testStatus = "测试提醒发送失败：\(addError.localizedDescription)"
                        } else {
                            testStatus = "已发送测试提醒，1 秒后应出现系统通知横幅"
                        }
                        sendingTest = false
                        refreshNotificationStatus()
                    }
                }
            }
        }
    }

    private func refreshCounts() {
        Task {
            counts = (try? await model.repository.dataCounts()) ?? [:]
            displayName = model.displayName
        }
    }

    private func refreshNotificationStatus() {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let text: String
            switch settings.authorizationStatus {
            case .authorized: text = "已允许"
            case .denied: text = "已拒绝（可在系统设置中开启）"
            case .notDetermined: text = "未请求"
            case .provisional: text = "临时允许"
            @unknown default: text = "未知"
            }
            DispatchQueue.main.async {
                notificationStatus = text
                refreshScheduledSummary()
            }
        }
    }

    private func refreshScheduledSummary() {
        UNUserNotificationCenter.current().getPendingNotificationRequests { requests in
            let scheduled = requests.filter { $0.identifier.hasPrefix("hello-schedule-") }
            let nextDate = scheduled
                .compactMap { ($0.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() }
                .min()
            let text: String
            if scheduled.isEmpty {
                text = "已排期提醒：暂无（开启提醒的事项保存后会自动排期）"
            } else if let nextDate {
                text = "已排期提醒：\(scheduled.count) 条 · 最近一条 \(DateHelper.displayShort(DateHelper.key(from: nextDate))) \(DateHelper.timeOfDay(from: nextDate))"
            } else {
                text = "已排期提醒：\(scheduled.count) 条"
            }
            DispatchQueue.main.async {
                scheduledSummary = text
            }
        }
    }

    private func chooseBackupDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: model.backupDirectory)
        if panel.runModal() == .OK, let url = panel.url {
            Task {
                await model.setBackupDirectory(url.path)
                refreshCounts()
            }
        }
    }

    private func exportSnapshot() async {
        busy = true
        statusText = ""
        defer { busy = false }
        do {
            let folder = try await model.exportFullBackup()
            statusText = "完整备份已导出：\(folder.path)"
            model.showToast("完整备份已导出")
            refreshCounts()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func exportMarkdown() async {
        busy = true
        statusText = ""
        defer { busy = false }
        do {
            let folder = try await model.exportMarkdownArchive()
            statusText = "Markdown 已导出：\(folder.path)"
            model.showToast("Markdown 已导出")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func chooseRestoreFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: model.backupDirectory)
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let validated = try BackupService.validateBackupFolder(url)
                restoreManifest = validated.manifest
                restoreCandidate = url
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func restore(_ folder: URL) async {
        busy = true
        statusText = ""
        defer {
            busy = false
            restoreCandidate = nil
            restoreManifest = nil
        }
        do {
            let manifest = try await model.restoreBackup(from: folder)
            statusText = "已恢复备份（日志 \(manifest.logs)、笔记 \(manifest.notes)、待办 \(manifest.todos)、日程 \(manifest.events)、快捷链接 \(manifest.quickLinks)）"
            model.showToast("备份已恢复")
            refreshCounts()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
