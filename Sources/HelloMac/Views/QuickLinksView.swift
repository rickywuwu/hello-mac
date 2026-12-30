import HelloMacCore
import SwiftUI

struct QuickLinksView: View {
    @EnvironmentObject var model: AppModel
    @State private var query = ""
    @State private var editingLink: QuickLink?
    @State private var isCreating = false
    @State private var deleteTarget: QuickLink?
    @State private var errorMessage: String?

    private var filtered: [QuickLink] {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !keyword.isEmpty else { return model.quickLinks }
        return model.quickLinks.filter { link in
            let host = URL(string: link.url)?.host?.lowercased() ?? ""
            return link.name.lowercased().contains(keyword) || link.group.lowercased().contains(keyword) || host.contains(keyword)
        }
    }

    private var groups: [(name: String, links: [QuickLink])] {
        let grouped = Dictionary(grouping: filtered) { $0.group.isEmpty ? "未分组" : $0.group }
        return grouped.keys.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }.map { key in
            (key, grouped[key] ?? [])
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索名称、分组或主机名…", text: $query)
                        .textFieldStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8).fill(helloCanvas))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(helloBorder, lineWidth: 1))
                .frame(maxWidth: 360)
                Spacer()
                Text("全局快捷键 \(HotKeyOption.option(for: model.quickLinkHotkey).label)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Button {
                    isCreating = true
                } label: {
                    Label("新建链接", systemImage: "plus").font(.system(size: 12.5))
                }
                .buttonStyle(.borderedProminent)
                .tint(helloAccent)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
            .background(helloSurface)
            .overlay(alignment: .bottom) { Rectangle().fill(helloBorder).frame(height: 1) }

            if filtered.isEmpty {
                EmptyStateView(icon: "link", title: "还没有快捷链接", message: "添加常用网址，按 \(HotKeyOption.option(for: model.quickLinkHotkey).label) 可在任意应用里快速打开。")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(groups, id: \.name) { group in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(group.name)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                ForEach(group.links) { link in
                                    row(link)
                                }
                            }
                        }
                    }
                    .padding(20)
                }
            }
        }
        .background(helloCanvas)
        .sheet(isPresented: $isCreating) {
            QuickLinkEditorSheet(link: nil) { link in
                Task {
                    do { _ = try await model.saveQuickLink(link) }
                    catch { errorMessage = error.localizedDescription }
                }
            }
            .environmentObject(model)
        }
        .sheet(item: $editingLink) { link in
            QuickLinkEditorSheet(link: link) { updated in
                Task {
                    do { _ = try await model.saveQuickLink(updated) }
                    catch { errorMessage = error.localizedDescription }
                }
            }
            .environmentObject(model)
        }
        .alert("删除快捷链接", isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }), presenting: deleteTarget) { link in
            Button("取消", role: .cancel) { deleteTarget = nil }
            Button("删除", role: .destructive) {
                Task {
                    do { try await model.deleteQuickLink(link.id); deleteTarget = nil }
                    catch { errorMessage = error.localizedDescription }
                }
            }
        } message: { link in
            Text("确定删除「\(link.name)」吗？")
        }
        .alert("操作失败", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("好", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
    }

    private func row(_ link: QuickLink) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "link.circle.fill").font(.system(size: 18)).foregroundStyle(helloAccent)
            VStack(alignment: .leading, spacing: 2) {
                Text(link.name).font(.system(size: 13.5, weight: .medium))
                Text(link.url).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if let opened = link.lastOpenedAt, !opened.isEmpty {
                Text("最近 \(DateHelper.relativeTime(opened))").font(.system(size: 11)).foregroundStyle(.tertiary)
            }
            Button("打开") {
                Task {
                    do { try await model.openQuickLink(link) }
                    catch { errorMessage = error.localizedDescription }
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            Button {
                editingLink = link
            } label: { Image(systemName: "square.and.pencil") }
            .buttonStyle(.borderless)
            .help("编辑")
            Button {
                deleteTarget = link
            } label: { Image(systemName: "trash") }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("删除")
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(helloSurface))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(helloBorder, lineWidth: 1))
    }
}

struct QuickLinkEditorSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let link: QuickLink?
    let onSave: (QuickLink) -> Void
    @State private var name = ""
    @State private var urlString = ""
    @State private var group = ""
    @State private var errorText = ""
    @State private var initialized = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(link == nil ? "新建快捷链接" : "编辑快捷链接").font(.system(size: 16, weight: .semibold))
            TextField("名称（可选，默认取主机名）", text: $name).textFieldStyle(.roundedBorder)
            TextField("https://example.com", text: $urlString).textFieldStyle(.roundedBorder)
            TextField("分组（可选）", text: $group).textFieldStyle(.roundedBorder)
            if !errorText.isEmpty {
                Text(errorText).font(.system(size: 12)).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("保存") {
                    let trimmedURL = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard TextUtilities.isValidQuickLinkURL(trimmedURL) else {
                        errorText = "请输入合法的 HTTP(S) 地址（需包含主机名，不能包含账号密码）"
                        return
                    }
                    var item = link ?? QuickLink(name: name, url: trimmedURL, group: group)
                    item.name = name
                    item.url = trimmedURL
                    item.group = group
                    onSave(item)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(helloAccent)
            }
        }
        .padding(22)
        .frame(width: 460)
        .onAppear {
            guard !initialized else { return }
            initialized = true
            if let link {
                name = link.name
                urlString = link.url
                group = link.group
            }
        }
    }
}
