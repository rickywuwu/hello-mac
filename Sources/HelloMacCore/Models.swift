import Foundation

/// 待办优先级
public enum TodoPriority: String, CaseIterable, Codable, Identifiable, Sendable {
    case low, medium, high

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .low: return "低"
        case .medium: return "中"
        case .high: return "高"
        }
    }

    public var fullLabel: String { "\(label)优先级" }
}

/// 待办重要程度
public enum TodoImportance: String, CaseIterable, Codable, Identifiable, Sendable {
    case normal, important, urgent

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .normal: return "普通"
        case .important: return "重要"
        case .urgent: return "紧急"
        }
    }
}

/// 重复规则（首版）
public enum RepeatRule: String, CaseIterable, Codable, Identifiable, Sendable {
    case none, daily, weekdays, weekly, monthly

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .none: return "不重复"
        case .daily: return "每日"
        case .weekdays: return "周一至周五"
        case .weekly: return "每周"
        case .monthly: return "每月"
        }
    }
}

/// 提醒偏移（提前分钟数，0 表示准时）
public enum ReminderPreset: Int, CaseIterable, Identifiable, Sendable {
    case atTime = 0
    case min5 = 5
    case min15 = 15
    case min30 = 30
    case min60 = 60

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .atTime: return "准时"
        case .min5: return "提前 5 分钟"
        case .min15: return "提前 15 分钟"
        case .min30: return "提前 30 分钟"
        case .min60: return "提前 60 分钟"
        }
    }
}

/// 本地日期 + 可选分钟偏移（0...1439）
public struct LocalDateTime: Equatable, Hashable, Sendable {
    public var date: String
    public var minutes: Int?

    public init(date: String, minutes: Int? = nil) {
        self.date = date
        self.minutes = minutes
    }

    public var isAllDay: Bool { minutes == nil }
}

/// 工作日志
public struct LogRecord: Identifiable, Equatable, Sendable {
    public var date: String
    public var content: String
    /// 富文本格式内容（HTML），旧日志为空时按纯文本展示
    public var html: String
    public var revision: Int
    public var updatedAt: String

    public var id: String { date }

    public init(date: String, content: String, html: String = "", revision: Int, updatedAt: String) {
        self.date = date
        self.content = content
        self.html = html
        self.revision = revision
        self.updatedAt = updatedAt
    }
}

/// 笔记目录
public struct Folder: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var sortOrder: Int
    public var createdAt: String

    public init(id: String, name: String, sortOrder: Int, createdAt: String) {
        self.id = id
        self.name = name
        self.sortOrder = sortOrder
        self.createdAt = createdAt
    }
}

/// 笔记标签
public struct NoteTag: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var createdAt: String

    public init(id: String, name: String, createdAt: String) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
    }
}

/// 笔记列表项（不包含正文与图片）
public struct NoteSummary: Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var folderId: String?
    public var tags: [NoteTag]
    public var summary: String
    public var revision: Int
    public var createdAt: String
    public var updatedAt: String

    public init(
        id: String,
        title: String,
        folderId: String?,
        tags: [NoteTag],
        summary: String,
        revision: Int,
        createdAt: String,
        updatedAt: String
    ) {
        self.id = id
        self.title = title
        self.folderId = folderId
        self.tags = tags
        self.summary = summary
        self.revision = revision
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "未命名笔记" : trimmed
    }
}

/// 笔记完整内容
public struct NoteDetail: Equatable, Sendable {
    public var summary: NoteSummary
    public var html: String

    public init(summary: NoteSummary, html: String) {
        self.summary = summary
        self.html = html
    }
}

