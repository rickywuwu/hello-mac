import HelloMacCore
import SwiftUI
import UserNotifications

private enum TodoFilter: String, CaseIterable, Identifiable {
    case all, active, completed
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "全部"
        case .active: return "进行中"
        case .completed: return "已完成"
        }
    }
}

private struct QuickDueOption: Identifiable {
    let id: String
    let title: String
    let hours: Int
}

private let quickDueOptions: [QuickDueOption] = [
    QuickDueOption(id: "2h", title: "2小时后", hours: 2),
    QuickDueOption(id: "6h", title: "6小时后", hours: 6),
    QuickDueOption(id: "12h", title: "12小时后", hours: 12),
    QuickDueOption(id: "1d", title: "1天后", hours: 24),
    QuickDueOption(id: "7d", title: "7天后", hours: 168),
]

struct TodosView: View {
    @EnvironmentObject var model: AppModel
    @State private var filter: TodoFilter = .all
    @State private var newTitle = ""
    @State private var newPriority: TodoPriority = .medium
    @State private var newImportance: TodoImportance = .normal
    @State private var selectedQuickDue = ""
    @State private var hasDueDate = false
    @State private var dueDate = Date()
    @State private var dueTime = Date()
    @State private var showDuePicker = false
    @State private var reminderEnabled = true
    @State private var sheetTarget: CalendarSheetTarget?
    @State private var deleteTarget: TodoItem?
    @State private var errorMessage: String?
    @State private var highlightedTodoId: String?
    @State private var visibleLimit = 40
    @State private var isAddingTodo = false
    @State private var showAdvancedOptions = false

    private let pageSize = 40

    private func completed(for todo: TodoItem) -> Bool {
        if todo.repeatRule == .none { return todo.completed }
        return model.todoCompletions[todo.id]?.contains(occurrenceDate(for: todo)) ?? false
    }

    private func occurrenceDate(for todo: TodoItem) -> String {
        let today = DateHelper.todayKey()
        guard todo.repeatRule != .none, let due = todo.dueDate else { return todo.dueDate ?? today }
        if due <= today && (todo.repeatUntil == nil || today <= (todo.repeatUntil ?? today)) { return today }
        return due
    }

    private var filteredTodos: [TodoItem] {
        switch filter {
        case .all: return model.todos
        case .active: return model.todos.filter { !completed(for: $0) }
        case .completed: return model.todos.filter { completed(for: $0) }
        }
    }

    private var visibleTodos: [TodoItem] {
        Array(filteredTodos.prefix(visibleLimit))
    }

    private var activeCount: Int { model.todos.filter { !completed(for: $0) }.count }

