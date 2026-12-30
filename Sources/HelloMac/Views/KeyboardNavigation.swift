import AppKit
import SwiftUI

/// 方向键与回车键导航事件
enum KeyboardNavigationKey {
    case up
    case down
    case left
    case right
    case enter
}

private struct KeyboardNavigationModifier: ViewModifier {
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
            // 搜索框正在编辑时，左右键保留给光标移动；上下键与回车仍可操作列表
            if let responder = keyWindow.firstResponder, responder is NSTextView, key == .left || key == .right {
                return event
            }
            return handler(key) ? nil : event
        }
    }

    private func remove() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}

extension View {
    /// 为列表页提供方向键选择与回车打开，处理器返回 true 表示已消费该按键
    func keyboardNavigation(_ handler: @escaping (KeyboardNavigationKey) -> Bool) -> some View {
        modifier(KeyboardNavigationModifier(handler: handler))
    }
}
