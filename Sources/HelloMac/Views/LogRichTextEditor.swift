import AppKit
import SwiftUI

/// 工作日志轻量富文本样式与排版常量
enum LogRichTextStyle {
    static let fontSize: CGFloat = 15.5
    static let headingSize: CGFloat = 22
    static let lineSpacing: CGFloat = 7
    static let textInset = NSSize(width: 28, height: 22)

    static func baseFont() -> NSFont {
        NSFont.systemFont(ofSize: fontSize)
    }

    static func headingFont() -> NSFont {
        NSFont.systemFont(ofSize: headingSize, weight: .bold)
    }

    static func paragraphStyle() -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        return style
    }

    static func baseAttributes() -> [NSAttributedString.Key: Any] {
        [
            .font: baseFont(),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraphStyle(),
        ]
    }

    /// HTML 导入后统一字体与颜色，适配浅色/深色外观并保留加粗、斜体、下划线等格式
    static func normalize(_ attributed: NSAttributedString) -> NSMutableAttributedString {
        let result = NSMutableAttributedString(attributedString: attributed)
        let full = NSRange(location: 0, length: result.length)
        guard full.length > 0 else { return result }
        let manager = NSFontManager.shared
        result.beginEditing()
        result.enumerateAttributes(in: full, options: []) { attrs, range, _ in
            let sourceFont = attrs[.font] as? NSFont
            let size = max(fontSize, sourceFont?.pointSize ?? fontSize)
            var font = NSFont.systemFont(ofSize: size)
            if let sourceFont {
                let traits = manager.traits(of: sourceFont)
                if traits.contains(.boldFontMask) {
                    font = manager.convert(font, toHaveTrait: .boldFontMask)
                }
                if traits.contains(.italicFontMask) {
                    font = manager.convert(font, toHaveTrait: .italicFontMask)
                }
            }
            var newAttrs = attrs
            newAttrs[.font] = font
            newAttrs[.foregroundColor] = NSColor.labelColor
            newAttrs[.paragraphStyle] = paragraphStyle()
            result.setAttributes(newAttrs, range: range)
        }
        result.endEditing()
        return result
    }
}

/// 工作日志轻量富文本控制器：由工具栏调用，操作当前选区或后续输入格式
@MainActor
final class LogRichTextController {
    var textView: NSTextView?

    func focus() {
        guard let textView else { return }
        textView.window?.makeFirstResponder(textView)
    }

