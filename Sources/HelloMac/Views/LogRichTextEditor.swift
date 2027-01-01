import AppKit
import SwiftUI

/// 工作日志轻量富文本样式与排版常量
enum LogRichTextStyle {
    /// 与工作笔记正文一致：16pt 字号、约 1.75 倍行高（18 + 10 = 28）
    static let fontSize: CGFloat = 16
    static let lineSpacing: CGFloat = 10
    static let textInset = NSSize(width: 28, height: 22)

    static func baseFont() -> NSFont {
        NSFont.systemFont(ofSize: fontSize)
    }

    static func monoFont(size: CGFloat, bold: Bool = false, italic: Bool = false) -> NSFont {
        let manager = NSFontManager.shared
        var font = NSFont(name: "Menlo", size: size) ?? NSFont.monospacedSystemFont(ofSize: size, weight: bold ? .bold : .regular)
        if bold { font = manager.convert(font, toHaveTrait: .boldFontMask) }
        if italic { font = manager.convert(font, toHaveTrait: .italicFontMask) }
        return font
    }

    static func paragraphStyle(alignment: NSTextAlignment = .natural, spacing: CGFloat? = nil) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = spacing ?? lineSpacing
        style.alignment = alignment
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
            let sourceParagraph = attrs[.paragraphStyle] as? NSParagraphStyle
            let size = sourceFont?.pointSize ?? fontSize
            let traits = sourceFont.map { manager.traits(of: $0) } ?? []
            let isBold = traits.contains(.boldFontMask)
            let isItalic = traits.contains(.italicFontMask)
            let isMono = sourceFont?.fontDescriptor.symbolicTraits.contains(.monoSpace) ?? false
            let font: NSFont
            if isMono {
                font = monoFont(size: size, bold: isBold, italic: isItalic)
            } else {
                var system = NSFont.systemFont(ofSize: size)
                if isBold { system = manager.convert(system, toHaveTrait: .boldFontMask) }
                if isItalic { system = manager.convert(system, toHaveTrait: .italicFontMask) }
                font = system
            }
            var newAttrs = attrs
            newAttrs[.font] = font
            newAttrs[.foregroundColor] = NSColor.labelColor
            newAttrs[.paragraphStyle] = paragraphStyle(alignment: sourceParagraph?.alignment ?? .natural)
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

    func find(query: String, direction: Int = 1, restart: Bool = false) -> FindReplaceResult {
        let matches = matchRanges(for: query)
        guard !matches.isEmpty else { return .empty }

        let selected = textView?.selectedRange() ?? NSRange(location: 0, length: 0)
        let startIndex: Int
        if restart {
            startIndex = direction < 0 ? matches.count - 1 : 0
        } else if direction < 0 {
            startIndex = matches.lastIndex { $0.location < selected.location } ?? matches.count - 1
        } else {
            let nextLocation = selected.location + max(selected.length, 1)
            startIndex = matches.firstIndex { $0.location >= nextLocation } ?? 0
        }
        let index = max(0, min(matches.count - 1, startIndex))
        selectMatch(matches[index])
        return FindReplaceResult(index: index + 1, count: matches.count, replaced: 0)
    }

    @discardableResult
    func replaceCurrent(query: String, replacement: String) -> Bool {
        guard !query.isEmpty, let textView, let storage = textView.textStorage else { return false }
        let selected = textView.selectedRange()
        let selectedText = (textView.string as NSString).substring(with: selected)
        let range: NSRange
        if selected.length > 0 && selectedText.compare(query, options: .caseInsensitive) == .orderedSame {
            range = selected
        } else {
            let result = find(query: query, direction: 1, restart: false)
            guard result.count > 0 else { return false }
            range = textView.selectedRange()
        }
        guard range.length > 0 else { return false }
        let attributes: [NSAttributedString.Key: Any]
        if range.location < storage.length {
            attributes = storage.attributes(at: range.location, effectiveRange: nil)
        } else {
            attributes = textView.typingAttributes
        }
        guard textView.shouldChangeText(in: range, replacementString: replacement) else { return false }
        storage.replaceCharacters(in: range, with: NSAttributedString(string: replacement, attributes: attributes))
        textView.didChangeText()
        textView.setSelectedRange(NSRange(location: range.location + (replacement as NSString).length, length: 0))
        (textView as? LogTextView)?.refreshEmptyParagraphSpacing()
        return true
    }

