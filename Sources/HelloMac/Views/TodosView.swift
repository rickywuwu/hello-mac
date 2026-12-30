import HelloMacCore
import SwiftUI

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
    @State private var sheetTarget: CalendarSheetTarget?
    @State private var deleteTarget: TodoItem?
    @State private var errorMessage: String?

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

    private var activeCount: Int { model.todos.filter { !completed(for: $0) }.count }

    var body: some View {
        VStack(spacing: 0) {
            addBar
            Divider()
            HStack {
                Picker("", selection: $filter) {
                    ForEach(TodoFilter.allCases) { item in Text(item.title).tag(item) }
                }
                .pickerStyle(.segmented)
                .frame(width: 280)
                Spacer()
                Text("共 \(model.todos.count) 项 · 进行中 \(activeCount)")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            Divider()
            ScrollView {
                LazyVStack(spacing: 8) {
                    if filteredTodos.isEmpty {
                        EmptyStateView(icon: "checklist", title: "没有符合条件的待办", message: "在上方输入标题并回车，开始规划今天的工作。")
                    } else {
                        ForEach(filteredTodos) { todo in
                            todoRow(todo)
                        }
                    }
                }
                .padding(20)
            }
        }
        .background(helloCanvas)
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
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                TextField("添加一条待办，回车保存…", text: $newTitle)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { Task { await addTodo() } }
                Button {
                    Task { await addTodo() }
                } label: {
                    Label("添加", systemImage: "plus").font(.system(size: 13))
                }
                .buttonStyle(.borderedProminent)
                .tint(helloAccent)
            }
            HStack(spacing: 14) {
                HStack(spacing: 6) {
                    Text("优先级").font(.system(size: 11.5)).foregroundStyle(.secondary)
                    Picker("", selection: $newPriority) {
                        ForEach(TodoPriority.allCases) { item in Text(item.label).tag(item) }
                    }
                    .labelsHidden().pickerStyle(.segmented).frame(width: 116)
                }
                HStack(spacing: 6) {
                    Text("重要程度").font(.system(size: 11.5)).foregroundStyle(.secondary)
                    Picker("", selection: $newImportance) {
                        ForEach(TodoImportance.allCases) { item in Text(item.label).tag(item) }
                    }
                    .labelsHidden().pickerStyle(.segmented).frame(width: 160)
                }
                HStack(spacing: 4) {
                    Text("截止").font(.system(size: 11.5)).foregroundStyle(.secondary)
                    ForEach(quickDueOptions) { option in
                        Button(option.title) {
                            selectedQuickDue = selectedQuickDue == option.id ? "" : option.id
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule().fill(selectedQuickDue == option.id ? helloAccent.opacity(0.18) : Color.secondary.opacity(0.08))
                        )
                        .foregroundStyle(selectedQuickDue == option.id ? helloAccent : Color.secondary)
                    }
                }
                Spacer()
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .background(helloSurface)
        .overlay(alignment: .bottom) { Rectangle().fill(helloBorder).frame(height: 1) }
    }

    private func todoRow(_ todo: TodoItem) -> some View {
        let isCompleted = completed(for: todo)
        return HStack(alignment: .top, spacing: 10) {
            Button {
                Task {
                    do {
                        try await model.toggleTodo(todoId: todo.id, occurrenceDate: occurrenceDate(for: todo), completed: !isCompleted)
                    } catch { errorMessage = error.localizedDescription }
                }
            } label: {
                Image(systemName: isCompleted ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18))
                    .foregroundStyle(isCompleted ? Color.green : Color.secondary)
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 4) {
                Text(todo.title)
                    .font(.system(size: 13.5, weight: .medium))
                    .strikethrough(isCompleted)
                    .foregroundStyle(isCompleted ? .secondary : .primary)
                HStack(spacing: 6) {
                    Text(todo.priority.fullLabel)
                        .font(.system(size: 10.5))
                        .foregroundStyle(todo.priority == .high ? .red : (todo.priority == .medium ? helloAccent : .green))
                    if todo.importance != .normal {
                        Text(todo.importance.label)
                            .font(.system(size: 10.5))
                            .foregroundStyle(todo.importance == .urgent ? .red : .orange)
                    }
                    if let due = todo.dueDate {
                        Text(DateHelper.displayDateTime(due, minutes: todo.dueMinutes))
                            .font(.system(size: 11))
                            .foregroundStyle(due < DateHelper.todayKey() && !isCompleted ? .red : .secondary)
                    }
                    if todo.repeatRule != .none {
                        Text(todo.repeatRule.label).font(.system(size: 10.5)).foregroundStyle(.secondary)
                    }
                    if let reminder = todo.reminderMinutes {
                        Label(reminder == 0 ? "准时" : "提前 \(reminder) 分钟", systemImage: "bell")
                            .font(.system(size: 10.5)).foregroundStyle(.secondary)
                    }
                }
                if !todo.notes.isEmpty {
                    Text(todo.notes).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer()
            Button {
                sheetTarget = .editTodo(todo)
            } label: {
                Image(systemName: "square.and.pencil")
            }
            .buttonStyle(.borderless)
            .help("编辑待办")
            Button {
                deleteTarget = todo
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("删除待办")
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10).fill(helloSurface))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(helloBorder, lineWidth: 1))
    }

    private func addTodo() async {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var dueDate: String? = nil
        var dueMinutes: Int? = nil
        if let option = quickDueOptions.first(where: { $0.id == selectedQuickDue }) {
            let target = Date().addingTimeInterval(Double(option.hours) * 3600)
            dueDate = DateHelper.key(from: target)
            dueMinutes = DateHelper.minutes(from: target)
        }
        let todo = TodoItem(title: trimmed, priority: newPriority, importance: newImportance, dueDate: dueDate, dueMinutes: dueMinutes)
        do {
            _ = try await model.saveTodo(todo)
            newTitle = ""
            selectedQuickDue = ""
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
