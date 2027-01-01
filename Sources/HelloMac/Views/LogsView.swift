import HelloMacCore
import SwiftUI

private enum LogGroupingMode: String, CaseIterable, Identifiable {
    case month
    case week

    var id: String { rawValue }

    var title: String {
        switch self {
        case .month: return "按月"
        case .week: return "按周"
        }
    }
}

private enum HelloFontSize {
    // 与笔记编辑器共用一组高频字号，避免菜单过长，也避免用户输入造成布局和选区问题。
    static let options = [10, 11, 12, 14, 16, 18, 20, 22, 26, 28, 36, 48, 56, 72]
}

struct LogsView: View {
    @EnvironmentObject var model: AppModel
    @State private var plainContent = ""
    @State private var editorInitialHTML = ""
    @State private var editorInitialPlain = ""
    @State private var editorLoadToken = 0
    @State private var richController = LogRichTextController()
    @State private var flushBox = LogSaveFlushBox()
    @State private var statsBox = LogStatsRefreshBox()
    @State private var revision = 0
    @State private var loadedDate = ""
    @State private var isLoading = false
    @State private var saveStatus = "输入后自动保存"
    @State private var saveState = "idle"
    @State private var saveTask: Task<Void, Never>?
    @State private var typingStatusTask: Task<Void, Never>?
    @State private var saveHovering = false
    @State private var pickerDate = Date()
    @State private var showDatePicker = false
    @State private var showAddTodo = false
    @State private var conflictRevision: Int?
    @State private var highlightedLogDate: String?
    @State private var editorFocused = false
    @FocusState private var searchFocused: Bool
    @State private var logSearchText = ""
    @State private var groupingMode: LogGroupingMode = .month
    @State private var expandedLogGroups: Set<String> = []
    @State private var collapsedLogGroups: Set<String> = []
    @State private var fullLogGroups: Set<String> = []
    @State private var showFindReplace = false
    @State private var findBarGeneration = 0
    @State private var logFindQuery = ""
    @State private var logReplacement = ""
    @State private var logFindResult = FindReplaceResult.empty
    @State private var logShowsReplace = false
    @State private var lastLogFindQuery = ""
    @State private var logFontSizeLabel = "默认"