    func replaceAll(query: String, replacement: String) -> Int {
        guard !query.isEmpty, let textView, let storage = textView.textStorage else { return 0 }
        let matches = matchRanges(for: query)
        guard !matches.isEmpty else { return 0 }
        let originalSelection = textView.selectedRange()
        textView.undoManager?.beginUndoGrouping()
        var replaced = 0
        for range in matches.reversed() {
            guard range.location + range.length <= storage.length else { continue }
            let attributes = storage.attributes(at: range.location, effectiveRange: nil)
            guard textView.shouldChangeText(in: range, replacementString: replacement) else { continue }
            storage.replaceCharacters(in: range, with: NSAttributedString(string: replacement, attributes: attributes))
            textView.didChangeText()
            replaced += 1
        }
        textView.undoManager?.endUndoGrouping()
        let caret = min(originalSelection.location, (textView.string as NSString).length)
        textView.setSelectedRange(NSRange(location: caret, length: 0))
        (textView as? LogTextView)?.refreshEmptyParagraphSpacing()
        return replaced
    }

    private func matchRanges(for query: String) -> [NSRange] {
        guard let textView, !query.isEmpty else { return [] }
        let source = textView.string as NSString
        var result: [NSRange] = []
        var location = 0
        while location < source.length {
            let searchRange = NSRange(location: location, length: source.length - location)
            let match = source.range(of: query, options: [.caseInsensitive], range: searchRange)
            guard match.location != NSNotFound else { break }
            result.append(match)
            location = max(match.location + max(match.length, 1), location + 1)
        }
        return result
    }

