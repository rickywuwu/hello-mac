import AppKit
import SwiftUI
import WebKit

/// 方向键与回车键导航事件
enum KeyboardNavigationKey {
    case up
    case down
    case left
    case right
    case enter
}

private struct KeyboardNavigationModifier: ViewModifier {
    /// 是否允许在搜索文本框中继续使用方向键操作列表（左右键仅在光标到达边界时切换）
    let allowsTextInputNavigation: Bool
    let handler: (KeyboardNavigationKey) -> Bool
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear { install() }
            .onDisappear { remove() }
    }

    private func install() {
        remove()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // 只处理主窗口内的按键，避免干扰快速打开浮层、设置窗口或弹窗输入
            guard let keyWindow = NSApp.keyWindow, keyWindow === NSApp.mainWindow else { return event }
            let key: KeyboardNavigationKey
            switch event.keyCode {
            case 126: key = .up
            case 125: key = .down
            case 123: key = .left
            case 124: key = .right
            case 36, 76: key = .enter
            default: return event
            }

            let responder = keyWindow.firstResponder
            // 笔记富文本编辑器等 WKWebView 内不拦截按键，保留正常输入与光标移动
            if isWebContentResponder(responder) { return event }

            if let textView = responder as? NSTextView {
                // 正文编辑器、标题输入框等场景不抢占方向键与回车
                guard allowsTextInputNavigation else { return event }
                // 搜索框聚焦时：上下键与回车仍操作列表，左右键仅在光标到达边界时切换列表项
                switch key {
                case .left:
                    if textView.selectedRange().location > 0 { return event }
                case .right:
                    let range = textView.selectedRange()
                    let length = (textView.string as NSString).length
                    if range.location + range.length < length { return event }
                default:
                    break
                }
            }

            return handler(key) ? nil : event
        }
    }

    private func isWebContentResponder(_ responder: NSResponder?) -> Bool {
        var current = responder
        while let responder = current {
            if responder is WKWebView { return true }
            current = responder.nextResponder
        }
        return false
    }

    private func remove() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}

extension View {
    /// 为列表页提供方向键选择与回车打开，处理器返回 true 表示已消费该按键。
    /// `allowsTextInputNavigation` 为 true 时，搜索框内上下/回车仍可操作列表，左右键在光标边界时切换列表项。
    func keyboardNavigation(
        allowsTextInputNavigation: Bool = false,
        _ handler: @escaping (KeyboardNavigationKey) -> Bool
    ) -> some View {
        modifier(
            KeyboardNavigationModifier(
                allowsTextInputNavigation: allowsTextInputNavigation,
                handler: handler
            )
        )
    }
}
