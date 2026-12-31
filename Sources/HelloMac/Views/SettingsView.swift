import AppKit
import HelloMacCore
import SwiftUI
import UserNotifications

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var displayName = ""
    @State private var counts: [String: Int] = [:]
    @State private var notificationStatus = "检查中…"
    @State private var scheduledSummary = "待提醒：检查中…"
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
                Text("设置")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(helloText)

                section("关于") {
                    HStack(spacing: 14) {
                        Image(nsImage: NSApp.applicationIconImage)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 54, height: 54)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .shadow(color: Color.black.opacity(0.12), radius: 5, x: 0, y: 2)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Hello")
                                .font(.system(size: 21, weight: .bold, design: .rounded))
                                .foregroundStyle(helloText)
                            Text("版本 \(AppInfo.versionLabel)")
                                .font(.system(size: 13))
                                .foregroundStyle(helloSecondary)
                        }
                        Spacer()
                    }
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
                        TextField("例如：Ricky", text: $displayName)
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
                        Text("前台双击 Command 也可唤起")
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
                    Text("输入后按所选间隔自动保存，切换页面或退出前也会保存。")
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
                    Text("到点后会收到通知，应用退出后仍有效。")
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
                            Label("导出文档", systemImage: "doc.text")
                        }
                        .helloPointer()
                        .disabled(busy)
                        Button {
                            Task { await exportOperationLog() }
                        } label: {
                            Label("导出运行记录", systemImage: "list.bullet.rectangle")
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
                    Text("完整备份可恢复全部数据；导出文档适合阅读归档；运行记录只包含异常与慢操作耗时，不含笔记正文。恢复前会自动备份当前数据。")
                        .font(.system(size: 12.5))
                        .foregroundStyle(helloSecondary)
                        .lineSpacing(3)
                }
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
                            testStatus = "权限已更新"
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
                content.subtitle = "测试通知"
                content.body = "这是一条测试通知。"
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
                            testStatus = "已发送测试提醒"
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
            case .denied: text = "已拒绝"
            case .notDetermined: text = "未开启"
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
                text = "待提醒：暂无"
            } else if let nextDate {
                text = "待提醒：\(scheduled.count) 条 · 最近 \(DateHelper.displayShort(DateHelper.key(from: nextDate))) \(DateHelper.timeOfDay(from: nextDate))"
            } else {
                text = "待提醒：\(scheduled.count) 条"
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
            statusText = "文档已导出：\(folder.path)"
            model.showToast("文档已导出")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func exportOperationLog() async {
        busy = true
        statusText = ""
        defer { busy = false }
        let content = await OperationLog.shared.exportText()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let root = URL(fileURLWithPath: model.backupDirectory, isDirectory: true)
        let url = root.appendingPathComponent("运行记录-\(formatter.string(from: Date())).txt")
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try content.write(to: url, atomically: true, encoding: .utf8)
            statusText = "运行记录已导出：\(url.path)"
            model.showToast("运行记录已导出")
        } catch {
            OperationLog.shared.record(module: "备份", action: "导出运行记录", error: error.localizedDescription)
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
