import AppKit
import Foundation
import HelloMacCore
import UserNotifications

/// 单一提醒调度器：进程运行期间按最近触发点检查，使用 UserNotifications 发本地通知
@MainActor
final class ReminderScheduler: NSObject, UNUserNotificationCenterDelegate {
    private let repository: Repository
    private var timer: Timer?
    private var isChecking = false
    private var observers: [NSObjectProtocol] = []
    weak var appModel: AppModel?

    init(repository: Repository) {
        self.repository = repository
        super.init()
    }

    func start() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkReminders() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        let wake = NotificationCenter.default.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.checkReminders() }
        }
        let zone = NotificationCenter.default.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.checkReminders() }
        }
        observers = [wake, zone]
        checkReminders()
    }

    deinit {
        timer?.invalidate()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    func reschedule() {
        checkReminders()
    }

    func checkReminders() {
        guard !isChecking else { return }
        isChecking = true
        Task { [weak self] in
            guard let self else { return }
            await self.runCheck(now: Date())
            self.isChecking = false
        }
    }

    private func runCheck(now: Date) async {
        let today = DateHelper.todayKey()
        let from = DateHelper.addDays(-1, to: today)
        let to = DateHelper.addDays(7, to: today)
        guard let occurrences = try? await repository.calendarOccurrences(from: from, to: to) else { return }
        for occurrence in occurrences {
            guard let reminderDate = RecurrenceEngine.reminderDate(for: occurrence) else { continue }
            guard reminderDate <= now else { continue }
            let overdue = now.timeIntervalSince(reminderDate)
            guard overdue <= 24 * 3600 else { continue }
            if occurrence.isTodo && occurrence.completed { continue }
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
            let hasReceipt = (try? await repository.hasReminderReceipt(itemType: type, itemId: occurrence.itemId, ruleVersion: occurrence.repeatVersion, occurrenceKey: occurrence.occurrenceDate, reminderAt: reminderKey)) ?? false
            if hasReceipt { continue }
            let content = UNMutableNotificationContent()
            content.title = occurrence.title
            let timeText = occurrence.allDay ? "全天" : DateHelper.timeString(minutes: occurrence.startMinutes)
            content.body = occurrence.isTodo ? "待办提醒 · \(timeText)" : "日程提醒 · \(timeText)"
            content.sound = .default
            let request = UNNotificationRequest(
                identifier: "\(type)-\(occurrence.itemId)-\(occurrence.repeatVersion)-\(occurrence.occurrenceDate)-\(reminderKey)",
                content: content,
                trigger: nil
            )
            do {
                try await UNUserNotificationCenter.current().add(request)
                try? await repository.recordReminderReceipt(itemType: type, itemId: occurrence.itemId, ruleVersion: occurrence.repeatVersion, occurrenceKey: occurrence.occurrenceDate, reminderAt: reminderKey)
            } catch {
                // 通知权限被拒绝或系统拒绝时保持静默，设置页提供权限指引
            }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
