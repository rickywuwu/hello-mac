import AppKit
import HelloMacCore
import SwiftUI

/// 飞书风格主题色：清爽白底、蓝色主色、柔和分隔线与选中态
private func helloDynamicColor(light: NSColor, dark: NSColor) -> Color {
    Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
    })
}

let helloAccent = Color(red: 0.2, green: 0.439, blue: 1.0) // #3370FF
let helloCanvas = helloDynamicColor(
    light: NSColor(calibratedRed: 0.961, green: 0.965, blue: 0.976, alpha: 1),
    dark: NSColor(calibratedRed: 0.094, green: 0.098, blue: 0.106, alpha: 1)
)
let helloSurface = helloDynamicColor(
    light: NSColor(calibratedRed: 1, green: 1, blue: 1, alpha: 1),
    dark: NSColor(calibratedRed: 0.122, green: 0.129, blue: 0.141, alpha: 1)
)
let helloSidebar = helloDynamicColor(
    light: NSColor(calibratedRed: 0.969, green: 0.973, blue: 0.980, alpha: 1),
    dark: NSColor(calibratedRed: 0.106, green: 0.110, blue: 0.121, alpha: 1)
)
let helloBorder = helloDynamicColor(
    light: NSColor(calibratedRed: 0.898, green: 0.906, blue: 0.922, alpha: 1),
    dark: NSColor(calibratedRed: 0.212, green: 0.224, blue: 0.247, alpha: 1)
)
let helloText = helloDynamicColor(
    light: NSColor(calibratedRed: 0.122, green: 0.137, blue: 0.161, alpha: 1),
    dark: NSColor(calibratedRed: 0.898, green: 0.910, blue: 0.929, alpha: 1)
)
let helloSecondary = helloDynamicColor(
    light: NSColor(calibratedRed: 0.392, green: 0.416, blue: 0.451, alpha: 1),
    dark: NSColor(calibratedRed: 0.612, green: 0.639, blue: 0.675, alpha: 1)
)
let helloAccentSoft = helloDynamicColor(
    light: NSColor(calibratedRed: 0.918, green: 0.941, blue: 1.0, alpha: 1),
    dark: NSColor(calibratedRed: 0.145, green: 0.208, blue: 0.353, alpha: 1)
)

struct MainView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                topBar
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(helloCanvas)
            }
            if let toast = model.toastMessage {
                Text(toast)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(Color.black.opacity(0.82), in: Capsule())
                    .shadow(color: Color.black.opacity(0.18), radius: 10, x: 0, y: 4)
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
        HStack(spacing: 16) {
            ZStack(alignment: .bottomTrailing) {
                HStack(spacing: 4) {
                    Text("Hello")
                        .font(.system(size: 19, weight: .bold, design: .rounded))
                        .foregroundStyle(helloText)
                    Circle().fill(helloAccent).frame(width: 5, height: 5).offset(y: 4)
                }
                Text(AppInfo.versionLabel)
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundStyle(helloAccent)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(helloAccentSoft, in: Capsule())
                    .overlay(Capsule().stroke(helloAccent.opacity(0.25), lineWidth: 0.5))
                    .offset(x: 14, y: 9)
                    .accessibilityLabel("版本 \(AppInfo.versionLabel)")
            }
            .padding(.trailing, 30)
            .padding(.bottom, 2)

            HStack(spacing: 2) {
                ForEach(AppPage.allCases) { page in
                    Button {
                        switchPage(to: page)
                    } label: {
                        Label(page.title, systemImage: page.symbol)
                            .font(.system(size: 13, weight: model.page == page ? .semibold : .regular))
                            .labelStyle(.titleAndIcon)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 7)
                                    .fill(model.page == page ? helloAccentSoft : Color.clear)
                            )
                            .foregroundStyle(model.page == page ? helloAccent : helloSecondary)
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
                    .foregroundStyle(helloSecondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("切换主题")

            Button {
                NSApp.sendAction(#selector(AppDelegate.openSettingsAction), to: NSApp.delegate, from: nil)
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 14))
                    .foregroundStyle(helloSecondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("设置 (⌘,)")
        }
        .padding(.horizontal, 16)
        .frame(height: 48)
        .background(helloSurface)
        .overlay(alignment: .bottom) {
            Rectangle().fill(helloBorder).frame(height: 1)
        }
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
