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
/// 小字号强调文字与图标在浅色/深色背景上都需要足够对比度。
let helloAccentText = helloDynamicColor(
    light: NSColor(calibratedRed: 0.165, green: 0.357, blue: 0.863, alpha: 1),
    dark: NSColor(calibratedRed: 0.643, green: 0.765, blue: 1.0, alpha: 1)
)

@MainActor
private var cachedHelloBrandMark: NSImage?

/// AppIcon.icns 继续保留完整的 macOS 应用图标；工作台内使用去除中性底色后的品牌图案，
/// 避免在浅色/深色界面上出现一块突兀的白色或暗色背景。
@MainActor
func helloBrandMarkImage() -> NSImage {
    if let cachedHelloBrandMark { return cachedHelloBrandMark }
    guard let source = NSApp.applicationIconImage else { return NSImage(size: NSSize(width: 1, height: 1)) }
    guard let cgImage = source.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return source }
    let width = cgImage.width
    let height = cgImage.height
    guard width > 0, height > 0 else { return source }
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let context = CGContext(
        data: &pixels,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return source }
    context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
    // 白底、灰色阴影和透明边缘都是低饱和度像素，直接清空交给宿主界面透出。
    for index in stride(from: 0, to: pixels.count, by: 4) {
        let red = Int(pixels[index])
        let green = Int(pixels[index + 1])
        let blue = Int(pixels[index + 2])
        let alpha = Int(pixels[index + 3])
        let saturation = max(red, green, blue) - min(red, green, blue)
        if alpha == 0 || saturation < 26 {
            pixels[index] = 0
            pixels[index + 1] = 0
            pixels[index + 2] = 0
            pixels[index + 3] = 0
        }
    }
    guard let provider = CGDataProvider(data: Data(pixels) as CFData),
          let markCG = CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
          ) else { return source }
    let mark = NSImage(cgImage: markCG, size: NSSize(width: width, height: height))
    cachedHelloBrandMark = mark
    return mark
}

struct HelloBrandMarkView: View {
    let size: CGFloat

    var body: some View {
        Image(nsImage: helloBrandMarkImage())
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// 主窗口顶栏的世界时间入口：点击后在按钮下方展开原生浮窗，展示三地时间、时差与跨日。
private struct HelloWorldClockControl: View {
    @State private var isPresented = false
    @State private var isHovering = false

    var body: some View {
        TimelineView(.everyMinute) { context in
            let readings = WorldClockReading.readings(at: context.date)
            Button {
                isPresented.toggle()
            } label: {
                clockLabel(readings: readings)
            }
            .buttonStyle(.plain)
            .helloPointer()
            .onHover { isHovering = $0 }
            .help("查看三地当前时间、日期与时差")
            .accessibilityLabel("世界时间")
            .accessibilityValue(accessibilityValue(readings: readings))
        }
        .popover(isPresented: $isPresented, arrowEdge: .top) {
            TimelineView(.everyMinute) { context in
                HelloWorldClockPanel(readings: WorldClockReading.readings(at: context.date))
            }
        }
    }

    private func clockLabel(readings: [WorldClockReading]) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "clock")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(isPresented ? helloAccentText : helloSecondary)
                .accessibilityHidden(true)
            HStack(spacing: 8) {
                ForEach(Array(readings.enumerated()), id: \.element.id) { index, reading in
                    if index > 0 {
                        Rectangle()
                            .fill(helloBorder)
                            .frame(width: 1, height: 11)
                            .accessibilityHidden(true)
                    }
                    HStack(spacing: 4) {
                        Text(reading.city)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(helloSecondary)
                        Text(reading.time)
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(helloText)
                    }
                }
            }
            Image(systemName: "chevron.down")
                .font(.system(size: 8.5, weight: .bold))
                .foregroundStyle(helloSecondary.opacity(0.7))
                .rotationEffect(.degrees(isPresented ? 180 : 0))
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isPresented ? helloAccentSoft.opacity(0.85) : (isHovering ? helloCanvas : Color.clear))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(isPresented ? helloBorder : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .animation(.easeOut(duration: 0.14), value: isPresented)
        .animation(.easeOut(duration: 0.12), value: isHovering)
    }

    private func accessibilityValue(readings: [WorldClockReading]) -> String {
        readings.map { reading in
            let day: String
            switch reading.dayOffset {
            case 1: day = "次日"
            case -1: day = "前一日"
            default: day = reading.dayOffset == 0 ? "" : "\(reading.dayOffset) 天"
            }
            return "\(reading.city) \(reading.time)\(day.isEmpty ? "" : " \(day)")"
        }.joined(separator: "，")
    }
}

/// 世界时间浮窗：三地各占一行，以北京为基准，明确标出时差与跨日。
struct HelloWorldClockPanel: View {
    let readings: [WorldClockReading]

