import AppKit

/// 两套编辑器共享的命令 ID。底层可以不同，但工具栏、快捷键和语义必须一致。
enum HelloEditorCommand: String, CaseIterable, Hashable, Identifiable {
    case bold
    case italic
    case underline
    case through
    case code
    case justifyCenter
    case bulletedList
    case numberedList
    case todo
    case blockquote
    case divider

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bold: return "加粗"
        case .italic: return "倾斜"
        case .underline: return "下划线"
        case .through: return "删除线"
        case .code: return "行内代码"
        case .justifyCenter: return "居中对齐"
        case .bulletedList: return "项目列表"
        case .numberedList: return "编号列表"
        case .todo: return "待办列表"
        case .blockquote: return "引用"
        case .divider: return "分割线"
        }
    }

    var systemImage: String {
        switch self {
        case .bold: return "bold"
        case .italic: return "italic"
        case .underline: return "underline"
        case .through: return "strikethrough"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .justifyCenter: return "text.aligncenter"
        case .bulletedList: return "list.bullet"
        case .numberedList: return "list.number"
        case .todo: return "checklist"
        case .blockquote: return "text.quote"
        case .divider: return "minus"
        }
    }

    var shortcut: String? {
        switch self {
        case .bold: return "⌘B"
        case .italic: return "⌘I"
        case .underline: return "⌘U"
        case .through: return "⌘⇧X"
        default: return nil
        }
    }

    var accessibilityLabel: String {
        guard let shortcut else { return title }
        return "\(title)（\(shortcut)）"
    }
}

enum HelloEditorToolbarSpec {
    /// 小记与笔记工具栏的高频命令顺序保持一致。
    static let primary: [HelloEditorCommand] = [
        .bold, .italic, .underline, .through, .code,
        .justifyCenter, .bulletedList, .numberedList, .todo, .blockquote, .divider,
    ]
}

/// macOS 原生字体栈：英文优先 SF Pro，中文由系统回退到 PingFang SC，代码使用 SF Mono/Menlo。
enum HelloEditorTypography {
    static let bodyPointSize: CGFloat = 16
    static let bodyLineHeight: CGFloat = 28
    static let nativeParagraphLineSpacing: CGFloat = 10
    static let caretHeight: CGFloat = 18
    static let caretWidth: CGFloat = 2
    static let cssFontStack = "-apple-system, BlinkMacSystemFont, \"PingFang SC\", \"Helvetica Neue\", sans-serif"
    static let cssCodeFontStack = "ui-monospace, \"SFMono-Regular\", Menlo, monospace"

    static func bodyFont(size: CGFloat = bodyPointSize) -> NSFont {
        // NSFont.systemFont 在 macOS 上使用 SF Pro，并为中文自动选择 PingFang SC fallback。
        NSFont.systemFont(ofSize: size, weight: .regular)
    }

    static func codeFont(size: CGFloat, bold: Bool = false, italic: Bool = false) -> NSFont {
        let manager = NSFontManager.shared
        var font = NSFont(name: "SFMono-Regular", size: size)
            ?? NSFont(name: "Menlo", size: size)
            ?? NSFont.monospacedSystemFont(ofSize: size, weight: bold ? .bold : .regular)
        if bold { font = manager.convert(font, toHaveTrait: .boldFontMask) }
        if italic { font = manager.convert(font, toHaveTrait: .italicFontMask) }
        return font
    }
}

enum HelloEditorSaveState: String {
    case idle
    case typing
    case waiting
    case saving
    case saved
    case error
}

/// 同一个 wangEditor 页面按业务场景切换能力，避免小记和笔记维护两套编辑器实现。
enum HelloEditorDocumentMode: String {
    case note
    case log
}

@MainActor
protocol HelloEditorCommandSink: AnyObject {
    func execute(_ command: HelloEditorCommand)
    func focus()
}
