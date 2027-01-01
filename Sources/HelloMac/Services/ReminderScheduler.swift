import AppKit
import Foundation
import HelloMacCore
@preconcurrency import UserNotifications

/// 提醒调度器：使用系统本地通知按提醒时间精确排期，应用运行时展示横幅并播放提示音，退出后仍由系统按时送达
@MainActor
final class ReminderScheduler: NSObject, UNUserNotificationCenterDelegate {
    private let repository: Repository
    private var timer: Timer?
    private var isChecking = false
    private var pendingCheck = false
    private var debounceTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    weak var appModel: AppModel?

    /// 调度器生成的提醒标识前缀（不触碰设置页的测试提醒标识）
    private static let identifierPrefix = "hello-schedule-"
    private static let maxScheduledRequests = 60
    private static let scheduleDaysAhead = 30

    init(repository: Repository, appModel: AppModel? = nil) {
        self.repository = repository
        self.appModel = appModel
        super.init()
    }

    /// 必须在 applicationDidFinishLaunching 返回前同步注册，确保冷启动点击通知也能收到响应。
    func installDelegate() {
        UNUserNotificationCenter.current().delegate = self
    }

    func start() {
        let center = UNUserNotificationCenter.current()
        installDelegate()
        center.getNotificationSettings { _ in
            Task { @MainActor [weak self] in self?.reschedule() }
        }
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.reschedule() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        let wake = NotificationCenter.default.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.reschedule() }
        }
        let zone = NotificationCenter.default.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.reschedule() }
        }
        let active = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.reschedule() }
        }
        observers = [wake, zone, active]
        reschedule()
    }

    deinit {
        timer?.invalidate()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    /// 数据变更、权限变化或应用回到前台时重新同步系统通知排期；短时间多次变更合并为一次
    func reschedule() {
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            self?.checkReminders()
        }
    }

    func checkReminders() {
        if isChecking {
            pendingCheck = true
            return
        }
        isChecking = true
        Task { [weak self] in
            guard let self else { return }
            await self.runCheck(now: Date())
            self.isChecking = false
            if self.pendingCheck {
                self.pendingCheck = false
                self.checkReminders()
            }
        }
    }

    private func runCheck(now: Date) async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }

        let today = DateHelper.todayKey()
        let from = DateHelper.addDays(-1, to: today)
        let to = DateHelper.addDays(Self.scheduleDaysAhead, to: today)
        guard let occurrences = try? await repository.calendarOccurrences(from: from, to: to) else { return }

        struct Candidate {
            let occurrence: ItemOccurrence
            let reminderDate: Date
            let identifier: String
            let reminderKey: String
        }

        var candidates: [Candidate] = []
        for occurrence in occurrences {
            if occurrence.isTodo && occurrence.completed { continue }
            guard let reminderDate = RecurrenceEngine.reminderDate(for: occurrence) else { continue }
            if occurrence.kind == .event {
                let endMoment: Date?
                if occurrence.allDay {
                    endMoment = DateHelper.dateTime(from: occurrence.endDate, minutes: 23 * 60 + 59)
                } else {
                    endMoment = DateHelper.dateTime(from: occurrence.endDate, minutes: occurrence.endMinutes ?? 23 * 60 + 59)
                }
                if let endMoment, now > endMoment { continue }
            }
            let reminderKey = String(Int(reminderDate.timeIntervalSince1970))
            let type = occurrence.kind.rawValue
            let identifier = "\(Self.identifierPrefix)\(type)-\(occurrence.itemId)-\(occurrence.repeatVersion)-\(occurrence.occurrenceDate)-\(reminderKey)"
            candidates.append(Candidate(occurrence: occurrence, reminderDate: reminderDate, identifier: identifier, reminderKey: reminderKey))
        }
        candidates.sort { $0.reminderDate < $1.reminderDate }

        let deliveredIDs = Set((await center.deliveredNotifications()).map(\.request.identifier))
        var scheduled: [Candidate] = []
        var immediate: [Candidate] = []
        var receipts: [(itemType: String, itemId: String, ruleVersion: Int, occurrenceKey: String, reminderAt: String)] = []

        for candidate in candidates {
            let occurrence = candidate.occurrence
            let type = occurrence.kind.rawValue
            if candidate.reminderDate > now.addingTimeInterval(1) {
                if scheduled.count < Self.maxScheduledRequests {
                    scheduled.append(candidate)
                }
                continue
            }
            // 已过期提醒仅在 24 小时内补发一次，避免历史事项反复打扰
            guard now.timeIntervalSince(candidate.reminderDate) <= 24 * 3600 else { continue }
            let hasReceipt = (try? await repository.hasReminderReceipt(
                itemType: type,
                itemId: occurrence.itemId,
                ruleVersion: occurrence.repeatVersion,
                occurrenceKey: occurrence.occurrenceDate,
                reminderAt: candidate.reminderKey
            )) ?? false
            if hasReceipt { continue }
            if deliveredIDs.contains(candidate.identifier) {
                receipts.append((
                    itemType: type,
                    itemId: occurrence.itemId,
                    ruleVersion: occurrence.repeatVersion,
                    occurrenceKey: occurrence.occurrenceDate,
                    reminderAt: candidate.reminderKey
                ))
                continue
            }
            if immediate.count < 5 {
                immediate.append(candidate)
            }
        }

        // 清理已删除/已修改事项的旧排期，并只增量更新有变化的系统通知请求
        let keepIDs = Set(scheduled.map(\.identifier)).union(immediate.map(\.identifier))
        let pending = await center.pendingNotificationRequests()
        let pendingByID = Dictionary(uniqueKeysWithValues: pending.map { ($0.identifier, $0) })
        let stale = pending
            .map(\.identifier)
            .filter { $0.hasPrefix(Self.identifierPrefix) && !keepIDs.contains($0) }
        if !stale.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: stale)
        }

        for candidate in scheduled {
            let content = makeContent(for: candidate.occurrence)
            if let existing = pendingByID[candidate.identifier],
               existing.content.title == content.title,
               existing.content.subtitle == content.subtitle,
               existing.content.body == content.body {
                continue
            }
            let request = UNNotificationRequest(
                identifier: candidate.identifier,
                content: content,
                trigger: UNCalendarNotificationTrigger(
                    dateMatching: calendarComponents(from: candidate.reminderDate),
                    repeats: false
                )
            )
            do {
                try await center.add(request)
                receipts.append((
                    itemType: candidate.occurrence.kind.rawValue,
                    itemId: candidate.occurrence.itemId,
                    ruleVersion: candidate.occurrence.repeatVersion,
                    occurrenceKey: candidate.occurrence.occurrenceDate,
                    reminderAt: candidate.reminderKey
                ))
            } catch {
                // 权限被撤销或系统拒绝时保持静默，设置页提供权限状态与测试提醒入口
            }
        }

        for candidate in immediate {
            let request = UNNotificationRequest(
                identifier: candidate.identifier,
                content: makeContent(for: candidate.occurrence),
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
            )
            do {
                try await center.add(request)
                receipts.append((
                    itemType: candidate.occurrence.kind.rawValue,
                    itemId: candidate.occurrence.itemId,
                    ruleVersion: candidate.occurrence.repeatVersion,
                    occurrenceKey: candidate.occurrence.occurrenceDate,
                    reminderAt: candidate.reminderKey
                ))
            } catch {
                // 同上，保留回执未写入状态以便权限恢复后重试
            }
        }

        if !receipts.isEmpty {
            try? await repository.recordReminderReceipts(receipts)
        }
    }

    private func calendarComponents(from date: Date) -> DateComponents {
        var components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        components.calendar = Calendar.current
        components.timeZone = TimeZone.current
        return components
    }

    private func makeContent(for occurrence: ItemOccurrence) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = occurrence.title
        let timeText = occurrence.allDay ? "全天" : DateHelper.timeString(minutes: occurrence.startMinutes)
        content.subtitle = occurrence.isTodo ? "待办提醒 · \(timeText)" : "日程提醒 · \(timeText)"
        let note = occurrence.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        content.body = note.isEmpty ? "点击返回 Hello 查看详情" : note
        content.userInfo = [
            "helloItemType": occurrence.kind.rawValue,
            "helloItemId": occurrence.itemId,
            "helloOccurrenceDate": occurrence.occurrenceDate,
        ]
        content.sound = .default
        return content
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        // 仅在用户点击通知打开应用时定位事项；关闭/清除通知不唤起窗口、不切换页面。
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else {
            completionHandler()
            return
        }
        let info = response.notification.request.content.userInfo
        let itemType = info["helloItemType"] as? String
        let itemId = info["helloItemId"] as? String
        let occurrenceDate = info["helloOccurrenceDate"] as? String
        Task { @MainActor [weak self] in
            if let itemType, let itemId, let occurrenceDate {
                self?.appModel?.openScheduledItem(
                    itemType: itemType,
                    itemId: itemId,
                    occurrenceDate: occurrenceDate
                )
            }
            completionHandler()
        }
    }
}
