import HelloMacCore
import SwiftUI

/// 大尺寸月历网格：用于日期选择与截止时间弹层，替代偏小的系统图形日历
struct HelloMonthCalendar: View {
    @Binding var selection: Date
    var markerKeys: Set<String> = []
    @State private var year: Int
    @State private var month: Int

    init(selection: Binding<Date>, markerKeys: Set<String> = []) {
        self._selection = selection
        self.markerKeys = markerKeys
        let components = Calendar.current.dateComponents([.year, .month], from: selection.wrappedValue)
        _year = State(initialValue: components.year ?? 2026)
        _month = State(initialValue: components.month ?? 1)
    }

    private var cells: [(key: String, day: Int, inMonth: Bool)] {
        DateHelper.monthCells(year: year, month: month)
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                monthButton(systemName: "chevron.left") { shiftMonth(-1) }
                Spacer()
                Text("\(String(format: "%04d", year))年\(month)月")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(helloText)
                Spacer()
                monthButton(systemName: "chevron.right") { shiftMonth(1) }
            }

            HStack(spacing: 2) {
                ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) { label in
                    Text(label)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(helloSecondary)
                        .frame(maxWidth: .infinity)
                }
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 7), spacing: 3) {
                ForEach(cells, id: \.key) { cell in
                    dayButton(cell)
                }
            }
        }
        .onChange(of: selection) { newValue in
            let components = Calendar.current.dateComponents([.year, .month], from: newValue)
            guard let newYear = components.year, let newMonth = components.month else { return }
            if newYear != year || newMonth != month {
                year = newYear
                month = newMonth
            }
        }
    }

    private func monthButton(systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(helloSecondary)
                .frame(width: 32, height: 32)
                .background(helloCanvas, in: RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain).helloPointer()
    }

    private func dayButton(_ cell: (key: String, day: Int, inMonth: Bool)) -> some View {
        let isSelected = cell.key == DateHelper.key(from: selection)
        let isToday = cell.key == DateHelper.todayKey()
        let hasMarker = markerKeys.contains(cell.key) && !isSelected
        return Button {
            if let date = DateHelper.date(fromKey: cell.key) {
                selection = date
            }
        } label: {
            HelloCalendarDayCell(
                day: cell.day,
                inMonth: cell.inMonth,
                isSelected: isSelected,
                isToday: isToday,
                hasMarker: hasMarker
            )
        }
        .buttonStyle(.plain).helloPointer()
        .accessibilityLabel("\(cell.key)\(isToday ? "，今天" : "")\(hasMarker ? "，有记录" : "")")
    }

    private func shiftMonth(_ delta: Int) {
        let shifted = DateHelper.shiftMonth(year: year, month: month, delta: delta)
        year = shifted.year
        month = shifted.month
    }
}

private struct HelloCalendarDayCell: View {
    let day: Int
    let inMonth: Bool
    let isSelected: Bool
    let isToday: Bool
    let hasMarker: Bool
    @State private var isHovering = false

    var body: some View {
        ZStack {
            if isSelected {
                Circle().fill(helloAccent)
            } else if isHovering {
                Circle().fill(helloAccentSoft)
            } else if isToday {
                Circle().stroke(helloAccent.opacity(0.55), lineWidth: 1.5)
            }
            Text("\(day)")
                .font(.system(size: 14.5, weight: isSelected || isToday ? .semibold : .regular))
                .foregroundStyle(
                    isSelected ? Color.white : (inMonth ? (isToday ? helloAccent : helloText) : helloSecondary.opacity(0.45))
                )
            if hasMarker {
                Circle()
                    .fill(helloAccent)
                    .frame(width: 4, height: 4)
                    .offset(y: 14)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 38)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
    }
}

/// 日期弹层中的快捷日期胶囊
struct HelloQuickDateChip: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(helloText)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(helloCanvas, in: Capsule())
                .overlay(Capsule().stroke(helloBorder, lineWidth: 1))
        }
        .buttonStyle(.plain).helloPointer()
    }
}

/// 弹出面板中的快捷日期选项
struct HelloQuickDateChoice: Identifiable {
    let id: String
    let title: String
    let date: Date

    static func day(title: String, offset: Int) -> HelloQuickDateChoice {
        let key = DateHelper.addDays(offset, to: DateHelper.todayKey())
        let date = DateHelper.date(fromKey: key) ?? Date()
        return HelloQuickDateChoice(id: "\(title)-\(offset)", title: title, date: date)
    }

