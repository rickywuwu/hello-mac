import SwiftUI

extension Notification.Name {
    static let helloFindRequested = Notification.Name("HelloFindRequested")
}

struct FindReplaceResult: Equatable {
    let index: Int
    let count: Int
    let replaced: Int

    static let empty = FindReplaceResult(index: 0, count: 0, replaced: 0)

    var countLabel: String {
        if replaced > 0 { return "已替换 \(replaced) 处" }
        if count == 0 { return "无匹配" }
        return "\(index)/\(count)"
    }
}

/// 日志与笔记共用的查找/替换条：查找保持常驻可见，替换按需展开。
struct FindReplaceBar: View {
    @Binding var query: String
    @Binding var replacement: String
    @Binding var showsReplace: Bool

    let result: FindReplaceResult
    let onPrevious: () -> Void
    let onNext: () -> Void
    let onReplace: () -> Void
    let onReplaceAll: () -> Void
    let onClose: () -> Void

    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case query
        case replacement
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                field(label: "查找", placeholder: "输入要查找的内容…", text: $query, focus: .query) {
                    onNext()
                }

                Text(result.countLabel)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(result.count == 0 && !query.isEmpty ? .orange : helloSecondary)
                    .frame(minWidth: 48, alignment: .center)
                    .lineLimit(1)

                iconButton("chevron.up", help: "上一个匹配", action: onPrevious)
                    .disabled(result.count == 0)
                iconButton("chevron.down", help: "下一个匹配", action: onNext)
                    .disabled(result.count == 0)

                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        showsReplace.toggle()
                    }
                    if showsReplace { focusedField = .replacement }
                } label: {
                    Label(showsReplace ? "收起替换" : "替换", systemImage: showsReplace ? "chevron.up" : "arrow.triangle.2.circlepath")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(showsReplace ? helloAccent : helloText)
                        .padding(.horizontal, 9)
                        .frame(height: 30)
                        .background(showsReplace ? helloAccentSoft : helloCanvas, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(showsReplace ? helloAccent.opacity(0.3) : helloBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .helloPointer()
                .help(showsReplace ? "收起替换" : "显示替换")

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(helloSecondary)
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .helloPointer()
                .help("关闭查找")
            }

            if showsReplace {
                HStack(spacing: 8) {
                    field(label: "替换", placeholder: "替换为…", text: $replacement, focus: .replacement) {
                        onReplace()
                    }

                    Button("替换") { onReplace() }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                        .helloPointer()
                        .disabled(result.count == 0)

                    Button("全部替换") { onReplaceAll() }
                        .buttonStyle(.borderedProminent)
                        .tint(helloAccent)
                        .controlSize(.regular)
                        .helloPointer()
                        .disabled(result.count == 0)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(helloCanvas)
        .overlay(alignment: .bottom) { Rectangle().fill(helloBorder).frame(height: 1) }
        .onAppear {
            Task { @MainActor in
                await Task.yield()
                focusedField = .query
            }
        }
        .onExitCommand(perform: onClose)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("查找和替换")
    }

    private func field(
        label: String,
        placeholder: String,
        text: Binding<String>,
        focus: Field,
        onSubmit: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 7) {
            Text(label)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(helloSecondary)
            Image(systemName: focus == .query ? "magnifyingglass" : "arrow.turn.down.right")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(helloSecondary)
            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
                .focused($focusedField, equals: focus)
                .onSubmit(onSubmit)
                .onChange(of: text.wrappedValue) { _ in
                    if focus == .query { onNext() }
                }
            if !text.wrappedValue.isEmpty {
                Button { text.wrappedValue = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(helloSecondary.opacity(0.7))
                }
                .buttonStyle(.plain)
                .helloPointer()
                .help("清除")
            }
        }
        .padding(.horizontal, 10)
        .frame(minWidth: 190, minHeight: 32)
        .background(helloSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(helloBorder, lineWidth: 1))
    }

    private func iconButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(helloSecondary)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .helloPointer()
        .help(help)
    }
}