    private func selectMatch(_ range: NSRange) {
        guard let textView else { return }
        textView.setSelectedRange(range)
        textView.scrollRangeToVisible(range)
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
                if abs(font.pointSize - LogRichTextStyle.fontSize) > 0.5
                    || traits.contains(.boldFontMask)
                    || traits.contains(.italicFontMask)
                    || font.fontDescriptor.symbolicTraits.contains(.monoSpace) {
                    formatted = true
                    stop.pointee = true
                    return
                }
            }
            if let underline = attrs[.underlineStyle] as? Int, underline != 0 {
                formatted = true
                stop.pointee = true
                return
            }
            if let strike = attrs[.strikethroughStyle] as? Int, strike != 0 {
                formatted = true
                stop.pointee = true
                return
            }
            if let paragraph = attrs[.paragraphStyle] as? NSParagraphStyle,
               paragraph.alignment == .center || paragraph.alignment == .right || paragraph.alignment == .justified {
                formatted = true
                stop.pointee = true
            }
        }
        return formatted
    }

    func toggleBold() {
        toggleFontTrait(.boldFontMask)
    }

    /// 设置当前选区或后续输入的字号，保留加粗、斜体和等宽字体属性。
    func setFontSize(_ size: CGFloat) {
        guard size >= 10, size <= 72, let textView, let storage = textView.textStorage else { return }
        let range = textView.selectedRange()
        if range.length == 0 {
            var attrs = textView.typingAttributes
            let font = (attrs[.font] as? NSFont) ?? LogRichTextStyle.baseFont()
            attrs[.font] = resizedFont(font, to: size)
            attrs[.foregroundColor] = NSColor.labelColor
            textView.typingAttributes = attrs
            return
        }
        guard tvCanChange(textView, range: range) else { return }
        storage.beginEditing()
        storage.enumerateAttributes(in: range, options: []) { attrs, subRange, _ in
            let font = (attrs[.font] as? NSFont) ?? LogRichTextStyle.baseFont()
            storage.addAttribute(.font, value: resizedFont(font, to: size), range: subRange)
            storage.addAttribute(.foregroundColor, value: NSColor.labelColor, range: subRange)
        }
        storage.endEditing()
        textView.didChangeText()
    }

    private func resizedFont(_ font: NSFont, to size: CGFloat) -> NSFont {
        let manager = NSFontManager.shared
        let traits = manager.traits(of: font)
        let isBold = traits.contains(.boldFontMask)
        let isItalic = traits.contains(.italicFontMask)
        let isMono = font.fontDescriptor.symbolicTraits.contains(.monoSpace)
        if isMono {
            return LogRichTextStyle.monoFont(size: size, bold: isBold, italic: isItalic)
        }
        var result = NSFont.systemFont(ofSize: size)
        if isBold { result = manager.convert(result, toHaveTrait: .boldFontMask) }
        if isItalic { result = manager.convert(result, toHaveTrait: .italicFontMask) }
        return result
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

    func toggleStrikethrough() {
        toggleDecoration(.strikethroughStyle)
    }

    private func toggleDecoration(_ key: NSAttributedString.Key) {
        guard let textView, let storage = textView.textStorage else { return }
        let range = textView.selectedRange()
        if range.length == 0 {
            var attrs = textView.typingAttributes
            let current = (attrs[key] as? Int) ?? 0
            if current != 0 {
                attrs.removeValue(forKey: key)
            } else {
                attrs[key] = NSUnderlineStyle.single.rawValue
            }
            textView.typingAttributes = attrs
            return
        }
        guard tvCanChange(textView, range: range) else { return }
        let current = (storage.attribute(key, at: range.location, effectiveRange: nil) as? Int) ?? 0
        storage.beginEditing()
        if current != 0 {
            storage.removeAttribute(key, range: range)
        } else {
            storage.addAttribute(key, value: NSUnderlineStyle.single.rawValue, range: range)
        }
        storage.endEditing()
        textView.didChangeText()
    }

    /// 切换行内代码（等宽字体）
    func toggleInlineCode() {
        guard let textView, let storage = textView.textStorage else { return }
        let range = textView.selectedRange()
        if range.length == 0 {
            var attrs = textView.typingAttributes
            let font = (attrs[.font] as? NSFont) ?? LogRichTextStyle.baseFont()
            attrs[.font] = convertedCodeFont(font, toMonospace: !font.fontDescriptor.symbolicTraits.contains(.monoSpace))
            attrs[.foregroundColor] = NSColor.labelColor
            textView.typingAttributes = attrs
            return
        }
        guard tvCanChange(textView, range: range) else { return }
        let startFont = (storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont) ?? LogRichTextStyle.baseFont()
        let targetMono = !startFont.fontDescriptor.symbolicTraits.contains(.monoSpace)
        storage.beginEditing()
        storage.enumerateAttributes(in: range, options: []) { attrs, subRange, _ in
            let current = (attrs[.font] as? NSFont) ?? LogRichTextStyle.baseFont()
            storage.addAttribute(.font, value: convertedCodeFont(current, toMonospace: targetMono), range: subRange)
            storage.addAttribute(.foregroundColor, value: NSColor.labelColor, range: subRange)
        }
        storage.endEditing()
        textView.didChangeText()
    }

    private func convertedCodeFont(_ font: NSFont, toMonospace: Bool) -> NSFont {
        let manager = NSFontManager.shared
        let traits = manager.traits(of: font)
        let isBold = traits.contains(.boldFontMask)
        let isItalic = traits.contains(.italicFontMask)
        let size = max(LogRichTextStyle.fontSize, font.pointSize)
        if toMonospace {
            return LogRichTextStyle.monoFont(size: LogRichTextStyle.fontSize, bold: isBold, italic: isItalic)
        }
        var next = NSFont.systemFont(ofSize: size)
        if isBold { next = manager.convert(next, toHaveTrait: .boldFontMask) }
        if isItalic { next = manager.convert(next, toHaveTrait: .italicFontMask) }
        return next
    }

    /// 设置当前段落/选区对齐方式
    func setAlignment(_ alignment: NSTextAlignment) {
        guard let textView, let storage = textView.textStorage else { return }
        let nsString = textView.string as NSString
        guard nsString.length > 0 else { return }
        let selected = textView.selectedRange()
        let range = selected.length == 0 ? currentParagraphRange(textView) : nsString.lineRange(for: selected)
        guard range.length > 0, tvCanChange(textView, range: range) else { return }
        let style = LogRichTextStyle.paragraphStyle(alignment: alignment)
        storage.beginEditing()
        storage.addAttribute(.paragraphStyle, value: style, range: range)
        storage.endEditing()
        var typing = textView.typingAttributes
        typing[.paragraphStyle] = style
        textView.typingAttributes = typing
        textView.didChangeText()
    }

    func toggleBulletList() {
        togglePrefix(.bullet)
    }

    func toggleNumberedList() {
        togglePrefix(.numbered)
    }

    func toggleTaskList() {
        togglePrefix(.task)
    }

    func toggleQuote() {
        togglePrefix(.quote)
    }

    /// 在当前光标处插入分割线
    func insertDivider() {
        guard let textView, let storage = textView.textStorage else { return }
        let selected = textView.selectedRange()
        let nsString = textView.string as NSString
        let needsLeadingNewline = selected.location > 0 && !nsString.substring(to: selected.location).hasSuffix("\n")
        let insertion = (needsLeadingNewline ? "\n" : "") + "──────────────\n"
        guard textView.shouldChangeText(in: selected, replacementString: insertion) else { return }
        storage.replaceCharacters(in: selected, with: insertion)
        textView.didChangeText()
        let caret = selected.location + (insertion as NSString).length
        textView.setSelectedRange(NSRange(location: caret, length: 0))
    }

    private enum PrefixKind {
        case bullet, numbered, task, quote
    }

    private func togglePrefix(_ kind: PrefixKind) {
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
        let prefixPattern: String
        switch kind {
        case .bullet: prefixPattern = #"^\s*•\s+"#
        case .numbered: prefixPattern = #"^\s*\d+\.\s+"#
        case .task: prefixPattern = #"^\s*[☐☑]\s+"#
        case .quote: prefixPattern = #"^\s*│\s+"#
        }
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
            } else {
                switch kind {
                case .bullet:
                    output.append("• \(stripped)")
                case .numbered:
                    output.append("\(counter). \(stripped)")
                    counter += 1
                case .task:
                    output.append("☐ \(stripped)")
                case .quote:
                    output.append("│ \(stripped)")
                }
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
        if let range = line.range(of: #"^\s*(•|☐|☑|│|\d+\.)\s+"#, options: .regularExpression) {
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

/// 日志专用 NSTextView：回车时自动延续项目/编号/待办/引用列表
final class LogTextView: NSTextView {
    var onFocusChange: ((Bool) -> Void)?

    /// 与工作笔记一致：18pt 高、2pt 宽（2x 截图为 36px × 4px），空日志和输入后尺寸一致。
    /// 直接绘制，避免系统的插入点绘制把高度撑回行高（28pt）。
    override func drawInsertionPoint(in rect: NSRect, color: NSColor, turnedOn flag: Bool) {
        guard flag else { return }
        NSColor.labelColor.setFill()
        NSBezierPath(rect: caretRect(for: rect)).fill()
    }

    private func caretRect(for rect: NSRect) -> NSRect {
        let height: CGFloat = 18
        let width: CGFloat = 2
        let y = rect.midY - height / 2
        return NSRect(x: rect.minX, y: y, width: width, height: height)
    }

    /// 空文档或空段落时，系统插入点会直接按段落行高绘制而绕过自定义绘制；
    /// 因此空段落使用 0 行距（18pt 行高），输入文字后恢复 1.75 倍行距。
    private func applyCaretTypingStyle(isEmptyParagraph: Bool) {
        let currentAlignment = (typingAttributes[.paragraphStyle] as? NSParagraphStyle)?.alignment ?? .natural
        let spacing: CGFloat = isEmptyParagraph ? 0 : LogRichTextStyle.lineSpacing
        let style = LogRichTextStyle.paragraphStyle(alignment: isEmptyParagraph ? .natural : currentAlignment, spacing: spacing)
        defaultParagraphStyle = LogRichTextStyle.paragraphStyle(spacing: spacing)
        var attrs = typingAttributes
        if attrs[.font] == nil { attrs[.font] = LogRichTextStyle.baseFont() }
        if attrs[.foregroundColor] == nil { attrs[.foregroundColor] = NSColor.labelColor }
        attrs[.paragraphStyle] = style
        typingAttributes = attrs
    }

    private func isCaretParagraphEmpty(_ nsString: NSString) -> Bool {
        if nsString.length == 0 { return true }
        let location = min(max(selectedRange().location, 0), nsString.length)
        if location == nsString.length, nsString.character(at: nsString.length - 1) == 10 {
            return true
        }
        let probe = min(location, nsString.length - 1)
        let lineRange = nsString.lineRange(for: NSRange(location: probe, length: 0))
        let hasNewline = lineRange.length > 0 && nsString.character(at: NSMaxRange(lineRange) - 1) == 10
        let contentLength = lineRange.length - (hasNewline ? 1 : 0)
        let content = nsString.substring(with: NSRange(location: lineRange.location, length: contentLength))
        return content.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// 移动光标时更新当前空段落样式，避免回车到新空行或末尾空行时插入点变大。
    func refreshCaretParagraphStyle() {
        let nsString = string as NSString
        applyCaretTypingStyle(isEmptyParagraph: isCaretParagraphEmpty(nsString))
    }

    func refreshEmptyParagraphSpacing() {
        let nsString = string as NSString
        applyCaretTypingStyle(isEmptyParagraph: isCaretParagraphEmpty(nsString))
        guard let storage = textStorage, storage.length > 0 else { return }
        var fixes: [(NSRange, NSTextAlignment, CGFloat)] = []
        var cursor = 0
        while cursor < storage.length {
            let lineRange = nsString.lineRange(for: NSRange(location: cursor, length: 0))
            let hasNewline = lineRange.length > 0 && nsString.character(at: NSMaxRange(lineRange) - 1) == 10
            let contentLength = lineRange.length - (hasNewline ? 1 : 0)
            let content = nsString.substring(with: NSRange(location: lineRange.location, length: contentLength))
            let desiredSpacing: CGFloat = content.trimmingCharacters(in: .whitespaces).isEmpty
                ? 0
                : LogRichTextStyle.lineSpacing
            let current = storage.attribute(.paragraphStyle, at: lineRange.location, effectiveRange: nil) as? NSParagraphStyle
            if current?.lineSpacing ?? 0 != desiredSpacing {
                fixes.append((lineRange, current?.alignment ?? .natural, desiredSpacing))
            }
            let next = NSMaxRange(lineRange)
            if next <= cursor { break }
            cursor = next
        }
        for (range, alignment, spacing) in fixes {
            storage.addAttribute(
                .paragraphStyle,
                value: LogRichTextStyle.paragraphStyle(alignment: alignment, spacing: spacing),
                range: range
            )
        }
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { onFocusChange?(true) }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { onFocusChange?(false) }
        return ok
    }

    override func insertNewline(_ sender: Any?) {
        guard selectedRange().length == 0, let storage = textStorage else {
            super.insertNewline(sender)
            return
        }
        let caret = selectedRange().location
        let nsString = string as NSString
        let safeCaret = min(caret, nsString.length)
        var lineStart = safeCaret
        while lineStart > 0 {
            let ch = nsString.character(at: lineStart - 1)
            if ch == 10 { break }
            lineStart -= 1
        }
        let lineText = nsString.substring(with: NSRange(location: lineStart, length: safeCaret - lineStart))
        let patterns: [(String, ListContinuation)] = [
            (#"^(\s*)(\d+)\.\s+(.*)$"#, .numbered),
            (#"^(\s*)•\s+(.*)$"#, .bullet),
            (#"^(\s*)[☐☑]\s+(.*)$"#, .task),
            (#"^(\s*)│\s+(.*)$"#, .quote),
        ]
        for (pattern, kind) in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: lineText, range: NSRange(location: 0, length: (lineText as NSString).length)) else {
                continue
            }
            let nsLine = lineText as NSString
            let indent = nsLine.substring(with: match.range(at: 1))
            let contentRange: NSRange
            let nextMarker: String
            switch kind {
            case .numbered:
                let number = Int(nsLine.substring(with: match.range(at: 2))) ?? 1
                contentRange = match.range(at: 3)
                nextMarker = "\(number + 1). "
            case .bullet:
                contentRange = match.range(at: 2)
                nextMarker = "• "
            case .task:
                contentRange = match.range(at: 2)
                nextMarker = "☐ "
            case .quote:
                contentRange = match.range(at: 2)
                nextMarker = "│ "
            }
            let content = nsLine.substring(with: contentRange).trimmingCharacters(in: .whitespaces)
            if content.isEmpty {
                // 空列表项再次回车：退出列表，去掉当前行前缀
                let removeRange = NSRange(location: lineStart, length: safeCaret - lineStart)
                guard shouldChangeText(in: removeRange, replacementString: "") else { return }
                storage.replaceCharacters(in: removeRange, with: "")
                didChangeText()
                setSelectedRange(NSRange(location: lineStart, length: 0))
                typingAttributes = LogRichTextStyle.baseAttributes()
                refreshEmptyParagraphSpacing()
                return
            }
            var attrs = LogRichTextStyle.baseAttributes()
            if lineStart < storage.length,
               let paragraph = storage.attribute(.paragraphStyle, at: lineStart, effectiveRange: nil) as? NSParagraphStyle {
                attrs[.paragraphStyle] = LogRichTextStyle.paragraphStyle(alignment: paragraph.alignment)
            }
            let insertion = NSAttributedString(string: "\n\(indent)\(nextMarker)", attributes: attrs)
            let replaceRange = NSRange(location: safeCaret, length: 0)
            guard shouldChangeText(in: replaceRange, replacementString: insertion.string) else {
                super.insertNewline(sender)
                return
            }
            storage.replaceCharacters(in: replaceRange, with: insertion)
            didChangeText()
            let newCaret = safeCaret + (insertion.string as NSString).length
            setSelectedRange(NSRange(location: newCaret, length: 0))
            typingAttributes = attrs
            refreshEmptyParagraphSpacing()
            return
        }
        super.insertNewline(sender)
    }

    private enum ListContinuation {
        case bullet, numbered, task, quote
    }
}

/// 轻量富文本日志编辑器（NSTextView），支持常用文本格式与列表
struct LogRichTextEditor: NSViewRepresentable {
    let initialHTML: String
    let initialPlain: String
    let loadToken: Int
    let isEditable: Bool
    let controller: LogRichTextController
    let onTextChange: () -> Void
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

        let textView = LogTextView()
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
        textView.insertionPointColor = .labelColor
        textView.defaultParagraphStyle = LogRichTextStyle.paragraphStyle()
        textView.typingAttributes = LogRichTextStyle.baseAttributes()
        textView.delegate = context.coordinator
        scroll.documentView = textView

        context.coordinator.controller = controller
        context.coordinator.onTextChange = onTextChange
        context.coordinator.onFocusChange = onFocusChange
        textView.onFocusChange = { focused in
            context.coordinator.onFocusChange?(focused)
        }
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
        var onTextChange: (() -> Void)?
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
                // HTML 导入会补一个结尾换行，按原始纯文本修正避免每次加载多出空行
                if !plain.hasSuffix("\n"), normalized.string.hasSuffix("\n") {
                    normalized.deleteCharacters(in: NSRange(location: normalized.length - 1, length: 1))
                }
                textView.textStorage?.setAttributedString(normalized)
            } else {
                let attributes = LogRichTextStyle.baseAttributes()
                textView.textStorage?.setAttributedString(NSAttributedString(string: plain, attributes: attributes))
            }
            textView.typingAttributes = LogRichTextStyle.baseAttributes()
            (textView as? LogTextView)?.refreshEmptyParagraphSpacing()
            textView.undoManager?.removeAllActions()
            let end = (textView.string as NSString).length
            textView.setSelectedRange(NSRange(location: end, length: 0))
        }

        func textDidChange(_ notification: Notification) {
            guard !isLoading else { return }
            (notification.object as? LogTextView)?.refreshEmptyParagraphSpacing()
            onTextChange?()
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            (notification.object as? LogTextView)?.refreshCaretParagraphStyle()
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
    /// 输入序号用于判断保存期间是否又有新输入，不放进 SwiftUI 可观察状态
    var editSeq = 0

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