    var body: some View {
        VStack(spacing: 0) {
            addBar
            Divider()
            HStack {
                Picker("", selection: $filter) {
                    ForEach(TodoFilter.allCases) { item in Text(item.title).tag(item) }
                }
                .pickerStyle(.segmented).helloPointer()
                .frame(width: 300)
                Spacer()
                Text("共 \(model.todos.count) 项 · 进行中 \(activeCount)")
                    .font(.system(size: 13))
                    .foregroundStyle(helloSecondary)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 14)
            .background(helloSurface)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 10) {
                        if filteredTodos.isEmpty {
                            EmptyStateView(icon: "checklist", title: "没有待办", message: "在上方添加一条待办。")
                                .frame(minHeight: 360)
                        } else {
                            ForEach(visibleTodos) { todo in
                                todoRow(todo)
                                    .id(todo.id)
                            }
                            if filteredTodos.count > visibleLimit {
                                Button("加载更多") {
                                    visibleLimit = min(filteredTodos.count, visibleLimit + pageSize)
                                }
                                .buttonStyle(.bordered).helloPointer()
                                .controlSize(.regular)
                                .padding(.vertical, 8)
                            }
                        }
                    }
                    .padding(.horizontal, 28)
                    .padding(.vertical, 22)
                }
                .onChange(of: highlightedTodoId) { id in
                    guard let id else { return }
                    withAnimation(.easeInOut(duration: 0.12)) {
                        proxy.scrollTo(id, anchor: .center)
                    }
                }
            }
        }
        .background(helloCanvas)
        .onAppear { syncTodoHighlight() }
        .onChange(of: filter) { _ in
            visibleLimit = pageSize
            highlightedTodoId = nil
            syncTodoHighlight()
        }
        .onChange(of: filteredTodos.map(\.id)) { _ in syncTodoHighlight() }
        .keyboardNavigation(handleTodoKey)
        .task {
            if let pending = model.pendingTodoId {
                model.pendingTodoId = nil
                if let todo = model.todos.first(where: { $0.id == pending }) {
                    sheetTarget = .editTodo(todo)
                }
            }
        }
        .onChange(of: model.pendingTodoId) { pending in
            guard let pending else { return }
            model.pendingTodoId = nil
            if let todo = model.todos.first(where: { $0.id == pending }) {
                sheetTarget = .editTodo(todo)
            }
        }
        .sheet(item: $sheetTarget) { target in
            CalendarEditorSheet(target: target, selectedDate: DateHelper.todayKey())
                .environmentObject(model)
        }
        .alert("删除待办", isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }), presenting: deleteTarget) { todo in
            Button("取消", role: .cancel) { deleteTarget = nil }
            Button("删除", role: .destructive) {
                Task {
                    do { try await model.deleteTodo(todo.id); deleteTarget = nil }
                    catch { errorMessage = error.localizedDescription }
                }
            }
        } message: { todo in
            Text(todo.repeatRule == .none ? "确定删除「\(todo.title)」吗？" : "「\(todo.title)」是重复待办，将删除整个重复系列。")
        }
        .alert("操作失败", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
    }

    private var addBar: some View {
        VStack(alignment: .leading, spacing: 16) {
            HelloPageHeader(title: "待办", subtitle: "快速记录需要完成的事情") {
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        showAdvancedOptions.toggle()
                    }
                } label: {
                    Label(
                        showAdvancedOptions ? "收起设置" : "更多设置",
                        systemImage: showAdvancedOptions ? "chevron.up" : "slider.horizontal.3"
                    )
                    .font(.system(size: 12.5, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(showAdvancedOptions ? helloAccent : helloSecondary)
                .helloPointer()
            }
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "plus.circle")
                        .font(.system(size: 14))
                        .foregroundStyle(helloSecondary)
                    TextField("添加待办，按回车保存", text: $newTitle)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14.5))
                        .disabled(isAddingTodo)
                        .onSubmit { Task { await addTodo() } }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(helloCanvas, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(helloBorder, lineWidth: 1))

                Button {
                    Task { await addTodo() }
                } label: {
                    Group {
                        if isAddingTodo {
                            ProgressView().controlSize(.small)
                        } else {
                            Label("添加", systemImage: "plus")
                        }
                    }
                    .font(.system(size: 13.5, weight: .medium))
                    .padding(.horizontal, 4)
                }
                .buttonStyle(.borderedProminent).helloPointer()
                .tint(helloAccent)
                .controlSize(.large)
                .disabled(isAddingTodo)
            }
            if showAdvancedOptions {
                HStack(spacing: 22) {
                HStack(spacing: 8) {
                    Text("优先级")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(helloSecondary)
                    Picker("", selection: $newPriority) {
                        ForEach(TodoPriority.allCases) { item in Text(item.label).tag(item) }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented).helloPointer()
                    .frame(width: 132)
                }
                HStack(spacing: 8) {
                    Text("重要程度")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(helloSecondary)
                    Picker("", selection: $newImportance) {
                        ForEach(TodoImportance.allCases) { item in Text(item.label).tag(item) }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented).helloPointer()
                    .frame(width: 190)
                }
                Spacer()
                }
                HStack(spacing: 8) {
                Text("快捷截止")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(helloSecondary)
                ForEach(quickDueOptions) { option in
                    Button(option.title) {
                        if selectedQuickDue == option.id {
                            selectedQuickDue = ""
                            hasDueDate = false
                        } else {
                            selectedQuickDue = option.id
                            let target = Date().addingTimeInterval(Double(option.hours) * 3600)
                            dueDate = target
                            dueTime = target
                            hasDueDate = true
                        }
                    }
                    .buttonStyle(.plain).helloPointer()
                    .font(.system(size: 12.5, weight: selectedQuickDue == option.id ? .semibold : .regular))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(
                        Capsule().fill(selectedQuickDue == option.id ? helloAccent.opacity(0.16) : helloCanvas)
                    )
                    .overlay(
                        Capsule().stroke(selectedQuickDue == option.id ? helloAccent.opacity(0.35) : helloBorder, lineWidth: 1)
                    )
                    .foregroundStyle(selectedQuickDue == option.id ? helloAccent : helloSecondary)
                }
                Spacer(minLength: 8)
                Button {
                    if !hasDueDate {
                        let now = Date()
                        dueDate = now
                        dueTime = now
                    }
                    showDuePicker = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "calendar")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(helloAccent)
                        Text(hasDueDate ? addBarDueLabel : "选择日期时间")
                            .font(.system(size: 12.5, weight: hasDueDate ? .medium : .regular))
                            .foregroundStyle(hasDueDate ? helloText : helloSecondary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(helloCanvas, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(helloBorder, lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).helloPointer()
                .popover(isPresented: $showDuePicker, arrowEdge: .bottom) {
                    HelloDateTimePanel(
                        title: "选择截止时间",
                        date: $dueDate,
                        time: $dueTime,
                        quickDates: addBarQuickDates,
                        onDone: {
                            hasDueDate = true
                            selectedQuickDue = ""
                            showDuePicker = false
                        }
                    )
                }
                Toggle(isOn: $reminderEnabled) {
                    Label("到期提醒", systemImage: "bell")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(hasDueDate ? helloSecondary : helloSecondary.opacity(0.55))
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .helloPointer()
                .disabled(!hasDueDate)
                .help("截止时间到达时发送提醒")
                }
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 20)
        .background(helloSurface)
        .overlay(alignment: .bottom) { Rectangle().fill(helloBorder).frame(height: 1) }
        .onChange(of: dueDate) { _ in
            if showDuePicker {
                hasDueDate = true
                selectedQuickDue = ""
            }
        }
        .onChange(of: dueTime) { _ in
            if showDuePicker {
                hasDueDate = true
                selectedQuickDue = ""
            }
        }
    }

    private var addBarDueLabel: String {
        DateHelper.displayDateTime(
            DateHelper.key(from: dueDate),
            minutes: DateHelper.minutes(from: dueTime)
        )
    }

    private var addBarQuickDates: [HelloQuickDateChoice] {
        [
            .day(title: "今天", offset: 0),
            .day(title: "明天", offset: 1),
            .nextMonday(title: "下周一"),
            .day(title: "7 天后", offset: 7),
        ]
    }

    private func todoRow(_ todo: TodoItem) -> some View {
        let isCompleted = completed(for: todo)
        let selected = highlightedTodoId == todo.id
        return HStack(alignment: .top, spacing: 12) {
            Button {
                Task {
                    do {
                        try await model.toggleTodo(todoId: todo.id, occurrenceDate: occurrenceDate(for: todo), completed: !isCompleted)
                    } catch { errorMessage = error.localizedDescription }
                }
            } label: {
                Image(systemName: isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20))
                    .foregroundStyle(isCompleted ? Color.green : helloSecondary)
                    .padding(.top, 1)
            }
            .buttonStyle(.plain).helloPointer()
            VStack(alignment: .leading, spacing: 5) {
                Text(todo.title)
                    .font(.system(size: 15, weight: .medium))
                    .strikethrough(isCompleted)
                    .foregroundStyle(isCompleted ? helloSecondary : helloText)
                HStack(spacing: 8) {
                    Text(todo.priority.fullLabel)
                        .font(.system(size: 12))
                        .foregroundStyle(todo.priority == .high ? .red : (todo.priority == .medium ? helloAccent : .green))
                    if todo.importance != .normal {
                        Text(todo.importance.label)
                            .font(.system(size: 12))
                            .foregroundStyle(todo.importance == .urgent ? .red : .orange)
                    }
                    if let due = todo.dueDate {
                        Text(DateHelper.displayDateTime(due, minutes: todo.dueMinutes))
                            .font(.system(size: 12))
                            .foregroundStyle(due < DateHelper.todayKey() && !isCompleted ? .red : helloSecondary)
                    }
                    if todo.repeatRule != .none {
                        Text(todo.repeatRule.label).font(.system(size: 12)).foregroundStyle(helloSecondary)
                    }
                    if let reminder = todo.reminderMinutes {
                        Label(reminder == 0 ? "准时" : "提前 \(reminder) 分钟", systemImage: "bell")
                            .font(.system(size: 12)).foregroundStyle(helloSecondary)
                    }
                }
                if !todo.notes.isEmpty {
                    Text(todo.notes).font(.system(size: 13)).foregroundStyle(helloSecondary).lineLimit(2)
                }
            }
            Spacer(minLength: 12)
            Button {
                sheetTarget = .editTodo(todo)
            } label: {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 14))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain).helloPointer()
            .foregroundStyle(helloSecondary)
            .help("编辑待办")
            Button {
                deleteTarget = todo
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 14))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain).helloPointer()
            .foregroundStyle(helloSecondary)
            .help("删除待办")
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12).fill(selected ? helloAccentSoft.opacity(0.85) : helloSurface))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(selected ? helloAccent.opacity(0.45) : helloBorder, lineWidth: selected ? 1.5 : 1)
        )
        .contentShape(Rectangle())
        .helloPointer()
        .onTapGesture {
            highlightedTodoId = todo.id
        }
    }

    private func syncTodoHighlight() {
        let ids = filteredTodos.map(\.id)
        if let current = highlightedTodoId, ids.contains(current) {
            ensureVisibleTodo(current)
            return
        }
        highlightedTodoId = filteredTodos.first?.id
    }

    /// 键盘导航到分页外的条目时自动展开下一批
    private func ensureVisibleTodo(_ id: String) {
        guard let index = filteredTodos.firstIndex(where: { $0.id == id }) else { return }
        if index >= visibleLimit {
            visibleLimit = min(filteredTodos.count, ((index / pageSize) + 1) * pageSize)
        }
    }

    private func handleTodoKey(_ key: KeyboardNavigationKey) -> Bool {
        let list = filteredTodos
        guard !list.isEmpty else { return false }
        switch key {
        case .up, .left:
            moveTodoHighlight(-1)
            return true
        case .down, .right:
            moveTodoHighlight(1)
            return true
        case .enter:
            guard let id = highlightedTodoId, let todo = list.first(where: { $0.id == id }) else { return false }
            sheetTarget = .editTodo(todo)
            return true
        }
    }

    private func moveTodoHighlight(_ delta: Int) {
        let list = filteredTodos
        guard !list.isEmpty else { return }
        if let id = highlightedTodoId, let index = list.firstIndex(where: { $0.id == id }) {
            let next = max(0, min(list.count - 1, index + delta))
            highlightedTodoId = list[next].id
            ensureVisibleTodo(list[next].id)
        } else {
            highlightedTodoId = delta >= 0 ? list.first?.id : list.last?.id
        }
    }

    private func addTodo() async {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isAddingTodo else { return }
        isAddingTodo = true
        defer { isAddingTodo = false }
        var dueDateKey: String? = nil
        var dueMinutes: Int? = nil
        var reminderMinutes: Int? = nil
        if hasDueDate {
            dueDateKey = DateHelper.key(from: dueDate)
            dueMinutes = DateHelper.minutes(from: dueTime)
            if reminderEnabled {
                let center = UNUserNotificationCenter.current()
                let settings = await center.notificationSettings()
                switch settings.authorizationStatus {
                case .authorized, .provisional:
                    break
                case .denied:
                    errorMessage = "系统通知权限未开启，无法在到点提醒。请到系统设置允许 Hello 通知，或关闭到期提醒后添加。"
                    return
                case .notDetermined:
                    let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
                    if !granted {
                        errorMessage = "系统通知权限未开启，无法在到点提醒。请到系统设置允许 Hello 通知，或关闭到期提醒后添加。"
                        return
                    }
                @unknown default:
                    break
                }
                reminderMinutes = 0
            }
        }
        let todo = TodoItem(
            title: trimmed,
            priority: newPriority,
            importance: newImportance,
            dueDate: dueDateKey,
            dueMinutes: dueMinutes,
            reminderMinutes: reminderMinutes
        )
        do {
            _ = try await model.saveTodo(todo)
            newTitle = ""
            selectedQuickDue = ""
            hasDueDate = false
            reminderEnabled = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
