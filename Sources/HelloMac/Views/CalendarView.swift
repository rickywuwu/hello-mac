import HelloMacCore
import SwiftUI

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
    @State private var occurrences: [ItemOccurrence] = []
    @State private var sheetTarget: CalendarSheetTarget?
    @State private var deleteTarget: CalendarDeleteTarget?
    @State private var errorMessage: String?

    private var cells: [(key: String, day: Int, inMonth: Bool)] {
        DateHelper.monthCells(year: year, month: month)
    }

    private var range: ClosedRange<String> {
        let list = cells
        return (list.first?.key ?? selectedDate)...(list.last?.key ?? selectedDate)
    }

    private var selectedOccurrences: [ItemOccurrence] {
        occurrences.filter { RecurrenceEngine.occurrence($0, covers: selectedDate) }
    }

    private var logDates: Set<String> {
        Set(model.logs.map(\.date))
    }

    private var selectedLog: LogRecord? {
        model.logs.first { $0.date == selectedDate }
    }

    var body: some View {
        errorAlertView
    }

    private var baseLayout: some View {
        HStack(spacing: 0) {
            calendarPane
            dayPane
        }
    }

    private var lifecycleView: some View {
        baseLayout
            .task { await reload() }
            .onChange(of: selectedDate) { newValue in
                let comps = newValue.split(separator: "-")
                if comps.count == 3, let y = Int(comps[0]), let m = Int(comps[1]) {
                    if y != year || m != month {
                        year = y
                        month = m
                    }
                }
                Task { await reload() }
            }
            .onChange(of: year) { _ in Task { await reload() } }
            .onChange(of: month) { _ in Task { await reload() } }
            .onChange(of: model.dataVersion) { _ in Task { await reload() } }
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

    private var calendarPane: some View {
        VStack(spacing: 12) {
            HStack {
                Button { shiftMonth(-1) } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(.borderless)
                Text("\(String(format: "%04d", year))年\(month)月")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(helloText)
                Button { shiftMonth(1) } label: { Image(systemName: "chevron.right") }
                    .buttonStyle(.borderless)
                Spacer()
                Button("今天") {
                    let today = DateHelper.todayKey()
                    selectedDate = today
                    let comps = today.split(separator: "-")
                    year = Int(comps[0]) ?? year
                    month = Int(comps[1]) ?? month
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.horizontal, 22)
            .padding(.top, 16)

            HStack(spacing: 4) {
                ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) { label in
                    Text("周\(label)")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 16)

            GeometryReader { geo in
                let columns = Array(repeating: GridItem(.flexible(), spacing: 5), count: 7)
                LazyVGrid(columns: columns, spacing: 5) {
                    ForEach(cells, id: \.key) { cell in
                        dayCell(cell)
                            .frame(height: max(64, (geo.size.height - 34) / 6))
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        .frame(minWidth: 430, maxWidth: 560)
        .background(helloSurface)
        .overlay(alignment: .trailing) { Rectangle().fill(helloBorder).frame(width: 1) }
    }

    private func dayCell(_ cell: (key: String, day: Int, inMonth: Bool)) -> some View {
        let dayOccurrences = occurrences.filter { RecurrenceEngine.occurrence($0, covers: cell.key) }
        let hasTodo = dayOccurrences.contains { $0.kind == .todo }
        let hasEvent = dayOccurrences.contains { $0.kind == .event }
        let hasLog = logDates.contains(cell.key)
        let isSelected = cell.key == selectedDate
        let isToday = cell.key == DateHelper.todayKey()
        return Button {
            selectedDate = cell.key
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("\(cell.day)")
                        .font(.system(size: 12.5, weight: isToday || isSelected ? .semibold : .regular))
                        .foregroundStyle(cell.inMonth ? (isToday ? helloAccent : Color.primary) : Color.secondary.opacity(0.55))
                    Spacer()
                    if isToday {
                        Circle().fill(helloAccent).frame(width: 5, height: 5)
                    }
                }
                Spacer(minLength: 0)
                HStack(spacing: 3) {
                    if hasLog { Circle().fill(Color.gray).frame(width: 5, height: 5) }
                    if hasTodo { Circle().fill(helloAccent).frame(width: 5, height: 5) }
                    if hasEvent { Circle().fill(Color.blue).frame(width: 5, height: 5) }
                }
                if let first = dayOccurrences.first {
                    Text(first.title)
                        .font(.system(size: 10))
                        .lineLimit(1)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(isSelected ? helloAccentSoft : (isToday ? helloAccentSoft.opacity(0.6) : helloCanvas))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .stroke(isSelected ? helloAccent.opacity(0.5) : Color.clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(cell.key)，\(hasLog ? "有日志" : "") \(hasTodo ? "有待办" : "") \(hasEvent ? "有日程" : "")")
    }

    private var dayPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(DateHelper.displayDate(selectedDate))
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(helloText)
                    Text("\(selectedOccurrences.count) 项事项")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    sheetTarget = .newEvent(selectedDate)
                } label: {
                    Label("新建日程", systemImage: "calendar.badge.plus").font(.system(size: 12.5))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button {
                    sheetTarget = .newTodo(selectedDate)
                } label: {
                    Label("新建待办", systemImage: "plus").font(.system(size: 12.5))
                }
                .buttonStyle(.borderedProminent)
                .tint(helloAccent)
                .controlSize(.small)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let log = selectedLog {
                        Button {
                            model.selectedLogDate = selectedDate
                            model.page = .logs
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "text.book.closed").foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("工作日志").font(.system(size: 13, weight: .medium))
                                    Text(log.content.replacingOccurrences(of: "\n", with: " ").prefix(80))
                                        .font(.system(size: 12))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.system(size: 11)).foregroundStyle(.tertiary)
                            }
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 9).fill(helloCanvas))
                        }
                        .buttonStyle(.plain)
                    }
                    if selectedOccurrences.isEmpty {
                        Text("这一天还没有待办或日程。")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .padding(.top, 24)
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
                }
                .buttonStyle(.plain)
            } else {
                Image(systemName: "calendar").foregroundStyle(Color.blue).frame(width: 18)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(occurrence.title)
                    .font(.system(size: 13.5, weight: .medium))
                    .strikethrough(occurrence.completed)
                    .foregroundStyle(occurrence.completed ? .secondary : .primary)
                HStack(spacing: 6) {
                    Text(occurrence.allDay ? "全天" : (occurrence.isTodo ? DateHelper.timeString(minutes: occurrence.startMinutes) : "\(DateHelper.timeString(minutes: occurrence.startMinutes))-\(DateHelper.timeString(minutes: occurrence.endMinutes))"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    if occurrence.repeatRule != .none {
                        Text(occurrence.repeatRule.label)
                            .font(.system(size: 10.5))
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Color.secondary.opacity(0.12), in: Capsule())
                    }
                    if let reminder = occurrence.reminderMinutes {
                        Label(reminder == 0 ? "准时提醒" : "提前 \(reminder) 分钟", systemImage: "bell")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    if let priority = occurrence.priority, priority != .medium {
                        Text(priority.fullLabel).font(.system(size: 10.5)).foregroundStyle(helloAccent)
                    }
                    if let importance = occurrence.importance, importance != .normal {
                        Text(importance.label).font(.system(size: 10.5)).foregroundStyle(importance == .urgent ? .red : .orange)
                    }
                }
                if !occurrence.notes.isEmpty {
                    Text(occurrence.notes).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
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
                Image(systemName: "ellipsis").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .frame(width: 24)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 9).fill(helloCanvas))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(helloBorder, lineWidth: 1))
    }

    private func shiftMonth(_ delta: Int) {
        let shifted = DateHelper.shiftMonth(year: year, month: month, delta: delta)
        year = shifted.year
        month = shifted.month
    }

    private func reload() async {
        do {
            occurrences = try await model.repository.calendarOccurrences(from: range.lowerBound, to: range.upperBound)
        } catch {
            occurrences = []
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
            await reload()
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
    @State private var hasDueTime = false
    @State private var dueTime = Date()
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

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(itemTitle).font(.system(size: 16, weight: .semibold))
            TextField("标题", text: $title).textFieldStyle(.roundedBorder)

            if isTodo {
                HStack {
                    Text("优先级")
                    Picker("", selection: $priority) {
                        ForEach(TodoPriority.allCases) { item in Text(item.label).tag(item) }
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 150)
                    Text("重要程度")
                    Picker("", selection: $importance) {
                        ForEach(TodoImportance.allCases) { item in Text(item.label).tag(item) }
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 200)
                }
                Toggle("设置截止日期", isOn: $hasDueDate)
                if hasDueDate {
                    HStack {
                        DatePicker("截止日期", selection: $dueDate, displayedComponents: .date)
                        Toggle("具体时间", isOn: $hasDueTime)
                        if hasDueTime {
                            DatePicker("", selection: $dueTime, displayedComponents: .hourAndMinute).labelsHidden()
                        }
                    }
                }
            } else {
                Toggle("全天", isOn: $allDay)
                HStack {
                    DatePicker("开始日期", selection: $startDate, displayedComponents: .date)
                    if !allDay {
                        DatePicker("", selection: $startTime, displayedComponents: .hourAndMinute).labelsHidden()
                    }
                }
                HStack {
                    DatePicker("结束日期", selection: $endDate, displayedComponents: .date)
                    if !allDay {
                        DatePicker("", selection: $endTime, displayedComponents: .hourAndMinute).labelsHidden()
                    }
                }
            }

            Toggle("提醒", isOn: $reminderEnabled)
            if reminderEnabled {
                Picker("提醒时间", selection: $reminderMinutes) {
                    ForEach(ReminderPreset.allCases) { preset in
                        Text(preset.label).tag(preset.rawValue)
                    }
                }
                .frame(width: 220)
            }

            HStack {
                Picker("重复", selection: $repeatRule) {
                    ForEach(RepeatRule.allCases) { rule in Text(rule.label).tag(rule) }
                }
                .frame(width: 240)
                Toggle("结束日期", isOn: $hasRepeatUntil)
                if hasRepeatUntil {
                    DatePicker("", selection: $repeatUntil, displayedComponents: .date).labelsHidden()
                }
            }
            if isEditing && editingEvent?.repeatRule != RepeatRule.none || isEditing && editingTodo?.repeatRule != RepeatRule.none {
                Text("修改或删除将作用于整个重复系列。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }

            TextField("备注（可选）", text: $notes, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...4)

            if !errorText.isEmpty {
                Text(errorText).font(.system(size: 12)).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button(working ? "保存中…" : "保存") {
                    Task { await save() }
                }
                .buttonStyle(.borderedProminent)
                .tint(helloAccent)
                .disabled(working)
            }
        }
        .padding(22)
        .frame(width: 560)
        .onAppear { initialize() }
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
            hasDueTime = todo.dueMinutes != nil
            if let minutes = todo.dueMinutes, let date = DateHelper.dateTime(from: todo.dueDate ?? selectedDate, minutes: minutes) { dueTime = date }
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
            allDay = true
        }
    }

    private func save() async {
        errorText = ""
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorText = "标题不能为空"
            return
        }
        working = true
        defer { working = false }
        let reminderValue: Int? = reminderEnabled ? reminderMinutes : nil
        let untilValue: String? = (repeatRule != .none && hasRepeatUntil) ? DateHelper.key(from: repeatUntil) : nil
        do {
            if isTodo {
                var todo = editingTodo ?? TodoItem(title: trimmed)
                todo.title = trimmed
                todo.notes = notes
                todo.priority = priority
                todo.importance = importance
                todo.dueDate = hasDueDate ? DateHelper.key(from: dueDate) : nil
                todo.dueMinutes = (hasDueDate && hasDueTime) ? DateHelper.minutes(from: dueTime) : nil
                todo.reminderMinutes = reminderValue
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