    private var reference: WorldClockReading? {
        readings.first(where: { $0.hourOffset == 0 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(helloAccentSoft)
                    Image(systemName: "clock")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(helloAccentText)
                }
                .frame(width: 30, height: 30)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("世界时间")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(helloText)
                    Text("以北京时间为基准")
                        .font(.system(size: 11.5))
                        .foregroundStyle(helloSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 3)

            VStack(spacing: 8) {
                ForEach(readings) { reading in
                    HelloWorldClockRow(reading: reading, reference: reference)
                }
            }
        }
        .padding(14)
        .frame(width: 340)
        .background(helloSurface)
    }
}

struct HelloWorldClockRow: View {
    let reading: WorldClockReading
    let reference: WorldClockReading?

    private var isReference: Bool { reading.id == reference?.id }

    private var offsetText: String {
        if isReference { return "基准" }
        if reading.hourOffset == 0 { return "同北京" }
        return reading.hourOffset > 0 ? "快 \(reading.hourOffset) 小时" : "慢 \(abs(reading.hourOffset)) 小时"
    }

    private var dayBadgeText: String? {
        switch reading.dayOffset {
        case 1: return "次日"
        case -1: return "前一日"
        case let offset where offset > 1: return "\(offset) 天后"
        case let offset where offset < -1: return "\(-offset) 天前"
        default: return nil
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(isReference ? helloAccentText : helloSecondary.opacity(0.35))
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(reading.city)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(helloText)
                    Text(reading.region)
                        .font(.system(size: 11.5))
                        .foregroundStyle(helloSecondary)
                    Text(offsetText)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(isReference ? helloAccentText : helloSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            Capsule()
                                .fill(isReference ? helloAccentSoft : helloSurface)
                        )
                        .overlay(
                            Capsule()
                                .stroke(isReference ? Color.clear : helloBorder.opacity(0.8), lineWidth: 1)
                        )
                }
                HStack(spacing: 6) {
                    Text(reading.date)
                        .font(.system(size: 11.5))
                        .foregroundStyle(helloSecondary)
                    if let dayBadgeText {
                        Text(dayBadgeText)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(helloAccentText)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(helloAccentSoft, in: Capsule())
                    }
                }
            }
            Spacer(minLength: 8)
            Text(reading.time)
                .font(.system(size: 24, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(helloText)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isReference ? helloAccentSoft.opacity(0.55) : helloCanvas.opacity(0.65))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(isReference ? helloAccent.opacity(0.22) : helloBorder.opacity(0.65), lineWidth: 1)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        var parts = ["\(reading.city) \(reading.region)", reading.time, reading.date]
        if let dayBadgeText { parts.append(dayBadgeText) }
        parts.append(isReference ? "基准" : offsetText)
        return parts.joined(separator: "，")
    }
}

private struct HelloTopBarNavItem: View {
    let page: AppPage
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Label(page.title, systemImage: page.symbol)
                .font(.system(size: 13.5, weight: isSelected ? .semibold : .regular))
                .labelStyle(.titleAndIcon)
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(isSelected ? helloAccentSoft : (isHovering ? helloCanvas : Color.clear))
                )
                .foregroundStyle(isSelected ? helloAccentText : (isHovering ? helloText : helloSecondary))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .helloPointer()
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .accessibilityIdentifier("nav-\(page.rawValue)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct HelloTopBarIconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(isHovering ? helloText : helloSecondary)
                .frame(width: 32, height: 32)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(isHovering ? helloCanvas : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .helloPointer()
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .help(help)
    }
}

struct MainView: View {
    @EnvironmentObject var model: AppModel
    @State private var pageSwitchInProgress = false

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
        HStack(spacing: 14) {
            HStack(spacing: 8) {
                HelloBrandMarkView(size: 26)
                Text("Hello")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .foregroundStyle(helloText)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Hello")
            .padding(.trailing, 8)

            HStack(spacing: 3) {
                ForEach(AppPage.allCases) { page in
                    HelloTopBarNavItem(page: page, isSelected: model.page == page) {
                        switchPage(to: page)
                    }
                    .disabled(pageSwitchInProgress)
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                HelloWorldClockControl()
                Rectangle()
                    .fill(helloBorder)
                    .frame(width: 1, height: 18)
                    .padding(.horizontal, 4)
                    .accessibilityHidden(true)
                HelloTopBarIconButton(
                    symbol: model.themeMode == "system" ? "circle.lefthalf.filled" : model.themeMode == "light" ? "sun.max" : "moon",
                    help: "切换主题"
                ) {
                    Task { await model.cycleTheme() }
                }
                HelloTopBarIconButton(symbol: "gearshape", help: "设置 (⌘,)") {
                    NSApp.sendAction(#selector(AppDelegate.openSettingsAction), to: NSApp.delegate, from: nil)
                }
            }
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
        let flush = model.flushActiveEditor
        guard let flush else {
            model.page = page
            return
        }
        guard !pageSwitchInProgress else { return }
        pageSwitchInProgress = true
        Task { @MainActor in
            let ok = await flush()
            if !ok {
                model.showToast("内容尚未成功保存，请返回检查草稿")
            } else {
                model.page = page
            }
            pageSwitchInProgress = false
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