    /// 读取当前正文与富文本 HTML；纯文本无格式时 html 返回空，保持旧日志轻量存储
    func snapshot() -> (plain: String, html: String) {
        guard let textView, let storage = textView.textStorage else { return ("", "") }
        let plain = textView.string
        guard !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return ("", "") }
        guard hasFormatting(storage) else { return (plain, "") }
        let full = NSRange(location: 0, length: storage.length)
        guard let data = try? storage.data(from: full, documentAttributes: [.documentType: NSAttributedString.DocumentType.html]),
              let html = String(data: data, encoding: .utf8) else {
            return (plain, "")
        }
        return (plain, html)
    }

    private func hasFormatting(_ storage: NSTextStorage) -> Bool {
        let full = NSRange(location: 0, length: storage.length)
        var formatted = false
        storage.enumerateAttributes(in: full, options: [.longestEffectiveRangeNotRequired]) { attrs, _, stop in
            if let font = attrs[.font] as? NSFont {
                let traits = NSFontManager.shared.traits(of: font)
                if font.pointSize > LogRichTextStyle.fontSize + 1 || traits.contains(.boldFontMask) || traits.contains(.italicFontMask) {
                    formatted = true
                    stop.pointee = true
                    return
                }
            }
            if let underline = attrs[.underlineStyle] as? Int, underline != 0 {
                formatted = true
                stop.pointee = true
            }
        }
        return formatted
    }

    func toggleBold() {
        toggleFontTrait(.boldFontMask)
    }

    func toggleItalic() {
        toggleFontTrait(.italicFontMask)
    }

    private func toggleFontTrait(_ trait: NSFontTraitMask) {
        guard let textView, let storage = textView.textStorage else { return }
        let manager = NSFontManager.shared
        let range = textView.selectedRange()
        if range.length == 0 {
            var attrs = textView.typingAttributes
            let font = (attrs[.font] as? NSFont) ?? LogRichTextStyle.baseFont()
            let shouldRemove = manager.traits(of: font).contains(trait)
            attrs[.font] = shouldRemove ? manager.convert(font, toNotHaveTrait: trait) : manager.convert(font, toHaveTrait: trait)
            attrs[.foregroundColor] = NSColor.labelColor
            textView.typingAttributes = attrs
            return
        }
        guard tvCanChange(textView, range: range) else { return }
        let startFont = (storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont) ?? LogRichTextStyle.baseFont()
        let shouldRemove = manager.traits(of: startFont).contains(trait)
        storage.beginEditing()
        storage.enumerateAttributes(in: range, options: []) { attrs, subRange, _ in
            let current = (attrs[.font] as? NSFont) ?? LogRichTextStyle.baseFont()
            let next = shouldRemove ? manager.convert(current, toNotHaveTrait: trait) : manager.convert(current, toHaveTrait: trait)
            storage.addAttribute(.font, value: next, range: subRange)
            storage.addAttribute(.foregroundColor, value: NSColor.labelColor, range: subRange)
        }
        storage.endEditing()
        textView.didChangeText()
    }

    func toggleUnderline() {
        guard let textView, let storage = textView.textStorage else { return }
        let range = textView.selectedRange()
        if range.length == 0 {
            var attrs = textView.typingAttributes
            let current = (attrs[.underlineStyle] as? Int) ?? 0
            if current != 0 {
                attrs.removeValue(forKey: .underlineStyle)
            } else {
                attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
            }
            textView.typingAttributes = attrs
            return
        }
        guard tvCanChange(textView, range: range) else { return }
        let current = (storage.attribute(.underlineStyle, at: range.location, effectiveRange: nil) as? Int) ?? 0
        storage.beginEditing()
        if current != 0 {
            storage.removeAttribute(.underlineStyle, range: range)
        } else {
            storage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range)
        }
        storage.endEditing()
        textView.didChangeText()
    }

    /// 切换标题字号：当前段落/选区在标题大小与正文字号之间切换
    func toggleHeading() {
        guard let textView, let storage = textView.textStorage else { return }
        let paragraphRange = currentParagraphRange(textView)
        guard paragraphRange.length > 0, tvCanChange(textView, range: paragraphRange) else { return }
        let font = (storage.attribute(.font, at: paragraphRange.location, effectiveRange: nil) as? NSFont) ?? LogRichTextStyle.baseFont()
        let isHeading = font.pointSize >= LogRichTextStyle.headingSize - 1
        let manager = NSFontManager.shared
        storage.beginEditing()
        storage.enumerateAttributes(in: paragraphRange, options: []) { attrs, subRange, _ in
            let current = (attrs[.font] as? NSFont) ?? LogRichTextStyle.baseFont()
            let traits = manager.traits(of: current)
            var next: NSFont
            if isHeading {
                next = LogRichTextStyle.baseFont()
                if traits.contains(.italicFontMask) {
                    next = manager.convert(next, toHaveTrait: .italicFontMask)
                }
            } else {
                next = LogRichTextStyle.headingFont()
                if traits.contains(.italicFontMask) {
                    next = manager.convert(next, toHaveTrait: .italicFontMask)
                }
            }
            storage.addAttribute(.font, value: next, range: subRange)
            storage.addAttribute(.foregroundColor, value: NSColor.labelColor, range: subRange)
        }
        storage.endEditing()
        textView.didChangeText()
    }

    func toggleBulletList() {
        toggleList(numbered: false)
    }

    func toggleNumberedList() {
        toggleList(numbered: true)
    }

    private func toggleList(numbered: Bool) {
        guard let textView, let storage = textView.textStorage else { return }
        let nsString = textView.string as NSString
        guard nsString.length > 0 else { return }
        let selected = textView.selectedRange()
        let safeLocation = min(selected.location, max(0, nsString.length - 1))
        let probeRange = selected.length == 0
            ? NSRange(location: safeLocation, length: 0)
            : NSRange(location: min(selected.location, nsString.length), length: min(selected.length, nsString.length - min(selected.location, nsString.length)))
        let lineRange = nsString.lineRange(for: probeRange)
        let rawText = nsString.substring(with: lineRange)
        let hasTrailingNewline = rawText.hasSuffix("\n")
        let contentLength = lineRange.length - (hasTrailingNewline ? 1 : 0)
        let contentText = (rawText as NSString).substring(to: max(0, contentLength))
        let lines = contentText.components(separatedBy: "\n")
        guard lines.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { return }
        let prefixPattern = numbered ? #"^\s*\d+\.\s+"# : #"^\s*•\s+"#
        let nonEmpty = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let allHavePrefix = nonEmpty.allSatisfy { $0.range(of: prefixPattern, options: .regularExpression) != nil }
        var output: [String] = []
        var counter = 1
        for line in lines {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                output.append(line)
                continue
            }
            let stripped = stripListPrefix(line)
            if allHavePrefix {
                output.append(stripped)
            } else if numbered {
                output.append("\(counter). \(stripped)")
                counter += 1
            } else {
                output.append("• \(stripped)")
            }
        }
        let replacement = output.joined(separator: "\n")
        let replaceRange = NSRange(location: lineRange.location, length: contentLength)
        guard textView.shouldChangeText(in: replaceRange, replacementString: replacement) else { return }
        storage.replaceCharacters(in: replaceRange, with: replacement)
        textView.didChangeText()
        let caret = replaceRange.location + (replacement as NSString).length
        textView.setSelectedRange(NSRange(location: caret, length: 0))
    }

    private func stripListPrefix(_ line: String) -> String {
        if let range = line.range(of: #"^\s*(•|\d+\.)\s+"#, options: .regularExpression) {
            return String(line[range.upperBound...])
        }
        return line
    }

    private func currentParagraphRange(_ textView: NSTextView) -> NSRange {
        let nsString = textView.string as NSString
        guard nsString.length > 0 else { return NSRange(location: 0, length: 0) }
        let selected = textView.selectedRange()
        let location = min(selected.location, nsString.length)
        if selected.length == 0 {
            if location == nsString.length {
                let lastLine = nsString.lineRange(for: NSRange(location: nsString.length - 1, length: 0))
                return lastLine
            }
            return nsString.lineRange(for: NSRange(location: location, length: 0))
        }
        let end = min(selected.location + selected.length, nsString.length)
        let usableEnd = end > selected.location ? end - 1 : selected.location
        return nsString.lineRange(for: NSRange(location: min(selected.location, nsString.length - 1), length: max(0, usableEnd - selected.location)))
    }

    private func tvCanChange(_ textView: NSTextView, range: NSRange) -> Bool {
        guard textView.shouldChangeText(in: range, replacementString: nil) else { return false }
        return true
    }
}

