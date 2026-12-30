import HelloMacCore
import SwiftUI

struct LogsView: View {
    @EnvironmentObject var model: AppModel
    @State private var content = ""
    @State private var revision = 0
    @State private var loadedDate = ""
    @State private var isLoading = false
    @State private var saveStatus = "输入后自动保存"
    @State private var saveState = "idle"
    @State private var saveTask: Task<Void, Never>?
    @State private var pickerDate = Date()
    @State private var showDatePicker = false
    @State private var showAddTodo = false
    @State private var conflictRevision: Int?
    @State private var highlightedLogDate: String?

    private var selectedDate: String { model.selectedLogDate }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            editorPane
        }
        .task {
            pickerDate = DateHelper.date(fromKey: selectedDate) ?? Date()
            await load(date: selectedDate)
            syncLogHighlight()
        }
        .onAppear {
            syncLogHighlight()
            if ProcessInfo.processInfo.environment["HELLO_OPEN_ADD_TODO"] == "1" {
                showAddTodo = true
            }
            if ProcessInfo.processInfo.environment["HELLO_OPEN_DATE_PICKER"] == "1" {
                showDatePicker = true
            }
        }
        .onChange(of: model.logs.map(\.date)) { _ in syncLogHighlight() }
        .onChange(of: model.selectedLogDate) { newValue in
            if model.logs.contains(where: { $0.date == newValue }) {
                highlightedLogDate = newValue
            } else {
                syncLogHighlight()
            }
            guard newValue != loadedDate else { return }
            pickerDate = DateHelper.date(fromKey: newValue) ?? Date()
            Task { await load(date: newValue) }
        }
        .onChange(of: pickerDate) { newValue in
            let key = DateHelper.key(from: newValue)
            guard key != selectedDate else { return }
            Task { await requestDateChange(to: key) }
        }
        .keyboardNavigation(handleLogKey)
        .sheet(isPresented: $showAddTodo) {
            AddTodoSheet(initialDate: selectedDate) { title, priority, importance, dueDate, dueMinutes in
                Task {
                    var todo = TodoItem(
                        title: title,
                        priority: priority,
                        importance: importance,
                        dueDate: dueDate,
                        dueMinutes: dueMinutes,
                        repeatRule: .none
                    )
                    todo.seriesId = todo.id
                    _ = try? await model.saveTodo(todo)
                    model.showToast("已添加待办：\(DateHelper.displayDateTime(dueDate, minutes: dueMinutes))")
                }
            }
        }
        .alert("保存冲突", isPresented: Binding(get: { conflictRevision != nil }, set: { if !$0 { conflictRevision = nil } })) {
            Button("重新载入") {
                conflictRevision = nil
                Task { await load(date: selectedDate) }
            }
            Button("保留草稿", role: .cancel) {
                conflictRevision = nil
            }
        } message: {
            Text("该日志已被其他操作修改。可重新载入最新版本，或保留当前草稿并复制内容后再处理。")
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("历史日志")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(helloText)
                Spacer()
                Button {
                    Task { await requestDateChange(to: DateHelper.todayKey()) }
                } label: {
                    Text("今天")
                        .font(.system(size: 12.5, weight: .medium))
                }
                .buttonStyle(.plain).helloPointer()
                .foregroundStyle(helloAccent)
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)

            if model.logs.isEmpty {
                Text("还没有日志，从今天开始记录吧。")
                    .font(.system(size: 13))
                    .foregroundStyle(helloSecondary)
                    .padding(.horizontal, 20)
                    .padding(.top, 6)
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(model.logs) { log in
                                let active = highlightedLogDate == log.date
                                Button {
                                    highlightedLogDate = log.date
                                    Task { await requestDateChange(to: log.date) }
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(DateHelper.displayShort(log.date))
                                            .font(.system(size: 13.5, weight: log.date == selectedDate ? .semibold : .medium))
                                            .foregroundStyle(log.date == selectedDate ? helloAccent : helloText)
                                        Text(log.content.replacingOccurrences(of: "\n", with: " ").prefix(42))
                                            .font(.system(size: 12))
                                            .foregroundStyle(helloSecondary)
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(
                                        RoundedRectangle(cornerRadius: 9)
                                            .fill(active ? helloAccentSoft : Color.clear)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain).helloPointer()
                                .id(log.date)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.bottom, 16)
                    }
                    .onChange(of: highlightedLogDate) { date in
                        guard let date else { return }
                        withAnimation(.easeInOut(duration: 0.12)) {
                            proxy.scrollTo(date, anchor: .center)
                        }
                    }
                }
                HStack(spacing: 5) {
                    Image(systemName: "keyboard")
                    Text("↑↓←→ 选择 · ↩ 切换日期")
                }
                .font(.system(size: 11.5))
                .foregroundStyle(helloSecondary.opacity(0.85))
                .padding(.horizontal, 20)
                .padding(.bottom, 14)
            }
        }
        .frame(width: 260)
        .background(helloSidebar)
        .overlay(alignment: .trailing) { Rectangle().fill(helloBorder).frame(width: 1) }
    }

    private var editorPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Button { Task { await requestDateChange(to: DateHelper.addDays(-1, to: selectedDate)) } } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 30, height: 30)
                        .background(helloCanvas, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain).helloPointer()
                .foregroundStyle(helloSecondary)
                .help("前一天")

                Text(DateHelper.displayDate(selectedDate))
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(helloText)
                    .lineLimit(1)

                Button { Task { await requestDateChange(to: DateHelper.addDays(1, to: selectedDate)) } } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 30, height: 30)
                        .background(helloCanvas, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain).helloPointer()
                .foregroundStyle(helloSecondary)
                .help("后一天")

                Button {
                    showDatePicker.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "calendar")
                            .font(.system(size: 12.5, weight: .medium))
                        Text(DateHelper.displayShort(selectedDate))
                            .font(.system(size: 13, weight: .medium))
                    }
                    .foregroundStyle(helloText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(helloCanvas, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(helloBorder, lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).helloPointer()
                .help("选择日期")
                .popover(isPresented: $showDatePicker, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("选择日期")
                                    .font(.system(size: 18, weight: .bold))
                                    .foregroundStyle(helloText)
                                Text("按日期浏览历史日志")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(helloSecondary)
                            }
                            Spacer()
                            Text(DateHelper.displayDate(DateHelper.key(from: pickerDate)))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(helloAccent)
                        }

                        HelloMonthCalendar(
                            selection: $pickerDate,
                            markerKeys: Set(model.logs.map(\.date))
                        )

                        HStack(spacing: 8) {
                            HelloQuickDateChip(title: "昨天") { setPickerDate(offsetDays: -1) }
                            HelloQuickDateChip(title: "今天") { setPickerDate(key: DateHelper.todayKey()) }
                            HelloQuickDateChip(title: "明天") { setPickerDate(offsetDays: 1) }
                            Spacer()
                        }

                        Divider()

                        HStack {
                            HStack(spacing: 5) {
                                Circle().fill(Color.gray.opacity(0.7)).frame(width: 5, height: 5)
                                Text("有日志的日期会显示圆点")
                                    .font(.system(size: 12))
                                    .foregroundStyle(helloSecondary)
                            }
                            Spacer()
                            Button("完成") { showDatePicker = false }
                                .buttonStyle(.borderedProminent)
                                .tint(helloAccent)
                                .controlSize(.small)
                                .helloPointer()
                        }
                    }
                    .padding(20)
                    .frame(width: 410)
                    .background(helloSurface)
                }

                Spacer()

                Button {
                    showAddTodo = true
                } label: {
                    Label("为当天添加待办", systemImage: "plus.circle")
                        .font(.system(size: 13, weight: .medium))
                }
                .buttonStyle(.bordered).helloPointer()
                .controlSize(.regular)

                Text(saveStatus)
                    .font(.system(size: 12.5))
                    .foregroundStyle(saveState == "error" ? .red : helloSecondary)
                    .lineLimit(1)

                Button {
                    Task { _ = await saveCurrent(force: true) }
                } label: {
                    Text("保存")
                        .font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 4)
                }
                .buttonStyle(.borderedProminent).helloPointer()
                .controlSize(.regular)
                .tint(helloAccent)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 16)

            Divider()

            ZStack(alignment: .topLeading) {
                TextEditor(text: $content)
                    .font(.system(size: 15.5))
                    .lineSpacing(7)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 22)
                    .disabled(isLoading)
                    .onChange(of: content) { _ in
                        guard !isLoading else { return }
                        markDirty()
                    }
                if content.isEmpty && !isLoading {
                    Text("写下今天的工作、进展与想法…")
                        .font(.system(size: 15.5))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 34)
                        .padding(.vertical, 22)
                        .allowsHitTesting(false)
                }
            }
            .background(helloSurface)

            Divider()
            HStack {
                Text("\(content.count) 字")
                    .font(.system(size: 12))
                    .foregroundStyle(helloSecondary)
                Spacer()
                Text("数据仅保存在本机 SQLite")
                    .font(.system(size: 12))
                    .foregroundStyle(helloSecondary.opacity(0.75))
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 10)
        }
        .background(helloSurface)
    }

    private func markDirty() {
        saveStatus = "正在输入…"
        saveState = "typing"
        scheduleAutoSave()
    }

    private func scheduleAutoSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled else { return }
            _ = await saveCurrent(force: false)
        }
    }

    private func load(date: String) async {
        saveTask?.cancel()
        isLoading = true
        loadedDate = date
        do {
            let record = try await model.repository.log(date: date)
            content = record?.content ?? ""
            revision = record?.revision ?? 0
            if let record {
                saveStatus = "已保存 \(DateHelper.timeOfDay(from: DateHelper.dateFromISO(record.updatedAt) ?? Date()))"
                saveState = "saved"
            } else {
                saveStatus = "输入后自动保存"
                saveState = "idle"
            }
        } catch {
            saveStatus = "读取失败"
            saveState = "error"
        }
        isLoading = false
    }

    @discardableResult
    private func saveCurrent(force: Bool) async -> Bool {
        let date = loadedDate.isEmpty ? selectedDate : loadedDate
        guard date == selectedDate || force else { return true }
        let snapshot = content
        saveStatus = "正在保存…"
        saveState = "saving"
        do {
            let saved = try await model.saveLog(date: date, content: snapshot, expectedRevision: revision)
            revision = saved.revision
            if content == snapshot {
                saveStatus = saved.revision == 0 ? "输入后自动保存" : "已保存 \(DateHelper.timeOfDay(from: DateHelper.dateFromISO(saved.updatedAt) ?? Date()))"
                saveState = saved.revision == 0 ? "idle" : "saved"
            }
            return true
        } catch let conflict as SaveConflictError {
            saveStatus = "保存冲突"
            saveState = "error"
            conflictRevision = conflict.currentRevision
            return false
        } catch {
            saveStatus = "保存失败"
            saveState = "error"
            model.showToast("保存日志失败：\(error.localizedDescription)")
            return false
        }
    }

    private func setPickerDate(offsetDays: Int) {
        setPickerDate(key: DateHelper.addDays(offsetDays, to: DateHelper.todayKey()))
    }

    private func setPickerDate(key: String) {
        if let date = DateHelper.date(fromKey: key) {
            pickerDate = date
        }
    }

    private func syncLogHighlight() {
        let dates = model.logs.map(\.date)
        if let current = highlightedLogDate, dates.contains(current) { return }
        if dates.contains(selectedDate) {
            highlightedLogDate = selectedDate
        } else {
            highlightedLogDate = model.logs.first?.date
        }
    }

    private func handleLogKey(_ key: KeyboardNavigationKey) -> Bool {
        let logs = model.logs
        guard !logs.isEmpty else { return false }
        switch key {
        case .up, .left:
            moveLogHighlight(-1)
            return true
        case .down, .right:
            moveLogHighlight(1)
            return true
        case .enter:
            guard let date = highlightedLogDate, logs.contains(where: { $0.date == date }) else { return false }
            Task { await requestDateChange(to: date) }
            return true
        }
    }

    private func moveLogHighlight(_ delta: Int) {
        let list = model.logs
        guard !list.isEmpty else { return }
        if let date = highlightedLogDate, let index = list.firstIndex(where: { $0.date == date }) {
            let next = max(0, min(list.count - 1, index + delta))
            highlightedLogDate = list[next].date
        } else {
            highlightedLogDate = delta >= 0 ? list.first?.date : list.last?.date
        }
    }

    private func requestDateChange(to key: String) async {
        guard key != selectedDate else { return }
        let saved = await saveCurrent(force: true)
        if saved {
            model.selectedLogDate = key
            pickerDate = DateHelper.date(fromKey: key) ?? Date()
            await load(date: key)
        } else {
            pickerDate = DateHelper.date(fromKey: selectedDate) ?? Date()
        }
    }
}

