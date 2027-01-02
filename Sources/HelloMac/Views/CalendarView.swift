import HelloMacCore
import AppKit
import SwiftUI
import UserNotifications

enum CalendarSheetTarget: Identifiable {
    case newTodo(String)
    case editTodo(TodoItem)
    case newEvent(String)
    case editEvent(CalendarEvent)

    var id: String {
        switch self {
        case .newTodo(let date): return "newTodo-\(date)"
        case .editTodo(let todo): return "editTodo-\(todo.id)"
        case .newEvent(let date): return "newEvent-\(date)"
        case .editEvent(let event): return "editEvent-\(event.id)"
        }
    }
}

private struct CalendarDeleteTarget: Identifiable {
    let id: String
    let title: String
    let isTodo: Bool
    let repeatRule: RepeatRule
}

struct CalendarView: View {
    @EnvironmentObject var model: AppModel
    @State private var selectedDate = DateHelper.todayKey()
    @State private var year = Calendar.current.component(.year, from: Date())
    @State private var month = Calendar.current.component(.month, from: Date())
    @State private var occurrenceMap: [String: [ItemOccurrence]] = [:]
    @State private var sheetTarget: CalendarSheetTarget?
    @State private var deleteTarget: CalendarDeleteTarget?
    @State private var errorMessage: String?
    @State private var isReloading = false

    private var cells: [(key: String, day: Int, inMonth: Bool)] {
        DateHelper.monthCells(year: year, month: month)
    }

    private var range: ClosedRange<String> {
        let list = cells
        return (list.first?.key ?? selectedDate)...(list.last?.key ?? selectedDate)
    }

    private var logDates: Set<String> {
        Set(model.logs.map(\.date))
    }

    private var selectedLog: LogRecord? {
        model.logs.first { $0.date == selectedDate }
    }

    private struct ReloadKey: Hashable {
        let year: Int
        let month: Int
        let scheduleVersion: Int
    }

    private var reloadKey: ReloadKey {
        ReloadKey(year: year, month: month, scheduleVersion: model.scheduleVersion)
    }

    var body: some View {
        errorAlertView
    }

    private var baseLayout: some View {
        return GeometryReader { geo in
            HStack(alignment: .top, spacing: 0) {
                calendarPane(map: occurrenceMap)
                    .frame(width: min(max(geo.size.width * 0.40, 420), 560))
                    .frame(maxHeight: .infinity, alignment: .top)
                    .background(helloSurface)
                dayPane(map: occurrenceMap)
            }
        }
    }

    /// 一次性把范围内的事项按天展开，避免每个日期格重复过滤。
    /// 结果只在月份或事项数据真正变化时重建，不随日历页面的普通重绘重复计算。
    private func makeOccurrenceMap(_ items: [ItemOccurrence]) -> [String: [ItemOccurrence]] {
        var map: [String: [ItemOccurrence]] = [:]
        let days = cells.map(\.key)
        for occurrence in items {
            for day in days where RecurrenceEngine.occurrence(occurrence, covers: day) {
                map[day, default: []].append(occurrence)
            }
        }
        return map
    }

    private var lifecycleView: some View {
        baseLayout
            .onAppear {
                if model.pendingCalendarDate == nil {
                    selectDate(DateHelper.todayKey())
                } else {
                    applyPendingCalendarDate()
                }
                if let target = ProcessInfo.processInfo.environment["HELLO_OPEN_CALENDAR_EDITOR"] {
                    if target == "newTodo" { sheetTarget = .newTodo(selectedDate) }
                    if target == "newEvent" { sheetTarget = .newEvent(selectedDate) }
                }
            }
            .task(id: reloadKey) { await reload() }
            .onChange(of: reloadKey) { _ in occurrenceMap = [:] }
            .onChange(of: selectedDate) { newValue in
                let comps = newValue.split(separator: "-")
                if comps.count == 3, let y = Int(comps[0]), let m = Int(comps[1]) {
                    if y != year || m != month {
                        year = y
                        month = m
                    }
                }
            }
            .onChange(of: model.pendingCalendarDate) { _ in
                applyPendingCalendarDate()
            }
    }

    private func applyPendingCalendarDate() {
        guard let pending = model.pendingCalendarDate else { return }
        model.pendingCalendarDate = nil
        selectedDate = pending
        let components = pending.split(separator: "-")
        if components.count == 3 {
            year = Int(components[0]) ?? year
            month = Int(components[1]) ?? month
        }
    }

