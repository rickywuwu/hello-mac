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
    light: NSColor(calibratedRed: 0.949, green: 0.953, blue: 0.965, alpha: 1),
    dark: NSColor(calibratedRed: 0.082, green: 0.086, blue: 0.094, alpha: 1)
)
let helloSurface = helloDynamicColor(
    light: NSColor(calibratedRed: 1, green: 1, blue: 1, alpha: 1),
    dark: NSColor(calibratedRed: 0.118, green: 0.125, blue: 0.137, alpha: 1)
)
let helloSidebar = helloDynamicColor(
    light: NSColor(calibratedRed: 0.937, green: 0.945, blue: 0.957, alpha: 1),
    dark: NSColor(calibratedRed: 0.102, green: 0.106, blue: 0.118, alpha: 1)
)
let helloBorder = helloDynamicColor(
    light: NSColor(calibratedRed: 0.878, green: 0.890, blue: 0.906, alpha: 1),
    dark: NSColor(calibratedRed: 0.212, green: 0.224, blue: 0.247, alpha: 1)
)
let helloText = helloDynamicColor(
    light: NSColor(calibratedRed: 0.110, green: 0.125, blue: 0.149, alpha: 1),
    dark: NSColor(calibratedRed: 0.914, green: 0.925, blue: 0.941, alpha: 1)
)
let helloSecondary = helloDynamicColor(
    light: NSColor(calibratedRed: 0.404, green: 0.435, blue: 0.482, alpha: 1),
    dark: NSColor(calibratedRed: 0.620, green: 0.651, blue: 0.698, alpha: 1)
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
        .frame(minWidth: 1060, minHeight: 680)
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
        HStack(spacing: 20) {
            ZStack(alignment: .bottomTrailing) {
                HStack(spacing: 4) {
                    Text("Hello")
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundStyle(helloText)
                    Circle().fill(helloAccent).frame(width: 5, height: 5).offset(y: 4)
                }
                Text(AppInfo.versionLabel)
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(helloAccent)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(helloAccentSoft, in: Capsule())
                    .overlay(Capsule().stroke(helloAccent.opacity(0.25), lineWidth: 0.5))
                    .offset(x: 15, y: 10)
                    .accessibilityLabel("版本 \(AppInfo.versionLabel)")
            }
            .padding(.trailing, 32)
            .padding(.bottom, 2)

            HStack(spacing: 4) {
                ForEach(AppPage.allCases) { page in
                    Button {
                        switchPage(to: page)
                    } label: {
                        Label(page.title, systemImage: page.symbol)
                            .font(.system(size: 13.5, weight: model.page == page ? .semibold : .regular))
                            .labelStyle(.titleAndIcon)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 9)
                                    .fill(model.page == page ? helloAccentSoft : Color.clear)
                            )
                            .foregroundStyle(model.page == page ? helloAccent : helloSecondary)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).helloPointer()
                    .accessibilityIdentifier("nav-\(page.rawValue)")
                }
            }

            Spacer()

            Button {
                Task { await model.cycleTheme() }
            } label: {
                Image(systemName: model.themeMode == "system" ? "circle.lefthalf.filled" : model.themeMode == "light" ? "sun.max" : "moon")
                    .font(.system(size: 15))
                    .foregroundStyle(helloSecondary)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).helloPointer()
            .help("切换主题")

            Button {
                NSApp.sendAction(#selector(AppDelegate.openSettingsAction), to: NSApp.delegate, from: nil)
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 15))
                    .foregroundStyle(helloSecondary)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).helloPointer()
            .help("设置 (⌘,)")
        }
        .padding(.horizontal, 22)
        .frame(height: 58)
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
        // 先切换页面，再在后台完成旧页面保存，避免大笔记保存时切换卡顿
        let flush = model.flushActiveEditor
        model.page = page
        guard let flush else { return }
        Task {
            let ok = await flush()
            if !ok {
                model.showToast("当前笔记尚未成功保存，请返回「工作笔记」检查草稿")
            }
        }
    }
}

struct EmptyStateView: View {
    let icon: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(.secondary.opacity(0.85))
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(helloText)
            Text(message)
                .font(.system(size: 13.5))
                .foregroundStyle(helloSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .frame(maxWidth: 360)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(48)
    }
}