    static func nextMonday(title: String = "下周一") -> HelloQuickDateChoice {
        let calendar = Calendar.current
        let today = Date()
        var resolved = today
        for offset in 1...7 {
            if let candidate = calendar.date(byAdding: .day, value: offset, to: today),
               calendar.component(.weekday, from: candidate) == 2 {
                resolved = candidate
                break
            }
        }
        return HelloQuickDateChoice(id: "next-monday", title: title, date: resolved)
    }

    static func addingMonths(title: String, months: Int) -> HelloQuickDateChoice {
        let calendar = Calendar.current
        let target = calendar.date(byAdding: .month, value: months, to: Date()) ?? Date()
        return HelloQuickDateChoice(id: "\(title)-\(months)", title: title, date: target)
    }
}

/// 统一的宽幅日期时间弹出面板：大月历 + 快捷日期 + 可选的时间与时点预设
struct HelloDateTimePanel: View {
    let title: String
    var subtitle: String = ""
    @Binding var date: Date
    var time: Binding<Date>? = nil
    var quickDates: [HelloQuickDateChoice] = []
    var timePresets: [Int] = [9 * 60, 12 * 60, 18 * 60, 22 * 60]
    var onTimePicked: (() -> Void)? = nil
    var onDone: () -> Void

    private var summaryLabel: String {
        let key = DateHelper.key(from: date)
        if let time {
            return DateHelper.displayDateTime(key, minutes: DateHelper.minutes(from: time.wrappedValue))
        }
        return DateHelper.displayShort(key)
    }

    private var hour: Int {
        guard let time else { return 0 }
        return Calendar.current.component(.hour, from: time.wrappedValue)
    }

    private var minute: Int {
        guard let time else { return 0 }
        return Calendar.current.component(.minute, from: time.wrappedValue)
    }

    private var minuteOptions: [Int] {
        var values = Array(stride(from: 0, through: 55, by: 5))
        if !values.contains(minute) {
            values.append(minute)
            values.sort()
        }
        return values
    }

    private var hourBinding: Binding<Int> {
        Binding(
            get: { hour },
            set: { setTime(hour: $0, minute: minute) }
        )
    }

    private var minuteBinding: Binding<Int> {
        Binding(
            get: { minute },
            set: { setTime(hour: hour, minute: $0) }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(helloText)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 12.5))
                            .foregroundStyle(helloSecondary)
                    }
                }
                Spacer()
                Text(summaryLabel)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(helloAccent)
            }

            HelloMonthCalendar(selection: $date)

            if !quickDates.isEmpty {
                HStack(spacing: 8) {
                    ForEach(quickDates) { choice in
                        HelloQuickDateChip(title: choice.title) {
                            date = choice.date
                        }
                    }
                    Spacer()
                }
            }

            if time != nil {
                Divider()

                HStack(spacing: 10) {
                    Label("时间", systemImage: "clock")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(helloText)
                    Spacer()
                    HStack(spacing: 6) {
                        Picker("时", selection: hourBinding) {
                            ForEach(0..<24, id: \.self) { value in
                                Text(String(format: "%02d", value)).tag(value)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .controlSize(.large)
                        .frame(width: 78)
                        .helloPointer()

                        Text("时")
                            .font(.system(size: 12.5))
                            .foregroundStyle(helloSecondary)

                        Picker("分", selection: minuteBinding) {
                            ForEach(minuteOptions, id: \.self) { value in
                                Text(String(format: "%02d", value)).tag(value)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .controlSize(.large)
                        .frame(width: 78)
                        .helloPointer()

                        Text("分")
                            .font(.system(size: 12.5))
                            .foregroundStyle(helloSecondary)
                    }
                }

                HStack(spacing: 8) {
                    ForEach(timePresets, id: \.self) { total in
                        let selected = hour == total / 60 && minute == total % 60
                        Button(String(format: "%02d:%02d", total / 60, total % 60)) {
                            setTime(hour: total / 60, minute: total % 60)
                        }
                        .buttonStyle(.plain).helloPointer()
                        .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? helloAccent : helloText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(selected ? helloAccentSoft : helloCanvas, in: Capsule())
                        .overlay(Capsule().stroke(selected ? helloAccent.opacity(0.4) : helloBorder, lineWidth: 1))
                    }
                    Spacer()
                }
            }

            Divider()

            HStack {
                Spacer()
                Button("完成", action: onDone)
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

    private func setTime(hour: Int, minute: Int) {
        guard let time else { return }
        var components = Calendar.current.dateComponents([.year, .month, .day], from: date)
        components.hour = hour
        components.minute = minute
        if let updated = Calendar.current.date(from: components) {
            time.wrappedValue = updated
            onTimePicked?()
        }
    }
}