    private let logMonthPreviewLimit = 8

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
            flushBox.model = model
            flushBox.controller = richController
            model.flushActiveEditor = { [flushBox] in await flushBox.flush() }
            if ProcessInfo.processInfo.environment["HELLO_OPEN_ADD_TODO"] == "1" {
                showAddTodo = true
            }
            if ProcessInfo.processInfo.environment["HELLO_OPEN_DATE_PICKER"] == "1" {
                showDatePicker = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .helloFindRequested)) { _ in
            showFindReplace = true
            findBarGeneration += 1
        }
        .onDisappear {
            model.flushActiveEditor = nil
            saveTask?.cancel()
            typingStatusTask?.cancel()
            statsBox.task?.cancel()
            statsBox.task = nil
        }
        .onChange(of: model.logs.map(\.date)) { _ in syncLogHighlight() }
        .onChange(of: model.selectedLogDate) { newValue in
            if filteredLogs.contains(where: { $0.date == newValue }) {
                highlightedLogDate = newValue
                revealLog(date: newValue)
            } else {
                syncLogHighlight()
            }
            guard newValue != loadedDate else { return }
            pickerDate = DateHelper.date(fromKey: newValue) ?? Date()
            Task { await load(date: newValue) }
        }
        .onChange(of: logSearchText) { _ in
            syncLogHighlight()
        }
        .onChange(of: logFindQuery) { _ in
            findLogMatch(direction: 1)
        }
        .onChange(of: groupingMode) { _ in
            expandedLogGroups.removeAll()
            collapsedLogGroups.removeAll()
            fullLogGroups.removeAll()
            if let date = highlightedLogDate {
                revealLog(date: date)
            }
        }
        .onChange(of: highlightedLogDate) { date in
            guard let date else { return }
            revealLog(date: date)
        }
        .onChange(of: pickerDate) { newValue in
            let key = DateHelper.key(from: newValue)
            guard key != selectedDate else { return }
            Task { await requestDateChange(to: key) }
        }
        .keyboardNavigation(allowsTextInputNavigation: searchFocused, handleLogKey)
        .sheet(isPresented: $showAddTodo) {
            AddTodoSheet(initialDate: selectedDate) { title, priority, importance, dueDate, dueMinutes, reminderMinutes in
                Task {
                    var todo = TodoItem(
                        title: title,
                        priority: priority,
                        importance: importance,
                        dueDate: dueDate,
                        dueMinutes: dueMinutes,
                        reminderMinutes: reminderMinutes,
                        repeatRule: .none
                    )
                    todo.seriesId = todo.id
                    _ = try? await model.saveTodo(todo)
                    model.showToast("已添加待办：\(DateHelper.displayDateTime(dueDate, minutes: dueMinutes))")
                }
            }
        }
        .alert("日志已更新", isPresented: Binding(get: { conflictRevision != nil }, set: { if !$0 { conflictRevision = nil } })) {
            Button("重新载入") {
                conflictRevision = nil
                Task { await load(date: selectedDate) }
            }
            Button("保留草稿", role: .cancel) {
                conflictRevision = nil
            }
        } message: {
            Text("这条日志已在其他窗口更新。可重新载入最新内容，或保留当前草稿。")
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 12) {
            HelloPageHeader(
                title: "历史日志",
                subtitle: normalizedSearch.isEmpty ? "共 \(model.logs.count) 篇" : "找到 \(filteredLogs.count) 篇"
            ) {
                Button {
                    Task { await requestDateChange(to: DateHelper.todayKey()) }
                } label: {
                    Text("今天")
                        .font(.system(size: 12.5, weight: .medium))
                }
                .buttonStyle(.plain).helloPointer()
                .foregroundStyle(helloAccent)
            }

            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12.5))
                    .foregroundStyle(helloSecondary)
                TextField("搜索日志内容或日期…", text: $logSearchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .focused($searchFocused)
                if !logSearchText.isEmpty {
                    Button {
                        logSearchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(helloSecondary.opacity(0.8))
                    }
                    .buttonStyle(.plain).helloPointer()
                    .help("清除搜索")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(helloSurface, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(helloBorder, lineWidth: 1))
            .padding(.horizontal, 14)

            HStack(spacing: 8) {
                Text("分组")
                    .font(.system(size: 11.5))
                    .foregroundStyle(helloSecondary)
                Picker("", selection: $groupingMode) {
                    ForEach(LogGroupingMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
                .frame(width: 108)
                .helloPointer()
                Spacer()
            }
            .padding(.horizontal, 14)

            if model.logs.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("每天一点记录，留住工作的脉络。")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(helloText)
                    Text("写下今天的第一笔，之后再慢慢回看。")
                        .font(.system(size: 12.5))
                        .foregroundStyle(helloSecondary)
                }
                .padding(.horizontal, 18)
                .padding(.top, 6)
                Spacer()
            } else if filteredLogs.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(helloSecondary.opacity(0.65))
                    Text("没有匹配的日志")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(helloText)
                    Text("试试其他关键词或日期")
                        .font(.system(size: 12.5))
                        .foregroundStyle(helloSecondary)
                    Button("清除搜索") { logSearchText = "" }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .helloPointer()
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 28)
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        let sections = historySections
                        LazyVStack(spacing: 4) {
                            ForEach(sections) { section in
                                let expanded = isGroupExpanded(section.key, defaultKey: sections.first?.key)
                                groupHeader(section, expanded: expanded)
                                    .id("group-\(section.key)")
                                if expanded {
                                    let visible = visibleLogs(in: section)
                                    ForEach(visible) { log in
                                        logRow(log)
                                    }
                                    if normalizedSearch.isEmpty && section.logs.count > logMonthPreviewLimit {
                                        let isFull = fullLogGroups.contains(section.key)
                                        Button {
                                            toggleFullGroup(section.key)
                                        } label: {
                                            Text(isFull ? "收起" : "展开其余 \(section.logs.count - logMonthPreviewLimit) 篇")
                                                .font(.system(size: 12, weight: .medium))
                                                .foregroundStyle(helloAccent)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 7)
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain).helloPointer()
                                    }
                                }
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
            }
        }
        .frame(width: 280)
        .background(helloSidebar)
        .overlay(alignment: .trailing) { Rectangle().fill(helloBorder).frame(width: 1) }
    }

    private func groupHeader(_ section: LogHistorySection, expanded: Bool) -> some View {
        Button {
            guard normalizedSearch.isEmpty else { return }
            toggleGroup(section.key)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: normalizedSearch.isEmpty ? "chevron.right" : "calendar")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(helloSecondary)
                    .rotationEffect(.degrees(normalizedSearch.isEmpty && expanded ? 90 : 0))
                    .frame(width: 12)
                Text(section.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(helloSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer()
                Text("\(section.logs.count) 篇")
                    .font(.system(size: 11.5))
                    .foregroundStyle(helloSecondary.opacity(0.85))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(helloCanvas.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).helloPointer()
    }

    private func logRow(_ log: LogRecord) -> some View {
        let active = highlightedLogDate == log.date
        return Button {
            highlightedLogDate = log.date
            Task { await requestDateChange(to: log.date) }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(LogsView.cachedDisplayShort(log.date))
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

    private var editorPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                HStack(spacing: 0) {
                    Button {
                        Task { await requestDateChange(to: DateHelper.addDays(-1, to: selectedDate)) }
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(helloSecondary)
                            .frame(width: 34, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).helloPointer()
                    .help("前一天")

                    Rectangle()
                        .fill(helloBorder)
                        .frame(width: 1, height: 16)
                        .accessibilityHidden(true)

                    Button {
                        showDatePicker.toggle()
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "calendar")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(helloSecondary)
                            Text(DateHelper.displayDate(selectedDate))
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(helloText)
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(helloSecondary.opacity(0.8))
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 36)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).helloPointer()
                    .help("选择日期")
                    .popover(isPresented: $showDatePicker, arrowEdge: .bottom) {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack {
                                Text("选择日期")
                                    .font(.system(size: 18, weight: .bold))
                                    .foregroundStyle(helloText)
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

                    Rectangle()
                        .fill(helloBorder)
                        .frame(width: 1, height: 16)
                        .accessibilityHidden(true)

                    Button {
                        Task { await requestDateChange(to: DateHelper.addDays(1, to: selectedDate)) }
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(helloSecondary)
                            .frame(width: 34, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).helloPointer()
                    .help("后一天")
                }
                .background(helloCanvas, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(helloBorder, lineWidth: 1)
                )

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
                    showFindReplace = true
                    findBarGeneration += 1
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(helloSecondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .helloPointer()
                .help("查找和替换（⌘F）")
                .accessibilityLabel("查找和替换")

                Button {
                    Task { _ = await saveCurrent(force: true) }
                } label: {
                    SaveFloppyIcon(color: saveHovering ? helloText : helloSecondary)
                        .frame(width: 15, height: 15)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .helloPointer()
                .onHover { saveHovering = $0 }
                .animation(.easeOut(duration: 0.12), value: saveHovering)
                .disabled(isLoading)
                .help("立即保存")
                .accessibilityLabel("保存")
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 16)

            Divider()

            if showFindReplace {
                FindReplaceBar(
                    query: $logFindQuery,
                    replacement: $logReplacement,
                    showsReplace: $logShowsReplace,
                    result: logFindResult,
                    onPrevious: { findLogMatch(direction: -1) },
                    onNext: { findLogMatch(direction: 1) },
                    onReplace: replaceLogCurrent,
                    onReplaceAll: replaceAllLogMatches,
                    onClose: { showFindReplace = false }
                )
                .id(findBarGeneration)
            }

            formatToolbar

            Divider()

            ZStack(alignment: .topLeading) {
                LogRichTextEditor(
                    initialHTML: editorInitialHTML,
                    initialPlain: editorInitialPlain,
                    loadToken: editorLoadToken,
                    isEditable: !isLoading,
                    controller: richController,
                    onTextChange: {
                        guard !isLoading else { return }
                        flushBox.editSeq += 1
                        markDirty()
                    },
                    onFocusChange: { focused in
                        editorFocused = focused
                    }
                )
                if plainContent.isEmpty && !isLoading && !editorFocused {
                    Text("写下今天的工作、进展与想法…")
                        .font(.system(size: 16))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 33)
                        .padding(.vertical, 22)
                        .allowsHitTesting(false)
                }
            }
            .background(helloSurface)

            Divider()
            HStack {
                Text("\(plainContent.count) 字")
                    .font(.system(size: 12))
                    .foregroundStyle(helloSecondary)
                Spacer()
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 10)
        }
        .background(helloSurface)
    }

    private var formatToolbar: some View {
        HStack(spacing: 3) {
            fontSizeMenu
            formatButton(icon: "bold", help: "加粗") { richController.toggleBold() }
            formatButton(icon: "italic", help: "斜体") { richController.toggleItalic() }
            formatButton(icon: "underline", help: "下划线") { richController.toggleUnderline() }
            formatButton(icon: "strikethrough", help: "删除线") { richController.toggleStrikethrough() }
            formatButton(icon: "chevron.left.forwardslash.chevron.right", help: "行内代码") { richController.toggleInlineCode() }
            Divider().frame(height: 16).padding(.horizontal, 3)
            formatButton(icon: "text.alignleft", help: "左对齐") { richController.setAlignment(.left) }
            formatButton(icon: "text.aligncenter", help: "居中") { richController.setAlignment(.center) }
            formatButton(icon: "text.alignright", help: "右对齐") { richController.setAlignment(.right) }
            Divider().frame(height: 16).padding(.horizontal, 3)
            formatButton(icon: "list.bullet", help: "项目列表") { richController.toggleBulletList() }
            formatButton(icon: "list.number", help: "编号列表") { richController.toggleNumberedList() }
            formatButton(icon: "checklist", help: "待办列表") { richController.toggleTaskList() }
            formatButton(icon: "text.quote", help: "引用") { richController.toggleQuote() }
            formatButton(icon: "minus", help: "分割线") { richController.insertDivider() }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 7)
        .background(helloSurface)
    }

    private var fontSizeMenu: some View {
        Menu {
            ForEach(HelloFontSize.options, id: \.self) { size in
                Button("\(size)px") {
                    applyLogFontSize(size)
                }
            }
        } label: {
            Text(logFontSizeLabel)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(helloSecondary)
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(helloCanvas, in: RoundedRectangle(cornerRadius: 7))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .helloPointer()
        .help("调整字号")
        .disabled(isLoading)
    }

    private func applyLogFontSize(_ size: Int) {
        guard HelloFontSize.options.contains(size) else { return }
        richController.setFontSize(CGFloat(size))
        logFontSizeLabel = "\(size)px"
        richController.focus()
    }

    private func formatButton(icon: String, help: String, action: @escaping () -> Void) -> some View {
        Button {
            action()
            richController.focus()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(helloSecondary)
                .frame(width: 27, height: 26)
                .background(helloCanvas, in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain).helloPointer()
        .help(help)
        .disabled(isLoading)
    }

    private func markDirty() {
        flushBox.isDirty = true
        typingStatusTask?.cancel()
        if saveState != "typing" {
            saveStatus = "正在输入…"
            saveState = "typing"
        }
        let editSeq = flushBox.editSeq
        typingStatusTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled,
                  flushBox.editSeq == editSeq,
                  flushBox.isDirty else { return }
            saveStatus = "等待自动保存"
            saveState = "waiting"
            typingStatusTask = nil
        }
        scheduleAutoSave()
        scheduleStatsRefresh()
    }

    private func findLogMatch(direction: Int) {
        let restart = lastLogFindQuery != logFindQuery
        logFindResult = richController.find(query: logFindQuery, direction: direction, restart: restart)
        lastLogFindQuery = logFindQuery
    }

    private func replaceLogCurrent() {
        guard !logFindQuery.isEmpty, richController.replaceCurrent(query: logFindQuery, replacement: logReplacement) else {
            findLogMatch(direction: 1)
            return
        }
        markDirty()
        logFindResult = richController.find(query: logFindQuery, direction: 1, restart: false)
        lastLogFindQuery = logFindQuery
        model.showToast("已替换 1 处，可用 ⌘Z 撤销")
    }

    private func replaceAllLogMatches() {
        let replaced = richController.replaceAll(query: logFindQuery, replacement: logReplacement)
        guard replaced > 0 else {
            findLogMatch(direction: 1)
            return
        }
        markDirty()
        let next = richController.find(query: logFindQuery, direction: 1, restart: true)
        logFindResult = FindReplaceResult(index: next.index, count: next.count, replaced: replaced)
        lastLogFindQuery = logFindQuery
        model.showToast("已替换 \(replaced) 处，可用 ⌘Z 撤销")
    }

    /// 字数统计与占位状态按节流刷新，避免每次按键都触发整个日志页重新计算
    private func scheduleStatsRefresh() {
        guard statsBox.task == nil else { return }
        statsBox.task = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            plainContent = richController.textView?.string ?? ""
            statsBox.task = nil
        }
    }

    private func scheduleAutoSave() {
        saveTask?.cancel()
        let interval = max(1, model.autoSaveInterval)
        saveTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(interval) * 1_000_000_000)
            guard !Task.isCancelled else { return }
            _ = await saveCurrent(force: false)
        }
    }

    /// 自动保存提示文案，跟随设置中的间隔
    private var autoSaveHint: String {
        "输入后 \(AppModel.autoSaveIntervalLabel(model.autoSaveInterval))自动保存"
    }

    private func load(date: String) async {
        saveTask?.cancel()
        typingStatusTask?.cancel()
        typingStatusTask = nil
        statsBox.task?.cancel()
        statsBox.task = nil
        isLoading = true
        logFontSizeLabel = "默认"
        loadedDate = date
        do {
            let record = try await model.repository.log(date: date)
            let plain = record?.content ?? ""
            plainContent = plain
            editorInitialPlain = plain
            editorInitialHTML = record?.html ?? ""
            editorLoadToken += 1
            flushBox.editSeq = 0
            revision = record?.revision ?? 0
            flushBox.model = model
            flushBox.controller = richController
            flushBox.date = date
            flushBox.revision = revision
            flushBox.isDirty = false
            if let record {
                saveStatus = "已保存 \(DateHelper.timeOfDay(from: DateHelper.dateFromISO(record.updatedAt) ?? Date()))"
                saveState = "saved"
            } else {
                saveStatus = autoSaveHint
                saveState = "idle"
            }
        } catch {
            OperationLog.shared.record(module: "日志", action: "读取日志", error: error.localizedDescription)
            saveStatus = "读取失败"
            saveState = "error"
        }
        isLoading = false
    }

    @discardableResult
    private func saveCurrent(force: Bool) async -> Bool {
        let date = loadedDate.isEmpty ? selectedDate : loadedDate
        guard date == selectedDate || force else { return true }
        typingStatusTask?.cancel()
        typingStatusTask = nil
        let snapshot = richController.snapshot()
        let seqAtStart = flushBox.editSeq
        saveStatus = "正在保存…"
        saveState = "saving"
        do {
            let saved = try await model.saveLog(
                date: date,
                content: snapshot.plain,
                html: snapshot.html,
                expectedRevision: revision
            )
            revision = saved.revision
            flushBox.date = date
            flushBox.revision = saved.revision
            if flushBox.editSeq == seqAtStart {
                plainContent = snapshot.plain
                flushBox.isDirty = false
                saveStatus = saved.revision == 0 ? autoSaveHint : "已保存 \(DateHelper.timeOfDay(from: DateHelper.dateFromISO(saved.updatedAt) ?? Date()))"
                saveState = saved.revision == 0 ? "idle" : "saved"
            }
            return true
        } catch let conflict as SaveConflictError {
            OperationLog.shared.record(module: "日志", action: "保存日志", error: "内容冲突", detail: "date=\(date)")
            saveStatus = "内容已更新"
            saveState = "error"
            conflictRevision = conflict.currentRevision
            return false
        } catch {
            OperationLog.shared.record(module: "日志", action: "保存日志", error: error.localizedDescription, detail: "date=\(date)")
            saveStatus = "保存失败"
            saveState = "error"
            model.showToast("保存失败：\(error.localizedDescription)")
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

    private var normalizedSearch: String {
        logSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 日期短文本缓存，避免搜索和列表渲染时反复解析日期
    private static let shortDateCache = NSCache<NSString, NSString>()

    private static func cachedDisplayShort(_ date: String) -> String {
        if let cached = shortDateCache.object(forKey: date as NSString) {
            return cached as String
        }
        let value = DateHelper.displayShort(date)
        shortDateCache.setObject(value as NSString, forKey: date as NSString)
        return value
    }

    /// 侧栏搜索：同时匹配日期、中文日期与正文内容
    private var filteredLogs: [LogRecord] {
        let query = normalizedSearch
        guard !query.isEmpty else { return model.logs }
        return model.logs.filter { log in
            log.date.range(of: query, options: .caseInsensitive) != nil
                || LogsView.cachedDisplayShort(log.date).range(of: query, options: .caseInsensitive) != nil
                || log.content.range(of: query, options: .caseInsensitive) != nil
        }
    }

    /// 按 ISO 8601 自然周（周一至周日）计算的日历
    private static let weekCalendar: Calendar = {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .current
        calendar.locale = Locale(identifier: "zh_CN")
        return calendar
    }()

    private static let weekRangeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MM.dd"
        return formatter
    }()

    /// 缓存日期到周键的映射，避免每次界面刷新都重复解析日期
    private static let weekKeyCache = NSCache<NSString, NSString>()

    /// 当前分组方式下，某条日志所属分组的键：按月为 yyyy-MM，按周为 yyyy-Www
    private func groupKey(for dateKey: String) -> String {
        switch groupingMode {
        case .month:
            return String(dateKey.prefix(7))
        case .week:
            if let cached = Self.weekKeyCache.object(forKey: dateKey as NSString) {
                return cached as String
            }
            guard let date = DateHelper.date(fromKey: dateKey) else { return dateKey }
            let components = Self.weekCalendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
            let key = String(format: "%04d-W%02d", components.yearForWeekOfYear ?? 0, components.weekOfYear ?? 0)
            Self.weekKeyCache.setObject(key as NSString, forKey: dateKey as NSString)
            return key
        }
    }

    private var historySections: [LogHistorySection] {
        // 日志本身已按日期倒序，顺序扫描即可完成分组，无需再次排序
        var sections: [LogHistorySection] = []
        var indexByKey: [String: Int] = [:]
        for log in filteredLogs {
            let key = groupKey(for: log.date)
            if let index = indexByKey[key] {
                sections[index].logs.append(log)
            } else {
                indexByKey[key] = sections.count
                sections.append(LogHistorySection(key: key, title: groupTitle(for: key, sampleDate: log.date), logs: [log]))
            }
        }
        return sections
    }

    /// 分组标题：月份显示“2026年12月”，周显示“2026年第52周 · 12.28-01.03”
    private func groupTitle(for key: String, sampleDate: String?) -> String {
        switch groupingMode {
        case .month:
            let parts = key.split(separator: "-")
            guard parts.count == 2, let month = Int(parts[1]) else { return key }
            return "\(parts[0])年\(month)月"
        case .week:
            let parts = key.split(separator: "-W")
            guard parts.count == 2, let year = Int(parts[0]), let week = Int(parts[1]) else { return key }
            guard let dateKey = sampleDate,
                  let date = DateHelper.date(fromKey: dateKey),
                  let interval = Self.weekCalendar.dateInterval(of: .weekOfYear, for: date) else {
                return "\(year)年第\(week)周"
            }
            let end = Self.weekCalendar.date(byAdding: .day, value: 6, to: interval.start) ?? interval.start
            let range = "\(Self.weekRangeFormatter.string(from: interval.start))-\(Self.weekRangeFormatter.string(from: end))"
            return "\(year)年第\(week)周 · \(range)"
        }
    }

    private func isGroupExpanded(_ key: String, defaultKey: String?) -> Bool {
        if !normalizedSearch.isEmpty { return true }
        if expandedLogGroups.contains(key) { return true }
        if collapsedLogGroups.contains(key) { return false }
        // 默认只展开最近有记录的分组，更早分组折叠收纳
        return defaultKey == key
    }

    private func visibleLogs(in section: LogHistorySection) -> [LogRecord] {
        if !normalizedSearch.isEmpty || fullLogGroups.contains(section.key) {
            return section.logs
        }
        return Array(section.logs.prefix(logMonthPreviewLimit))
    }

    private func toggleGroup(_ key: String) {
        if isGroupExpanded(key, defaultKey: historySections.first?.key) {
            expandedLogGroups.remove(key)
            collapsedLogGroups.insert(key)
        } else {
            collapsedLogGroups.remove(key)
            expandedLogGroups.insert(key)
        }
    }

    private func toggleFullGroup(_ key: String) {
        if fullLogGroups.contains(key) {
            fullLogGroups.remove(key)
        } else {
            fullLogGroups.insert(key)
        }
    }

    private func revealLog(date: String) {
        let key = groupKey(for: date)
        expandedLogGroups.insert(key)
        collapsedLogGroups.remove(key)
        guard normalizedSearch.isEmpty else { return }
        if let section = historySections.first(where: { $0.key == key }),
           let index = section.logs.firstIndex(where: { $0.date == date }),
           index >= logMonthPreviewLimit {
            fullLogGroups.insert(key)
        }
    }

    private func syncLogHighlight() {
        let logs = filteredLogs
        let dates = logs.map(\.date)
        if let current = highlightedLogDate, dates.contains(current) { return }
        if dates.contains(selectedDate) {
            highlightedLogDate = selectedDate
        } else {
            highlightedLogDate = logs.first?.date
        }
    }

    private func handleLogKey(_ key: KeyboardNavigationKey) -> Bool {
        let logs = filteredLogs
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
        let list = filteredLogs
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

/// 无底色的线框软盘图标，明确表达“保存”，作为顶栏的辅助操作。
private struct SaveFloppyIcon: View {
    let color: Color

    var body: some View {
        Canvas { context, size in
            let width = size.width
            let height = size.height
            let lineWidth = max(1.2, width * 0.085)
            let half = lineWidth / 2
            let radius = width * 0.14
            let cut = width * 0.27
            let shading = GraphicsContext.Shading.color(color)

            var outline = Path()
            outline.move(to: CGPoint(x: radius, y: half))
            outline.addLine(to: CGPoint(x: width - cut, y: half))
            outline.addLine(to: CGPoint(x: width - half, y: cut))
            outline.addLine(to: CGPoint(x: width - half, y: height - radius))
            outline.addQuadCurve(
                to: CGPoint(x: width - radius, y: height - half),
                control: CGPoint(x: width - half, y: height - half)
            )
            outline.addLine(to: CGPoint(x: radius, y: height - half))
            outline.addQuadCurve(
                to: CGPoint(x: half, y: height - radius),
                control: CGPoint(x: half, y: height - half)
            )
            outline.addLine(to: CGPoint(x: half, y: radius))
            outline.addQuadCurve(
                to: CGPoint(x: radius, y: half),
                control: CGPoint(x: half, y: half)
            )
            context.stroke(
                outline,
                with: shading,
                style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
            )

            let upperLabel = CGRect(x: width * 0.27, y: half, width: width * 0.40, height: height * 0.27)
            context.stroke(
                Path(roundedRect: upperLabel, cornerRadius: width * 0.04),
                with: shading,
                style: StrokeStyle(lineWidth: lineWidth, lineJoin: .round)
            )
            let lowerLabel = CGRect(x: width * 0.26, y: height * 0.58, width: width * 0.48, height: height * 0.26)
            context.stroke(
                Path(roundedRect: lowerLabel, cornerRadius: width * 0.05),
                with: shading,
                style: StrokeStyle(lineWidth: lineWidth, lineJoin: .round)
            )
        }
        .accessibilityHidden(true)
    }
}

@MainActor
private final class LogStatsRefreshBox {
    var task: Task<Void, Never>?
}

private struct LogHistorySection: Identifiable {
    let key: String
    let title: String
    var logs: [LogRecord]
    var id: String { key }
}

struct AddTodoSheet: View {
    let initialDate: String
    let onCreate: (String, TodoPriority, TodoImportance, String, Int, Int?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var priority: TodoPriority = .medium
    @State private var importance: TodoImportance = .normal
    @State private var dueDate: Date
    @State private var dueTime: Date
    @State private var showDeadlinePicker = false
    @State private var reminderEnabled = true
    @State private var errorText = ""

    init(
        initialDate: String,
        onCreate: @escaping (String, TodoPriority, TodoImportance, String, Int, Int?) -> Void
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
            Text("新建待办")
                .font(.system(size: 21, weight: .bold))
                .foregroundStyle(helloText)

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
                        date: $dueDate,
                        time: $dueTime,
                        quickDates: quickDates,
                        onDone: { showDeadlinePicker = false }
                    )
                }
                Toggle(isOn: $reminderEnabled) {
                    Label("到期提醒", systemImage: "bell")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(helloSecondary)
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .helloPointer()
                .help("截止时间到达时发送提醒")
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
            DateHelper.minutes(from: dueTime),
            reminderEnabled ? 0 : nil
        )
        dismiss()
    }
}
