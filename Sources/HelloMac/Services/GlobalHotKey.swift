import AppKit
import Carbon.HIToolbox
import Foundation

private var globalHotKeyCallback: (() -> Void)?
private var globalHotKeyHandlerRef: EventHandlerRef?

private func helloHotKeyEventHandler(_ nextHandler: EventHandlerCallRef?, _ event: EventRef?, _ userData: UnsafeMutableRawPointer?) -> OSStatus {
    guard let event else { return OSStatus(eventNotHandledErr) }
    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotKeyID
    )
    if status == noErr, hotKeyID.id == 1 {
        DispatchQueue.main.async {
            globalHotKeyCallback?()
        }
        return noErr
    }
    return OSStatus(eventNotHandledErr)
}

enum HotKeyOption: String, CaseIterable, Identifiable {
    case commandShiftK = "cmd+shift+k"
    case commandShiftL = "cmd+shift+l"
    case optionCommandK = "option+cmd+k"
    case controlOptionK = "control+option+k"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .commandShiftK: return "⌘⇧K"
        case .commandShiftL: return "⌘⇧L"
        case .optionCommandK: return "⌥⌘K"
        case .controlOptionK: return "⌃⌥K"
        }
    }

    var keyCode: UInt32 {
        switch self {
        case .commandShiftK, .optionCommandK, .controlOptionK: return UInt32(kVK_ANSI_K)
        case .commandShiftL: return UInt32(kVK_ANSI_L)
        }
    }

    var carbonModifiers: UInt32 {
        switch self {
        case .commandShiftK:
            return UInt32(cmdKey | shiftKey)
        case .commandShiftL:
            return UInt32(cmdKey | shiftKey)
        case .optionCommandK:
            return UInt32(optionKey | cmdKey)
        case .controlOptionK:
            return UInt32(controlKey | optionKey)
        }
    }

    static func option(for raw: String) -> HotKeyOption {
        HotKeyOption(rawValue: raw) ?? .commandShiftK
    }
}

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

/// 基于 Carbon RegisterEventHotKey 的全局快捷键，不需要辅助功能权限
final class GlobalHotKey {
    private var hotKeyRef: EventHotKeyRef?
    private var currentShortcut: String?

    init() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), helloHotKeyEventHandler, 1, &eventType, nil, &globalHotKeyHandlerRef)
    }

    deinit {
        unregister()
        if let globalHotKeyHandlerRef {
            RemoveEventHandler(globalHotKeyHandlerRef)
        }
    }

    @discardableResult
    func setShortcut(_ shortcut: String, handler: @escaping () -> Void) -> Bool {
        let previous = currentShortcut
        let previousHandler = globalHotKeyCallback
        unregister()
        globalHotKeyCallback = handler
        let option = HotKeyOption.option(for: shortcut)
        if register(option) {
            currentShortcut = shortcut
            return true
        }
        // 注册失败时恢复之前的绑定
        if let previous {
            globalHotKeyCallback = previousHandler
            if register(HotKeyOption.option(for: previous)) {
                currentShortcut = previous
            } else {
                currentShortcut = nil
                globalHotKeyCallback = nil
            }
        } else {
            globalHotKeyCallback = nil
        }
        return false
    }

    private func register(_ option: HotKeyOption) -> Bool {
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x48454C4F), id: 1) // 'HELO'
        let status = RegisterEventHotKey(
            option.keyCode,
            option.carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        guard status == noErr, let ref else { return false }
        hotKeyRef = ref
        return true
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
    }
}
