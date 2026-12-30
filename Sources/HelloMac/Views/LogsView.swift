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
    @State private var showAddTodo = false
    @State private var conflictRevision: Int?

    private var selectedDate: String { model.selectedLogDate }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            editorPane
        }
        .task {
            pickerDate = DateHelper.date(fromKey: selectedDate) ?? Date()
            await load(date: selectedDate)
        }
        .onChange(of: model.selectedLogDate) { newValue in
            guard newValue != loadedDate else { return }
            pickerDate = DateHelper.date(fromKey: newValue) ?? Date()
            Task { await load(date: newValue) }
        }
        .onChange(of: pickerDate) { newValue in
            let key = DateHelper.key(from: newValue)
            guard key != selectedDate else { return }
            Task { await requestDateChange(to: key) }
        }
        .sheet(isPresented: $showAddTodo) {
            AddTodoSheet(initialDate: selectedDate) { title, priority, importance in
                Task {
                    var todo = TodoItem(title: title, priority: priority, importance: importance, dueDate: selectedDate, repeatRule: .none)
                    todo.seriesId = todo.id
                    _ = try? await model.saveTodo(todo)
                    model.showToast("已为 \(DateHelper.displayShort(selectedDate)) 添加待办")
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
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("历史日志").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                Button {
                    Task { await requestDateChange(to: DateHelper.todayKey()) }
                } label: {
                    Text("今天").font(.system(size: 12))
                }
                .buttonStyle(.link)
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)

            if model.logs.isEmpty {
                Text("还没有日志，从今天开始记录吧。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.top, 8)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(model.logs) { log in
                            Button {
                                Task { await requestDateChange(to: log.date) }
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(DateHelper.displayShort(log.date))
                                        .font(.system(size: 12.5, weight: log.date == selectedDate ? .semibold : .regular))
                                    Text(log.content.replacingOccurrences(of: "\n", with: " ").prefix(42))
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 7)
                                        .fill(log.date == selectedDate ? helloAccent.opacity(0.14) : Color.clear)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 12)
                }
            }
        }
        .frame(width: 240)
        .background(helloSidebar)
        .overlay(alignment: .trailing) { Rectangle().fill(helloBorder).frame(width: 1) }
    }

    private var editorPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Button { Task { await requestDateChange(to: DateHelper.addDays(-1, to: selectedDate)) } } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.borderless)
                .help("前一天")
                Text(DateHelper.displayDate(selectedDate))
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(helloText)
                Button { Task { await requestDateChange(to: DateHelper.addDays(1, to: selectedDate)) } } label: {
                    Image(systemName: "chevron.right")
                }
                .buttonStyle(.borderless)
                .help("后一天")
                DatePicker("", selection: $pickerDate, displayedComponents: .date)
                    .labelsHidden()
                    .datePickerStyle(.compact)
                    .frame(width: 32)
                    .help("选择日期")
                Spacer()
                Button {
                    showAddTodo = true
                } label: {
                    Label("为当天添加待办", systemImage: "plus.circle")
                        .font(.system(size: 12.5))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Text(saveStatus)
                    .font(.system(size: 12))
                    .foregroundStyle(saveState == "error" ? .red : .secondary)
                Button {
                    Task { _ = await saveCurrent(force: true) }
                } label: {
                    Text("保存")
                        .font(.system(size: 12.5))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .tint(helloAccent)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)

            Divider()

            ZStack(alignment: .topLeading) {
                TextEditor(text: $content)
                    .font(.system(size: 14.5))
                    .lineSpacing(6)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                    .disabled(isLoading)
                    .onChange(of: content) { _ in
                        guard !isLoading else { return }
                        markDirty()
                    }
                if content.isEmpty && !isLoading {
                    Text("写下今天的工作、进展与想法…")
                        .font(.system(size: 14.5))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 25)
                        .padding(.vertical, 16)
                        .allowsHitTesting(false)
                }
            }
            .background(helloSurface)

            Divider()
            HStack {
                Text("\(content.count) 字")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("数据仅保存在本机 SQLite")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 8)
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
    let onCreate: (String, TodoPriority, TodoImportance) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var priority: TodoPriority = .medium
    @State private var importance: TodoImportance = .normal
    @State private var errorText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("新建待办").font(.system(size: 16, weight: .semibold))
            TextField("待办标题", text: $title)
                .textFieldStyle(.roundedBorder)
            HStack {
                Text("优先级")
                Picker("", selection: $priority) {
                    ForEach(TodoPriority.allCases) { item in Text(item.label).tag(item) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 160)
                Spacer()
                Text("重要程度")
                Picker("", selection: $importance) {
                    ForEach(TodoImportance.allCases) { item in Text(item.label).tag(item) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 200)
            }
            Text("截止日期：\(DateHelper.displayShort(initialDate))")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            if !errorText.isEmpty {
                Text(errorText).font(.system(size: 12)).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("添加") {
                    let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else {
                        errorText = "标题不能为空"
                        return
                    }
                    onCreate(trimmed, priority, importance)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(helloAccent)
            }
        }
        .padding(22)
        .frame(width: 440)
    }
}