/// 轻量富文本日志编辑器（NSTextView），支持加粗、斜体、下划线、标题、列表
struct LogRichTextEditor: NSViewRepresentable {
    let initialHTML: String
    let initialPlain: String
    let loadToken: Int
    let isEditable: Bool
    let controller: LogRichTextController
    let onTextChange: (String) -> Void
    let onFocusChange: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder

        let textView = NSTextView()
        textView.drawsBackground = false
        textView.isEditable = isEditable
        textView.isSelectable = true
        textView.isRichText = true
        textView.importsGraphics = false
        textView.usesFontPanel = false
        textView.allowsUndo = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainerInset = LogRichTextStyle.textInset
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 5
        textView.font = LogRichTextStyle.baseFont()
        textView.textColor = .labelColor
        textView.defaultParagraphStyle = LogRichTextStyle.paragraphStyle()
        textView.typingAttributes = LogRichTextStyle.baseAttributes()
        textView.delegate = context.coordinator
        scroll.documentView = textView

        context.coordinator.controller = controller
        context.coordinator.onTextChange = onTextChange
        context.coordinator.onFocusChange = onFocusChange
        controller.textView = textView
        return scroll
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        context.coordinator.controller = controller
        context.coordinator.onTextChange = onTextChange
        context.coordinator.onFocusChange = onFocusChange
        guard let textView = nsView.documentView as? NSTextView else { return }
        textView.isEditable = isEditable
        if context.coordinator.loadedToken != loadToken {
            context.coordinator.loadedToken = loadToken
            context.coordinator.load(textView: textView, html: initialHTML, plain: initialPlain)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        weak var controller: LogRichTextController?
        var onTextChange: ((String) -> Void)?
        var onFocusChange: ((Bool) -> Void)?
        var loadedToken = -1
        private var isLoading = false

        func load(textView: NSTextView, html: String, plain: String) {
            isLoading = true
            defer { isLoading = false }
            if !html.isEmpty, let data = html.data(using: .utf8),
               let imported = try? NSAttributedString(
                data: data,
                options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue],
                documentAttributes: nil
               ) {
                let normalized = LogRichTextStyle.normalize(imported)
                textView.textStorage?.setAttributedString(normalized)
            } else {
                let attributes = LogRichTextStyle.baseAttributes()
                textView.textStorage?.setAttributedString(NSAttributedString(string: plain, attributes: attributes))
            }
            textView.typingAttributes = LogRichTextStyle.baseAttributes()
            textView.undoManager?.removeAllActions()
            let end = (textView.string as NSString).length
            textView.setSelectedRange(NSRange(location: end, length: 0))
        }

        func textDidChange(_ notification: Notification) {
            guard !isLoading, let textView = notification.object as? NSTextView else { return }
            onTextChange?(textView.string)
        }

        func textDidBeginEditing(_ notification: Notification) {
            onFocusChange?(true)
        }

        func textDidEndEditing(_ notification: Notification) {
            onFocusChange?(false)
        }
    }
}

/// 工作日志保存上下文：让切换页面、隐藏应用或退出时的后台 flush 都能取到当前编辑器内容
@MainActor
final class LogSaveFlushBox {
    weak var model: AppModel?
    var controller: LogRichTextController?
    var date = ""
    var revision = 0
    var isDirty = false

    func flush() async -> Bool {
        guard isDirty, let model, let controller, !date.isEmpty, controller.textView != nil else { return true }
        let snapshot = controller.snapshot()
        do {
            let saved = try await model.saveLog(
                date: date,
                content: snapshot.plain,
                html: snapshot.html,
                expectedRevision: revision
            )
            revision = saved.revision
            isDirty = false
            return true
        } catch {
            return false
        }
    }
}
