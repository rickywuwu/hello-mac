import AppKit
import HelloMacCore
import SwiftUI

let helloAccent = Color(red: 0.784, green: 0.443, blue: 0.227)

struct MainView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                topBar
                Divider()
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let toast = model.toastMessage {
                Text(toast)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(Color.black.opacity(0.82), in: Capsule())
                    .padding(.bottom, 22)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(.easeInOut(duration: 0.18), value: model.toastMessage)
        .frame(minWidth: 980, minHeight: 640)
        .tint(helloAccent)
        .preferredColorScheme(colorScheme)
    }

    private var colorScheme: ColorScheme? {
        switch model.themeMode {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    private var topBar: some View {
        HStack(spacing: 18) {
            HStack(spacing: 3) {
                Text("Hello")
                    .font(.system(size: 20, weight: .bold, design: .serif))
                Circle().fill(helloAccent).frame(width: 5, height: 5).offset(y: 4)
            }
            .padding(.trailing, 6)

            HStack(spacing: 4) {
                ForEach(AppPage.allCases) { page in
                    Button {
                        switchPage(to: page)
                    } label: {
                        Label(page.title, systemImage: page.symbol)
                            .font(.system(size: 13, weight: model.page == page ? .semibold : .regular))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(model.page == page ? helloAccent.opacity(0.14) : Color.clear)
                            )
                            .foregroundStyle(model.page == page ? helloAccent : Color.primary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("nav-\(page.rawValue)")
                }
            }

            Spacer()

            Button {
                Task { await model.cycleTheme() }
            } label: {
                Image(systemName: model.themeMode == "system" ? "circle.lefthalf.filled" : model.themeMode == "light" ? "sun.max" : "moon")
                    .font(.system(size: 14))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.borderless)
            .help("切换主题")

            Button {
                NSApp.sendAction(#selector(AppDelegate.openSettingsAction), to: NSApp.delegate, from: nil)
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 14))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.borderless)
            .help("设置 (⌘,)")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(.bar)
    }

    @ViewBuilder
    private var content: some View {
        switch model.page {
        case .logs:
            LogsView()
        case .calendar:
            CalendarView()
        case .notes:
            NotesView(model: model)
        case .todos:
            TodosView()
        case .quickLinks:
            QuickLinksView()
        }
    }

    private func switchPage(to page: AppPage) {
        guard page != model.page else { return }
        Task {
            if let flush = model.flushActiveEditor {
                let ok = await flush()
                if !ok {
                    model.showToast("当前笔记尚未成功保存，已停留在笔记页")
                    return
                }
            }
            model.page = page
        }
    }
}

struct EmptyStateView: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 30))
                .foregroundStyle(.secondary)
            Text(title).font(.system(size: 15, weight: .semibold))
            Text(message)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }
}