/// 待办事项
public struct TodoItem: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var notes: String
    public var priority: TodoPriority
    public var importance: TodoImportance
    public var dueDate: String?
    public var dueMinutes: Int?
    public var reminderMinutes: Int?
    public var repeatRule: RepeatRule
    public var repeatUntil: String?
    public var repeatVersion: Int
    public var seriesId: String?
    public var completed: Bool
    public var completedAt: String?
    public var createdAt: String
    public var updatedAt: String

    public init(
        id: String = UUID().uuidString.lowercased(),
        title: String,
        notes: String = "",
        priority: TodoPriority = .medium,
        importance: TodoImportance = .normal,
        dueDate: String? = nil,
        dueMinutes: Int? = nil,
        reminderMinutes: Int? = nil,
        repeatRule: RepeatRule = .none,
        repeatUntil: String? = nil,
        repeatVersion: Int = 1,
        seriesId: String? = nil,
        completed: Bool = false,
        completedAt: String? = nil,
        createdAt: String = DateHelper.nowISO(),
        updatedAt: String = DateHelper.nowISO()
    ) {
        self.id = id
        self.title = title
        self.notes = notes
        self.priority = priority
        self.importance = importance
        self.dueDate = dueDate
        self.dueMinutes = dueMinutes
        self.reminderMinutes = reminderMinutes
        self.repeatRule = repeatRule
        self.repeatUntil = repeatUntil
        self.repeatVersion = repeatVersion
        self.seriesId = seriesId ?? id
        self.completed = completed
        self.completedAt = completedAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// 日历日程（无完成状态）
public struct CalendarEvent: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var notes: String
    public var startDate: String
    public var startMinutes: Int?
    public var endDate: String
    public var endMinutes: Int?
    public var allDay: Bool
    public var reminderMinutes: Int?
    public var repeatRule: RepeatRule
    public var repeatUntil: String?
    public var repeatVersion: Int
    public var seriesId: String?
    public var createdAt: String
    public var updatedAt: String

    public init(
        id: String = UUID().uuidString.lowercased(),
        title: String,
        notes: String = "",
        startDate: String,
        startMinutes: Int? = nil,
        endDate: String,
        endMinutes: Int? = nil,
        allDay: Bool = true,
        reminderMinutes: Int? = nil,
        repeatRule: RepeatRule = .none,
        repeatUntil: String? = nil,
        repeatVersion: Int = 1,
        seriesId: String? = nil,
        createdAt: String = DateHelper.nowISO(),
        updatedAt: String = DateHelper.nowISO()
    ) {
        self.id = id
        self.title = title
        self.notes = notes
        self.startDate = startDate
        self.startMinutes = startMinutes
        self.endDate = endDate
        self.endMinutes = endMinutes
        self.allDay = allDay
        self.reminderMinutes = reminderMinutes
        self.repeatRule = repeatRule
        self.repeatUntil = repeatUntil
        self.repeatVersion = repeatVersion
        self.seriesId = seriesId ?? id
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public enum CalendarItemKind: String, Codable, Sendable {
    case todo, event
}

/// 日历中展开后的一次发生
public struct ItemOccurrence: Identifiable, Equatable, Sendable {
    public var id: String
    public var kind: CalendarItemKind
    public var itemId: String
    public var title: String
    public var notes: String
    public var occurrenceDate: String
    public var startDate: String
    public var startMinutes: Int?
    public var endDate: String
    public var endMinutes: Int?
    public var allDay: Bool
    public var completed: Bool
    public var priority: TodoPriority?
    public var importance: TodoImportance?
    public var reminderMinutes: Int?
    public var repeatRule: RepeatRule
    public var repeatVersion: Int

    public init(
        kind: CalendarItemKind,
        itemId: String,
        title: String,
        notes: String,
        occurrenceDate: String,
        startDate: String,
        startMinutes: Int?,
        endDate: String,
        endMinutes: Int?,
        allDay: Bool,
        completed: Bool,
        priority: TodoPriority? = nil,
        importance: TodoImportance? = nil,
        reminderMinutes: Int?,
        repeatRule: RepeatRule,
        repeatVersion: Int
    ) {
        self.kind = kind
        self.itemId = itemId
        self.title = title
        self.notes = notes
        self.occurrenceDate = occurrenceDate
        self.startDate = startDate
        self.startMinutes = startMinutes
        self.endDate = endDate
        self.endMinutes = endMinutes
        self.allDay = allDay
        self.completed = completed
        self.priority = priority
        self.importance = importance
        self.reminderMinutes = reminderMinutes
        self.repeatRule = repeatRule
        self.repeatVersion = repeatVersion
        self.id = "\(kind.rawValue)-\(itemId)-\(occurrenceDate)-\(startMinutes ?? -1)"
    }

    public var isTodo: Bool { kind == .todo }
}

/// 快捷链接
public struct QuickLink: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var url: String
    public var group: String
    public var sortOrder: Int
    public var lastOpenedAt: String?
    public var createdAt: String
    public var updatedAt: String
    public var enabled: Bool
    /// 设为通用搜索：快速打开中输入任意内容时都匹配该搜索
    public var isGeneralSearch: Bool
    /// 同时打开多个网页：url 字段按行保存多个地址
    public var openMultiple: Bool
    /// 打开方式：指定浏览器 Bundle ID，空值走系统默认浏览器
    public var openAppBundleId: String
    /// 图标颜色（十六进制），空值按名称自动生成
    public var iconColorHex: String
    /// 从网站获取的图标二进制数据（PNG/ICO 等），空值使用本地生成图标
    public var iconData: Data?

    public init(
        id: String = UUID().uuidString.lowercased(),
        name: String,
        url: String,
        group: String = "",
        sortOrder: Int = 0,
        lastOpenedAt: String? = nil,
        createdAt: String = DateHelper.nowISO(),
        updatedAt: String = DateHelper.nowISO(),
        enabled: Bool = true,
        isGeneralSearch: Bool = false,
        openMultiple: Bool = false,
        openAppBundleId: String = "",
        iconColorHex: String = "",
        iconData: Data? = nil
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.group = group
        self.sortOrder = sortOrder
        self.lastOpenedAt = lastOpenedAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.enabled = enabled
        self.isGeneralSearch = isGeneralSearch
        self.openMultiple = openMultiple
        self.openAppBundleId = openAppBundleId
        self.iconColorHex = iconColorHex
        self.iconData = iconData
    }

    /// 拆分为待打开的地址列表
    public var urlLines: [String] {
        if openMultiple {
            return url.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? [] : [trimmed]
    }

    /// 是否包含 `{query}` 搜索模板
    public var isSearchTemplate: Bool {
        urlLines.contains { $0.contains("{query}") }
    }
}

/// 数据冲突错误（revision 不匹配）
public struct SaveConflictError: LocalizedError, Sendable {
    public let currentRevision: Int
    public var errorDescription: String? {
        "数据已被其他窗口或操作修改（当前版本 \(currentRevision)），请先刷新后重试。"
    }

    public init(currentRevision: Int) {
        self.currentRevision = currentRevision
    }
}

/// 校验/业务错误
public struct HelloError: LocalizedError, Sendable {
    public let message: String
    public var errorDescription: String? { message }

    public init(_ message: String) {
        self.message = message
    }
}