    private func selectDate(_ key: String) {
        selectedDate = key
        let components = key.split(separator: "-")
        guard components.count == 3 else { return }
        year = Int(components[0]) ?? year
        month = Int(components[1]) ?? month
    }

    private var sheetView: some View {
        lifecycleView
            .sheet(item: $sheetTarget) { target in
                CalendarEditorSheet(target: target, selectedDate: selectedDate)
                    .environmentObject(model)
            }
    }

    private var deleteAlertView: some View {
        sheetView
            .alert("删除事项", isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }), presenting: deleteTarget) { target in
                Button("取消", role: .cancel) { deleteTarget = nil }
                Button("删除", role: .destructive) {
                    Task { await deleteEventOrTodo(target) }
                }
            } message: { target in
                Text(target.repeatRule == .none ? "确定删除「\(target.title)」吗？此操作不可恢复。" : "「\(target.title)」是重复事项，将删除整个重复系列。此操作不可恢复。")
            }
    }

    private var errorAlertView: some View {
        deleteAlertView
            .alert("操作失败", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("好", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
    }

    private func calendarPane(map: [String: [ItemOccurrence]]) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button { shiftMonth(-1) } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 32, height: 32)
                        .background(helloCanvas, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain).helloPointer()
                .foregroundStyle(helloSecondary)

                VStack(alignment: .leading, spacing: 2) {
                    Text("\(String(format: "%04d", year))年\(month)月")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(helloText)
                }

                Button { shiftMonth(1) } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 32, height: 32)
                        .background(helloCanvas, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain).helloPointer()
                .foregroundStyle(helloSecondary)

                Spacer()

                Button {
                    let today = DateHelper.todayKey()
                    selectedDate = today
                    let comps = today.split(separator: "-")
                    year = Int(comps[0]) ?? year
                    month = Int(comps[1]) ?? month
                } label: {
                    Label("今天", systemImage: "calendar")
                        .font(.system(size: 12.5, weight: .medium))
                }
                .buttonStyle(.bordered).helloPointer()
                .controlSize(.small)
            }
            .padding(.horizontal, 24)
            .padding(.top, 14)
            .padding(.bottom, 12)

            HStack(spacing: 8) {
                ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) { label in
                    Text(label)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(helloSecondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 6)

            let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)
            ZStack {
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(cells, id: \.key) { cell in
                        dayCell(cell, dayOccurrences: map[cell.key] ?? [])
                            .frame(height: 58)
                    }
                }
                if isReloading {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(helloSurface.opacity(0.84))
                        .overlay {
                            ProgressView()
                                .controlSize(.small)
                                .tint(helloAccent)
                                .accessibilityLabel("正在加载日历")
                        }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 378, maxHeight: 378, alignment: .top)
            .padding(.horizontal, 20)
            .padding(.bottom, 8)

            HStack(spacing: 12) {
                legendItem(color: Color.gray.opacity(0.75), title: "小记")
                legendItem(color: helloAccent, title: "待办")
                legendItem(color: eventColor, title: "日程")
                Spacer()
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 8)
            .overlay(alignment: .top) { Rectangle().fill(helloBorder).frame(height: 1) }
        }
        .background(helloSurface)
        .overlay(alignment: .trailing) { Rectangle().fill(helloBorder).frame(width: 1) }
    }

    private var eventColor: Color {
        Color(red: 0.52, green: 0.36, blue: 0.96)
    }

    private func legendItem(color: Color, title: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(title)
                .font(.system(size: 11.5))
                .foregroundStyle(helloSecondary)
        }
    }

    private func dayCell(_ cell: (key: String, day: Int, inMonth: Bool), dayOccurrences: [ItemOccurrence]) -> some View {
        let todoCount = dayOccurrences.filter { $0.kind == .todo }.count
        let eventCount = dayOccurrences.filter { $0.kind == .event }.count
        let hasTodo = todoCount > 0
        let hasEvent = eventCount > 0
        let hasLog = logDates.contains(cell.key)
        let isSelected = cell.key == selectedDate
        let isToday = cell.key == DateHelper.todayKey()
        return Button {
            selectedDate = cell.key
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .center) {
                    ZStack {
                        if isToday {
                            Circle()
                                .stroke(helloAccent, lineWidth: isSelected ? 0 : 1.5)
                                .frame(width: 24, height: 24)
                        }
                        if isSelected {
                            Circle()
                                .fill(helloAccent)
                                .frame(width: 24, height: 24)
                        }
                        Text("\(cell.day)")
                            .font(.system(size: 14, weight: isToday || isSelected ? .bold : .medium))
                            .foregroundStyle(isSelected ? Color.white : (cell.inMonth ? helloText : helloSecondary.opacity(0.55)))
                    }
                    .frame(height: 24)
                    Spacer()
                    if hasLog {
                        Circle()
                            .fill(Color.gray.opacity(0.75))
                            .frame(width: 6, height: 6)
                    }
                }
                Spacer(minLength: 2)
                if !dayOccurrences.isEmpty {
                    // 日期格空间有限，只显示待办/日程的数量数字，避免标题撑乱布局
                    HStack(spacing: 5) {
                        if hasTodo {
                            dayCountBadge(count: todoCount, color: helloAccent)
                        }
                        if hasEvent {
                            dayCountBadge(count: eventCount, color: eventColor)
                        }
                    }
                }
            }
            .padding(7)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 11)
                    .fill(isSelected ? helloAccentSoft : (isToday ? helloAccentSoft.opacity(0.3) : Color.clear))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11)
                    .stroke(
                        isSelected ? helloAccent.opacity(0.55) : (isToday ? helloAccent.opacity(0.22) : Color.clear),
                        lineWidth: isSelected ? 1.25 : 1
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).helloPointer()
        .accessibilityLabel("\(cell.key)，\(isSelected ? "已选中" : (isToday ? "今天" : "")) \(hasLog ? "有小记" : "") \(hasTodo ? "有待办" : "") \(hasEvent ? "有日程" : "")")
    }

    /// 日期格内的数量徽标：彩色圆点区分待办/日程，只显示数字
    private func dayCountBadge(count: Int, color: Color) -> some View {
        HStack(spacing: 2.5) {
            Circle().fill(color).frame(width: 4.5, height: 4.5)
            Text("\(count)")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(helloText.opacity(0.9))
                .lineLimit(1)
        }
        .padding(.horizontal, 3.5)
        .padding(.vertical, 2)
        .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }

    private func dayPane(map: [String: [ItemOccurrence]]) -> some View {
        let selectedOccurrences = map[selectedDate] ?? []
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(DateHelper.displayDate(selectedDate))
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(helloText)
                    Text("\(selectedOccurrences.count) 项")
                        .font(.system(size: 13))
                        .foregroundStyle(helloSecondary)
                }
                Spacer()
                Button {
                    sheetTarget = .newEvent(selectedDate)
                } label: {
                    Label("新建日程", systemImage: "calendar.badge.plus")
                        .font(.system(size: 13, weight: .medium))
                }
                .buttonStyle(.bordered).helloPointer()
                .controlSize(.small)
                Button {
                    sheetTarget = .newTodo(selectedDate)
                } label: {
                    Label("新建待办", systemImage: "plus")
                        .font(.system(size: 13, weight: .medium))
                }
                .buttonStyle(.borderedProminent).helloPointer()
                .tint(helloAccent)
                .controlSize(.small)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 16)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let log = selectedLog {
                        Button {
                            model.selectedLogDate = selectedDate
                            model.page = .logs
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "text.book.closed")
                                    .font(.system(size: 15))
                                    .foregroundStyle(helloSecondary)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("小记").font(.system(size: 14, weight: .semibold))
                                    Text(log.content.replacingOccurrences(of: "\n", with: " ").prefix(80))
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(helloSecondary)
                                        .lineLimit(2)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.system(size: 11)).foregroundStyle(.tertiary)
                            }
                            .padding(16)
                            .background(RoundedRectangle(cornerRadius: 11).fill(helloCanvas))
                            .overlay(RoundedRectangle(cornerRadius: 11).stroke(helloBorder, lineWidth: 1))
                        }
                        .buttonStyle(.plain).helloPointer()
                    }
                    if selectedOccurrences.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "calendar")
                                .font(.system(size: 26, weight: .light))
                                .foregroundStyle(helloSecondary.opacity(0.7))
                            Text("这一天还没有待办或日程。")
                                .font(.system(size: 13.5))
                                .foregroundStyle(helloSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                    } else {
                        ForEach(selectedOccurrences) { occurrence in
                            occurrenceRow(occurrence)
                        }
                    }
                }
                .padding(20)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(helloSurface)
    }

    private func occurrenceRow(_ occurrence: ItemOccurrence) -> some View {
        HStack(alignment: .top, spacing: 10) {
            if occurrence.isTodo {
                Button {
                    Task {
                        do {
                            try await model.toggleTodo(todoId: occurrence.itemId, occurrenceDate: occurrence.occurrenceDate, completed: !occurrence.completed)
                            await reload()
                        } catch { errorMessage = error.localizedDescription }
                    }
                } label: {
                    Image(systemName: occurrence.completed ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(occurrence.completed ? Color.green : Color.secondary)
                        .font(.system(size: 17))
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain).helloPointer()
            } else {
                Image(systemName: "calendar")
                    .foregroundStyle(Color.blue)
                    .frame(width: 30, height: 30)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(occurrence.title)
                    .font(.system(size: 14.5, weight: .semibold))
                    .strikethrough(occurrence.completed)
                    .foregroundStyle(occurrence.completed ? helloSecondary : helloText)
                HStack(spacing: 7) {
                    Text(occurrence.allDay ? "全天" : (occurrence.isTodo ? DateHelper.timeString(minutes: occurrence.startMinutes) : "\(DateHelper.timeString(minutes: occurrence.startMinutes))-\(DateHelper.timeString(minutes: occurrence.endMinutes))"))
                        .font(.system(size: 12))
                        .foregroundStyle(helloSecondary)
                    if occurrence.repeatRule != .none {
                        Text(occurrence.repeatRule.label)
                            .font(.system(size: 11))
                            .padding(.horizontal, 6).padding(.vertical, 1.5)
                            .background(Color.secondary.opacity(0.12), in: Capsule())
                    }
                    if let reminder = occurrence.reminderMinutes {
                        Label(reminder == 0 ? "准时提醒" : "提前 \(reminder) 分钟", systemImage: "bell")
                            .font(.system(size: 11))
                            .foregroundStyle(helloSecondary)
                    }
                    if let priority = occurrence.priority, priority != .medium {
                        Text(priority.fullLabel).font(.system(size: 11)).foregroundStyle(helloAccent)
                    }
                    if let importance = occurrence.importance, importance != .normal {
                        Text(importance.label).font(.system(size: 11)).foregroundStyle(importance == .urgent ? .red : .orange)
                    }
                }
                if !occurrence.notes.isEmpty {
                    Text(occurrence.notes).font(.system(size: 12.5)).foregroundStyle(helloSecondary).lineLimit(2)
                }
            }
            Spacer()
            Menu {
                Button("编辑") {
                    if occurrence.isTodo {
                        if let todo = model.todos.first(where: { $0.id == occurrence.itemId }) {
                            sheetTarget = .editTodo(todo)
                        }
                    } else if let event = model.events.first(where: { $0.id == occurrence.itemId }) {
                        sheetTarget = .editEvent(event)
                    }
                }
                Button("删除", role: .destructive) {
                    deleteTarget = CalendarDeleteTarget(id: occurrence.itemId, title: occurrence.title, isTodo: occurrence.isTodo, repeatRule: occurrence.repeatRule)
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(helloSecondary)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .helloPointer()
            .help("更多操作")
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(helloCanvas))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(helloBorder, lineWidth: 1))
    }

    private func shiftMonth(_ delta: Int) {
        let shifted = DateHelper.shiftMonth(year: year, month: month, delta: delta)
        year = shifted.year
        month = shifted.month
    }

    private func reload() async {
        isReloading = true
        defer { isReloading = false }
        // 合并同一次交互里年份/月份连续变更导致的多次触发
        try? await Task.sleep(nanoseconds: 80_000_000)
        guard !Task.isCancelled else { return }
        do {
            let loaded = try await model.repository.calendarOccurrences(from: range.lowerBound, to: range.upperBound)
            guard !Task.isCancelled else { return }
            occurrenceMap = makeOccurrenceMap(loaded)
        } catch {
            guard !Task.isCancelled else { return }
            occurrenceMap = [:]
            errorMessage = error.localizedDescription
        }
    }

    private func deleteEventOrTodo(_ target: CalendarDeleteTarget) async {
        do {
            if target.isTodo {
                try await model.deleteTodo(target.id)
            } else {
                try await model.deleteEvent(target.id)
            }
            deleteTarget = nil
            // 数据版本变化会触发 .task(id:) 自动重新加载
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct CalendarEditorSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let target: CalendarSheetTarget
    let selectedDate: String

    @State private var title = ""
    @State private var notes = ""
    @State private var priority: TodoPriority = .medium
    @State private var importance: TodoImportance = .normal
    @State private var hasDueDate = true
    @State private var dueDate = Date()
    @State private var dueTime = Date()
    @State private var showDeadlinePicker = false
    @State private var showStartPicker = false
    @State private var showEndPicker = false
    @State private var showRepeatUntilPicker = false
    @State private var allDay = true
    @State private var startDate = Date()
    @State private var startTime = Date()
    @State private var endDate = Date()
    @State private var endTime = Date()
    @State private var reminderEnabled = false
    @State private var reminderMinutes = 0
    @State private var repeatRule: RepeatRule = .none
    @State private var hasRepeatUntil = false
    @State private var repeatUntil = Date()
    @State private var errorText = ""
    @State private var working = false
    @State private var initialized = false
    @State private var notificationDenied = false

    private var isTodo: Bool {
        switch target {
        case .newTodo, .editTodo: return true
        default: return false
        }
    }

    private var isEditing: Bool {
        switch target {
        case .editTodo, .editEvent: return true
        default: return false
        }
    }

    private var editingTodo: TodoItem? {
        if case .editTodo(let todo) = target { return todo }
        return nil
    }

    private var editingEvent: CalendarEvent? {
        if case .editEvent(let event) = target { return event }
        return nil
    }

    private var itemTitle: String {
        if case .newTodo = target { return "新建待办" }
        if case .newEvent = target { return "新建日程" }
        return isTodo ? "编辑待办" : "编辑日程"
    }

    private var deadlineLabel: String {
        DateHelper.displayDateTime(
            DateHelper.key(from: dueDate),
            minutes: DateHelper.minutes(from: dueTime)
        )
    }

    private var eventStartLabel: String {
        let key = DateHelper.key(from: startDate)
        return allDay
            ? DateHelper.displayShort(key)
            : DateHelper.displayDateTime(key, minutes: DateHelper.minutes(from: startTime))
    }

    private var eventEndLabel: String {
        let key = DateHelper.key(from: endDate)
        return allDay
            ? DateHelper.displayShort(key)
            : DateHelper.displayDateTime(key, minutes: DateHelper.minutes(from: endTime))
    }

    private var deadlineQuickDates: [HelloQuickDateChoice] {
        [
            .day(title: "今天", offset: 0),
            .day(title: "明天", offset: 1),
            .nextMonday(title: "下周一"),
            .day(title: "7 天后", offset: 7),
        ]
    }

    private var eventStartQuickDates: [HelloQuickDateChoice] {
        [
            .day(title: "今天", offset: 0),
            .day(title: "明天", offset: 1),
            .nextMonday(title: "下周一"),
            .day(title: "7 天后", offset: 7),
        ]
    }

    private var eventEndQuickDates: [HelloQuickDateChoice] {
        [
            HelloQuickDateChoice(id: "same-as-start", title: "与开始同天", date: startDate),
            .day(title: "明天", offset: 1),
            .nextMonday(title: "下周一"),
            .day(title: "7 天后", offset: 7),
        ]
    }

    private var repeatUntilQuickDates: [HelloQuickDateChoice] {
        [
            .day(title: "一周后", offset: 7),
            .addingMonths(title: "一个月后", months: 1),
            .addingMonths(title: "三个月后", months: 3),
        ]
    }

    private func eventTimeRow(icon: String, label: String, value: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(helloAccent)
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.system(size: 12))
                    .foregroundStyle(helloSecondary)
                Text(value)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(helloText)
            }
            Spacer()
            Image(systemName: "chevron.down")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(helloSecondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(helloSurface, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(helloBorder, lineWidth: 1))
        .contentShape(Rectangle())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(itemTitle)
                .font(.system(size: 21, weight: .bold))
                .foregroundStyle(helloText)

            VStack(alignment: .leading, spacing: 8) {
                Text(isTodo ? "待办内容" : "标题")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(helloSecondary)
                if isTodo {
                    ZStack(alignment: .topLeading) {
                        if title.isEmpty {
                            Text("可以写几行，先把想法放下来")
                                .font(.system(size: 14.5))
                                .foregroundStyle(helloSecondary.opacity(0.72))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 11)
                                .allowsHitTesting(false)
                        }
                        TextEditor(text: $title)
                            .font(.system(size: 14.5))
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 76, maxHeight: 150)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 5)
                    }
                    .background(helloCanvas, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(helloBorder, lineWidth: 1))
                } else {
                    TextField("输入标题", text: $title)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14.5))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(helloCanvas, in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(helloBorder, lineWidth: 1))
                }
            }

            if isTodo {
                HStack(alignment: .top, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("优先级")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(helloSecondary)
                        Picker("", selection: $priority) {
                            ForEach(TodoPriority.allCases) { item in Text(item.label).tag(item) }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented).helloPointer()
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("重要程度")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(helloSecondary)
                        Picker("", selection: $importance) {
                            ForEach(TodoImportance.allCases) { item in Text(item.label).tag(item) }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented).helloPointer()
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("截止时间")
                            .font(.system(size: 13.5, weight: .medium))
                        Spacer()
                        Toggle("", isOn: $hasDueDate)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .tint(helloAccent)
                            .controlSize(.small)
                            .helloPointer()
                    }
                    if hasDueDate {
                        Button {
                            showDeadlinePicker.toggle()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "calendar")
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(helloAccent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("截止时间")
                                        .font(.system(size: 12))
                                        .foregroundStyle(helloSecondary)
                                    Text(deadlineLabel)
                                        .font(.system(size: 14.5, weight: .semibold))
                                        .foregroundStyle(helloText)
                                }
                                Spacer()
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(helloSecondary)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(helloSurface, in: RoundedRectangle(cornerRadius: 9))
                            .overlay(RoundedRectangle(cornerRadius: 9).stroke(helloBorder, lineWidth: 1))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).helloPointer()
                        .popover(isPresented: $showDeadlinePicker, arrowEdge: .bottom) {
                            HelloDateTimePanel(
                                title: "选择截止时间",
                                date: $dueDate,
                                time: $dueTime,
                                quickDates: deadlineQuickDates,
                                onDone: { showDeadlinePicker = false }
                            )
                        }
                    }
                }
                .padding(14)
                .background(helloCanvas, in: RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).stroke(helloBorder, lineWidth: 1))
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("时间范围")
                            .font(.system(size: 13.5, weight: .medium))
                        Spacer()
                        Toggle("全天", isOn: $allDay)
                            .toggleStyle(.switch)
                            .tint(helloAccent)
                            .controlSize(.small)
                            .helloPointer()
                            .font(.system(size: 13.5))
                    }
                    Button {
                        showStartPicker.toggle()
                    } label: {
                        eventTimeRow(
                            icon: "play.circle",
                            label: "开始",
                            value: eventStartLabel
                        )
                    }
                    .buttonStyle(.plain).helloPointer()
                    .popover(isPresented: $showStartPicker, arrowEdge: .bottom) {
                        HelloDateTimePanel(
                            title: "选择开始时间",
                            date: $startDate,
                            time: $startTime,
                            quickDates: eventStartQuickDates,
                            onTimePicked: { if allDay { allDay = false } },
                            onDone: { showStartPicker = false }
                        )
                    }

                    Button {
                        showEndPicker.toggle()
                    } label: {
                        eventTimeRow(
                            icon: "flag.circle",
                            label: "结束",
                            value: eventEndLabel
                        )
                    }
                    .buttonStyle(.plain).helloPointer()
                    .popover(isPresented: $showEndPicker, arrowEdge: .bottom) {
                        HelloDateTimePanel(
                            title: "选择结束时间",
                            date: $endDate,
                            time: $endTime,
                            quickDates: eventEndQuickDates,
                            onTimePicked: { if allDay { allDay = false } },
                            onDone: { showEndPicker = false }
                        )
                    }
                }
                .padding(14)
                .background(helloCanvas, in: RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).stroke(helloBorder, lineWidth: 1))
            }

            VStack(alignment: .leading, spacing: 12) {
                Toggle("定时提醒", isOn: $reminderEnabled)
                    .toggleStyle(.switch)
                    .tint(helloAccent)
                    .controlSize(.small)
                    .helloPointer()
                    .font(.system(size: 13.5, weight: .medium))
                if reminderEnabled {
                    HStack(spacing: 12) {
                        Text("提醒时间")
                            .font(.system(size: 13))
                            .foregroundStyle(helloSecondary)
                        Picker("", selection: $reminderMinutes) {
                            ForEach(ReminderPreset.allCases) { preset in
                                Text(preset.label).tag(preset.rawValue)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 190)
                        Spacer()
                    }
                    if notificationDenied {
                        HStack(alignment: .top, spacing: 8) {
                            Label("系统通知权限未开启，无法在到点提醒。请允许 Hello 通知，或关闭定时提醒后保存。", systemImage: "exclamationmark.triangle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            Button("打开系统设置") { openNotificationSystemSettings() }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .helloPointer()
                        }
                    } else {
                        Text("到点后会收到通知，应用退出后仍有效。")
                            .font(.system(size: 12))
                            .foregroundStyle(helloSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(14)
            .background(helloCanvas, in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).stroke(helloBorder, lineWidth: 1))

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Text("重复")
                        .font(.system(size: 13.5, weight: .medium))
                    Picker("", selection: $repeatRule) {
                        ForEach(RepeatRule.allCases) { rule in Text(rule.label).tag(rule) }
                    }
                    .labelsHidden()
                    .frame(width: 160)
                    Spacer()
                    Toggle("结束日期", isOn: $hasRepeatUntil)
                        .toggleStyle(.switch)
                        .tint(helloAccent)
                        .controlSize(.small)
                        .helloPointer()
                        .font(.system(size: 13.5))
                }
                if hasRepeatUntil {
                    Button {
                        showRepeatUntilPicker.toggle()
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "calendar")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(helloAccent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("重复结束日期")
                                    .font(.system(size: 12))
                                    .foregroundStyle(helloSecondary)
                                Text(DateHelper.displayShort(DateHelper.key(from: repeatUntil)))
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundStyle(helloText)
                            }
                            Spacer()
                            Image(systemName: "chevron.down")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(helloSecondary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(helloSurface, in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(helloBorder, lineWidth: 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).helloPointer()
                    .popover(isPresented: $showRepeatUntilPicker, arrowEdge: .bottom) {
                        HelloDateTimePanel(
                            title: "选择重复结束日期",
                            date: $repeatUntil,
                            quickDates: repeatUntilQuickDates,
                            onDone: { showRepeatUntilPicker = false }
                        )
                    }
                }
                if isEditing && editingEvent?.repeatRule != RepeatRule.none || isEditing && editingTodo?.repeatRule != RepeatRule.none {
                    Text("修改或删除将作用于整个重复系列。")
                        .font(.system(size: 12))
                        .foregroundStyle(helloSecondary)
                }
            }
            .padding(14)
            .background(helloCanvas, in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).stroke(helloBorder, lineWidth: 1))

            VStack(alignment: .leading, spacing: 8) {
                Text("补充说明（可选）")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(helloSecondary)
                TextField("地点、链接或下一步…", text: $notes, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5))
                    .lineLimit(2...4)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(helloCanvas, in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(helloBorder, lineWidth: 1))
            }

            if !errorText.isEmpty {
                Text(errorText)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.red)
            }

            HStack(spacing: 10) {
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(.bordered).helloPointer()
                    .controlSize(.large)
                Button(working ? "保存中…" : "保存") {
                    Task { await save() }
                }
                .buttonStyle(.borderedProminent).helloPointer()
                .tint(helloAccent)
                .controlSize(.large)
                .disabled(working)
            }
        }
        .padding(26)
        .frame(width: 600)
        .background(helloSurface)
        .onAppear {
            initialize()
            refreshNotificationPermission()
            if ProcessInfo.processInfo.environment["HELLO_OPEN_DEADLINE_PICKER"] == "1" {
                showDeadlinePicker = true
            }
        }
        .onChange(of: startDate) { newValue in
            if DateHelper.key(from: endDate) < DateHelper.key(from: newValue) {
                endDate = newValue
            }
        }
        .onChange(of: reminderEnabled) { enabled in
            guard enabled else { return }
            Task {
                let settings = await UNUserNotificationCenter.current().notificationSettings()
                notificationDenied = settings.authorizationStatus == .denied
                if settings.authorizationStatus == .notDetermined {
                    _ = await ensureNotificationPermission()
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshNotificationPermission()
        }
    }

    private func refreshNotificationPermission() {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            DispatchQueue.main.async {
                notificationDenied = settings.authorizationStatus == .denied
            }
        }
    }

    /// 保存带提醒的事项前确认系统通知权限，避免保存成功却无法到点提醒
    private func ensureNotificationPermission() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional:
            notificationDenied = false
            return true
        case .denied:
            notificationDenied = true
            return false
        case .notDetermined:
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
            notificationDenied = !granted
            return granted
        @unknown default:
            return true
        }
    }

    private func openNotificationSystemSettings() {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.rickywuwu.hello.native"
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(bundleID)") {
            NSWorkspace.shared.open(url)
        }
    }

    private func initialize() {
        guard !initialized else { return }
        initialized = true
        let baseDate = DateHelper.date(fromKey: selectedDate) ?? Date()
        dueDate = baseDate
        startDate = baseDate
        endDate = baseDate
        repeatUntil = baseDate
        let now = Date()
        dueTime = now
        startTime = now
        endTime = now.addingTimeInterval(3600)
        if let todo = editingTodo {
            title = todo.title; notes = todo.notes; priority = todo.priority; importance = todo.importance
            hasDueDate = todo.dueDate != nil
            if let due = todo.dueDate, let date = DateHelper.date(fromKey: due) { dueDate = date }
            if let minutes = todo.dueMinutes, let date = DateHelper.dateTime(from: todo.dueDate ?? selectedDate, minutes: minutes) {
                dueTime = date
            } else if let due = todo.dueDate, let date = DateHelper.dateTime(from: due, minutes: 23 * 60 + 59) {
                dueTime = date
            }
            reminderEnabled = todo.reminderMinutes != nil
            reminderMinutes = todo.reminderMinutes ?? 0
            repeatRule = todo.repeatRule
            if let until = todo.repeatUntil, let date = DateHelper.date(fromKey: until) { hasRepeatUntil = true; repeatUntil = date }
        } else if let event = editingEvent {
            title = event.title; notes = event.notes; allDay = event.allDay
            startDate = DateHelper.date(fromKey: event.startDate) ?? baseDate
            endDate = DateHelper.date(fromKey: event.endDate) ?? baseDate
            if let sm = event.startMinutes, let date = DateHelper.dateTime(from: event.startDate, minutes: sm) { startTime = date }
            if let em = event.endMinutes, let date = DateHelper.dateTime(from: event.endDate, minutes: em) { endTime = date }
            reminderEnabled = event.reminderMinutes != nil
            reminderMinutes = event.reminderMinutes ?? 0
            repeatRule = event.repeatRule
            if let until = event.repeatUntil, let date = DateHelper.date(fromKey: until) { hasRepeatUntil = true; repeatUntil = date }
        } else if case .newEvent = target {
            allDay = false
        } else if case .newTodo = target {
            reminderEnabled = true
            reminderMinutes = 0
        }
    }

    private func save() async {
        errorText = ""
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorText = isTodo ? "待办内容不能为空" : "标题不能为空"
            return
        }
        if !isTodo {
            let startKey = DateHelper.key(from: startDate)
            let endKey = DateHelper.key(from: endDate)
            if endKey < startKey {
                errorText = "结束日期不能早于开始日期"
                return
            }
            if !allDay && startKey == endKey && DateHelper.minutes(from: endTime) <= DateHelper.minutes(from: startTime) {
                errorText = "结束时间需晚于开始时间"
                return
            }
        }
        working = true
        defer { working = false }
        let reminderValue: Int? = reminderEnabled ? reminderMinutes : nil
        let effectiveReminder: Int? = isTodo ? ((hasDueDate && reminderEnabled) ? reminderMinutes : nil) : reminderValue
        if effectiveReminder != nil, await ensureNotificationPermission() == false {
            errorText = "系统通知权限未开启，无法在到点提醒。请点击「打开系统设置」允许 Hello 通知，或关闭定时提醒后保存。"
            return
        }
        let untilValue: String? = (repeatRule != .none && hasRepeatUntil) ? DateHelper.key(from: repeatUntil) : nil
        do {
            if isTodo {
                var todo = editingTodo ?? TodoItem(title: trimmed)
                todo.title = trimmed
                todo.notes = notes
                todo.priority = priority
                todo.importance = importance
                todo.dueDate = hasDueDate ? DateHelper.key(from: dueDate) : nil
                todo.dueMinutes = hasDueDate ? DateHelper.minutes(from: dueTime) : nil
                todo.reminderMinutes = effectiveReminder
                let repeatChanged = todo.repeatRule != repeatRule
                todo.repeatRule = repeatRule
                todo.repeatUntil = untilValue
                if isEditing && repeatRule != .none && repeatChanged {
                    todo.repeatVersion += 1
                }
                _ = try await model.saveTodo(todo)
            } else {
                var event = editingEvent ?? CalendarEvent(title: trimmed, startDate: selectedDate, endDate: selectedDate)
                event.title = trimmed
                event.notes = notes
                event.allDay = allDay
                event.startDate = DateHelper.key(from: startDate)
                event.endDate = DateHelper.key(from: endDate)
                event.startMinutes = allDay ? nil : DateHelper.minutes(from: startTime)
                event.endMinutes = allDay ? nil : DateHelper.minutes(from: endTime)
                event.reminderMinutes = reminderValue
                let repeatChanged = event.repeatRule != repeatRule
                event.repeatRule = repeatRule
                event.repeatUntil = untilValue
                if isEditing && repeatRule != .none && repeatChanged {
                    event.repeatVersion += 1
                }
                _ = try await model.saveEvent(event)
            }
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }
}
