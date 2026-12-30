import AppKit
import SwiftUI

/// 统一管理可点击区域的手形光标，支持嵌套悬停计数避免光标闪烁或卡住
@MainActor
enum HelloPointerCursor {
    private static var hoverCount = 0

    static func update(isHovering: Bool) {
        if isHovering {
            hoverCount += 1
            if hoverCount == 1 {
                NSCursor.pointingHand.set()
            }
        } else {
            hoverCount = max(0, hoverCount - 1)
            if hoverCount == 0 {
                NSCursor.arrow.set()
            }
        }
    }
}

private struct HelloPointerCursorModifier: ViewModifier {
    @State private var isHovering = false

    func body(content: Content) -> some View {
        content
            .onHover { hovering in
                guard hovering != isHovering else { return }
                isHovering = hovering
                HelloPointerCursor.update(isHovering: hovering)
            }
            .onDisappear {
                guard isHovering else { return }
                isHovering = false
                HelloPointerCursor.update(isHovering: false)
            }
    }
}

extension View {
    /// 鼠标悬停在按钮、列表项、开关等操作区域时显示手形光标
    func helloPointer() -> some View {
        modifier(HelloPointerCursorModifier())
    }
}
