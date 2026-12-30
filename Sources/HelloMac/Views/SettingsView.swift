import AppKit
import HelloMacCore
import SwiftUI
import UserNotifications

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var displayName = ""
    @State private var counts: [String: Int] = [:]
    @State private var notificationStatus = "检查中…"
    @State private var busy = false
    @State private var statusText = ""
    @State private var restoreCandidate: URL?
    @State private var restoreManifest: BackupManifest?
    @State private var errorMessage: String?
    @State private var nameTask: Task<Void, Never>?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                section("外观") {
                    Picker("主题", selection: Binding(get: { model.themeMode }, set: { value in
                        Task { await model.setThemeMode(value) }
                    })) {
                        Text("跟随系统").tag("system")
                        Text("浅色").tag("light")
                        Text("深色").tag("dark")
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 360)
                }

                section("基础") {
                    HStack {
                        Text("问候语称呼").frame(width: 110, alignment: .leading)
                        TextField("可选，例如：Ricky", text: $displayName)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 280)
                            .onChange(of: displayName) { newValue in
                                nameTask?.cancel()
                                nameTask = Task {
                                    try? await Task.sleep(nanoseconds: 350_000_000)
                                    guard !Task.isCancelled else { return }
                                    await model.setDisplayName(newValue)
                                }
                            }
                    }
                    HStack {
                        Text("快捷链接快捷键").frame(width: 110, alignment: .leading)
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
                        .frame(width: 180)
                        Text("前台也可在 350ms 内双击 Command 唤起").font(.system(size: 11.5)).foregroundStyle(.secondary)
                    }
                }

                section("消息提醒") {
                    HStack {
                        Text("系统通知权限：\(notificationStatus)").font(.system(size: 12.5))
                        Spacer()
                        Button("请求权限") {
                            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in
                                refreshNotificationStatus()
                            }
                        }
                        Button("打开系统设置") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                    Text("提醒仅在 Hello 进程运行期间发送；进程退出后不保证提醒。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }

                section("数据备份与导出") {
                    HStack {
                        Text("备份目录").frame(width: 110, alignment: .leading)
                        Text(model.backupDirectory)
                            .font(.system(size: 12))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                        Spacer()
                        Button("选择目录") { chooseBackupDirectory() }
                    }
                    Text("当前数据：日志 \(counts["logs"] ?? 0) 篇 · 笔记 \(counts["notes"] ?? 0) 条 · 待办 \(counts["todos"] ?? 0) 项 · 日程 \(counts["events"] ?? 0) 项 · 快捷链接 \(counts["quickLinks"] ?? 0) 条 · 图片 \(counts["assets"] ?? 0) 张")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 10) {
                        Button {
                            Task { await exportSnapshot() }
                        } label: {
                            Label("导出完整备份", systemImage: "archivebox")
                        }
                        .disabled(busy)
                        Button {
                            Task { await exportMarkdown() }
                        } label: {
                            Label("导出 Markdown", systemImage: "doc.text")
                        }
                        .disabled(busy)
                        Button {
                            chooseRestoreFolder()
                        } label: {
                            Label("导入恢复", systemImage: "arrow.counterclockwise")
                        }
                        .disabled(busy)
                    }
                    if busy {
                        ProgressView().controlSize(.small)
                    }
                    if !statusText.isEmpty {
                        Text(statusText).font(.system(size: 12)).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    Text("完整备份包含独立 SQLite 快照与 manifest.json；Markdown 适合阅读归档，不承担完整恢复。恢复前会先校验完整性、版本与外键，并自动保留恢复前快照。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }

                Text("Hello \(AppInfo.versionLabel) · 纯本地、离线可用的 macOS 工作台 · 作者：Ricky")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
            }
            .padding(24)
        }
        .background(helloCanvas)
        .onAppear {
            displayName = model.displayName
            refreshCounts()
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
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(helloSurface))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(helloBorder, lineWidth: 1))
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
