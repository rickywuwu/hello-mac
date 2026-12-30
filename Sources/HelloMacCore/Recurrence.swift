import Foundation

/// 循环日程展开与提醒时间计算（纯逻辑，便于单元测试）
public enum RecurrenceEngine {
    /// 按本地日历计算重复发生的起始日期
    public static func occurrenceDates(
        anchor: String,
        rule: RepeatRule,
        until: String?,
        range: ClosedRange<String>
    ) -> [String] {
        let rangeStart = range.lowerBound
        let rangeEnd = range.upperBound
        let endLimit = min(until ?? rangeEnd, rangeEnd)
        guard !rangeEnd.isEmpty, anchor <= rangeEnd else { return [] }
        if rule == .none {
            return anchor >= rangeStart && anchor <= rangeEnd ? [anchor] : []
        }
        var dates: [String] = []
        var cursor = anchor
        if rule == .weekdays {
            // 起点若在周末，首次发生顺延到下一个工作日
            while DateHelper.weekday(of: cursor) == 1 || DateHelper.weekday(of: cursor) == 7 {
                cursor = DateHelper.addDays(1, to: cursor)
            }
        }
        var guardCount = 0
        while cursor <= endLimit && guardCount < 20000 {
            guardCount += 1
            if cursor >= rangeStart {
                dates.append(cursor)
            }
            let next: String
            switch rule {
            case .none:
                next = endLimit
            case .daily:
                next = DateHelper.addDays(1, to: cursor)
            case .weekdays:
                next = DateHelper.addDays(1, to: cursor)
            case .weekly:
                next = DateHelper.addDays(7, to: cursor)
            case .monthly:
                next = nextMonthly(anchor: anchor, cursor: cursor)
            }
            if rule == .weekdays {
                // 跳过周末
                var candidate = next
                while DateHelper.weekday(of: candidate) == 1 || DateHelper.weekday(of: candidate) == 7 {
                    candidate = DateHelper.addDays(1, to: candidate)
                }
                cursor = candidate
            } else {
                cursor = next
            }
        }
        return dates
    }

    private static func nextMonthly(anchor: String, cursor: String) -> String {
        guard let anchorDate = DateHelper.date(fromKey: anchor), let cursorDate = DateHelper.date(fromKey: cursor) else {
            return DateHelper.addDays(31, to: cursor)
        }
        let calendar = Calendar(identifier: .gregorian)
        let anchorDay = calendar.component(.day, from: anchorDate)
        let comps = calendar.dateComponents([.year, .month], from: cursorDate)
        guard let year = comps.year, let month = comps.month else { return DateHelper.addDays(31, to: cursor) }
        let shifted = DateHelper.shiftMonth(year: year, month: month, delta: 1)
        let maxDay = DateHelper.daysInMonth(year: shifted.year, month: shifted.month)
        let day = min(anchorDay, maxDay)
        return String(format: "%04d-%02d-%02d", shifted.year, shifted.month, day)
    }

    /// 展开待办在指定日期范围内的发生
    public static func occurrences(
        for todo: TodoItem,
        in range: ClosedRange<String>,
        completedOccurrenceDates: Set<String>
    ) -> [ItemOccurrence] {
        guard let dueDate = todo.dueDate, !dueDate.isEmpty else { return [] }
        let dates = occurrenceDates(anchor: dueDate, rule: todo.repeatRule, until: todo.repeatUntil, range: range)
        return dates.map { date in
            let completed: Bool
            if todo.repeatRule == .none {
                completed = todo.completed
            } else {
                completed = completedOccurrenceDates.contains(date)
            }
            return ItemOccurrence(
                kind: .todo,
                itemId: todo.id,
                title: todo.title,
                notes: todo.notes,
                occurrenceDate: date,
                startDate: date,
                startMinutes: todo.dueMinutes,
                endDate: date,
                endMinutes: todo.dueMinutes,
                allDay: todo.dueMinutes == nil,
                completed: completed,
                priority: todo.priority,
                importance: todo.importance,
                reminderMinutes: todo.reminderMinutes,
                repeatRule: todo.repeatRule,
                repeatVersion: todo.repeatVersion
            )
        }
    }

    /// 展开日程在指定日期范围内的发生（跨日事项按日历跨度展开，覆盖范围内的每一天）
    public static func occurrences(
        for event: CalendarEvent,
        in range: ClosedRange<String>
    ) -> [ItemOccurrence] {
        let durationDays = max(0, DateHelper.daysBetween(event.startDate, event.endDate))
        // 为了包含从范围前开始并延续到范围内的跨日事项，向前多看 durationDays 天
        let paddedStart = DateHelper.addDays(-durationDays, to: range.lowerBound)
        let paddedRange = paddedStart...range.upperBound
        let starts = occurrenceDates(
            anchor: event.startDate,
            rule: event.repeatRule,
            until: event.repeatUntil,
            range: paddedRange
        )
        var result: [ItemOccurrence] = []
        for start in starts {
            let end = DateHelper.addDays(durationDays, to: start)
            // 发生区间与可见范围相交才展示
            guard start <= range.upperBound, end >= range.lowerBound else { continue }
            result.append(
                ItemOccurrence(
                    kind: .event,
                    itemId: event.id,
                    title: event.title,
                    notes: event.notes,
                    occurrenceDate: start,
                    startDate: start,
                    startMinutes: event.allDay ? nil : event.startMinutes,
                    endDate: end,
                    endMinutes: event.allDay ? nil : event.endMinutes,
                    allDay: event.allDay,
                    completed: false,
                    reminderMinutes: event.reminderMinutes,
                    repeatRule: event.repeatRule,
                    repeatVersion: event.repeatVersion
                )
            )
        }
        return result
    }

    /// 一次发生是否覆盖某一天
    public static func occurrence(_ occurrence: ItemOccurrence, covers day: String) -> Bool {
        occurrence.startDate <= day && occurrence.endDate >= day
    }

    /// 提醒触发时间（全天事项以当地 09:00 为基准）
    public static func reminderDate(for occurrence: ItemOccurrence) -> Date? {
        guard let reminderMinutes = occurrence.reminderMinutes else { return nil }
        let baseMinutes = occurrence.startMinutes ?? (9 * 60)
        guard let base = DateHelper.dateTime(from: occurrence.startDate, minutes: baseMinutes) else { return nil }
        return base.addingTimeInterval(-Double(reminderMinutes) * 60)
    }
}