struct AddTodoSheet: View {
    let initialDate: String
    let onCreate: (String, TodoPriority, TodoImportance, String, Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var priority: TodoPriority = .medium
    @State private var importance: TodoImportance = .normal
    @State private var dueDate: Date
    @State private var dueTime: Date
    @State private var showDeadlinePicker = false
    @State private var errorText = ""

    init(
        initialDate: String,
        onCreate: @escaping (String, TodoPriority, TodoImportance, String, Int) -> Void
    ) {
        self.initialDate = initialDate
        self.onCreate = onCreate
        let baseDate = DateHelper.date(fromKey: initialDate) ?? Date()
        _dueDate = State(initialValue: baseDate)
        _dueTime = State(initialValue: Date())
    }

    private var deadlineLabel: String {
        DateHelper.displayDateTime(
            DateHelper.key(from: dueDate),
            minutes: DateHelper.minutes(from: dueTime)
        )
    }

    private var quickDates: [HelloQuickDateChoice] {
        [
            .day(title: "今天", offset: 0),
            .day(title: "明天", offset: 1),
            .nextMonday(title: "下周一"),
            .day(title: "7 天后", offset: 7),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 5) {
                Text("新建待办")
                    .font(.system(size: 21, weight: .bold))
                    .foregroundStyle(helloText)
                Text("为 \(DateHelper.displayShort(initialDate)) 添加一条待办事项")
                    .font(.system(size: 13))
                    .foregroundStyle(helloSecondary)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("待办标题")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(helloSecondary)
                TextField("输入待办标题", text: $title)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14.5))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(helloCanvas, in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(helloBorder, lineWidth: 1))
                    .onSubmit { submit() }
            }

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

            VStack(alignment: .leading, spacing: 8) {
                Text("截止时间")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(helloSecondary)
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
                    .background(helloCanvas, in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(helloBorder, lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).helloPointer()
                .popover(isPresented: $showDeadlinePicker, arrowEdge: .bottom) {
                    HelloDateTimePanel(
                        title: "选择截止时间",
                        subtitle: "日期与时间可在同一面板中调整",
                        date: $dueDate,
                        time: $dueTime,
                        quickDates: quickDates,
                        onDone: { showDeadlinePicker = false }
                    )
                }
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
                Button("添加") { submit() }
                    .buttonStyle(.borderedProminent).helloPointer()
                    .controlSize(.large)
                    .tint(helloAccent)
            }
        }
        .padding(26)
        .frame(width: 500)
        .background(helloSurface)
    }

    private func submit() {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorText = "标题不能为空"
            return
        }
        onCreate(
            trimmed,
            priority,
            importance,
            DateHelper.key(from: dueDate),
            DateHelper.minutes(from: dueTime)
        )
        dismiss()
    }
}
