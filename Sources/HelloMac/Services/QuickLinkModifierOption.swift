import AppKit

/// 快捷链接只保留一种唤起模型：双击同一个修饰键，前台和后台共用同一套判定。
enum QuickLinkModifierOption: String, CaseIterable, Identifiable {
    case doubleOption = "double-option"
    case doubleCommand = "double-command"
    case doubleControl = "double-control"
    case doubleShift = "double-shift"

    static let `default` = Self.doubleOption

    var id: String { rawValue }

    var label: String {
        switch self {
        case .doubleOption: return "双击 Option（⌥）"
        case .doubleCommand: return "双击 Command（⌘）"
        case .doubleControl: return "双击 Control（⌃）"
        case .doubleShift: return "双击 Shift（⇧）"
        }
    }

    var flags: NSEvent.ModifierFlags {
        switch self {
        case .doubleOption: return .option
        case .doubleCommand: return .command
        case .doubleControl: return .control
        case .doubleShift: return .shift
        }
    }

    var keyCodes: Set<UInt16> {
        switch self {
        case .doubleOption: return [58, 61]
        case .doubleCommand: return [54, 55]
        case .doubleControl: return [59, 62]
        case .doubleShift: return [56, 60]
        }
    }

    static func normalizedRaw(_ raw: String?) -> String {
        guard let raw, let option = Self(rawValue: raw) else { return Self.default.rawValue }
        return option.rawValue
    }
}
