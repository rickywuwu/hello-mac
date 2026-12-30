import Foundation

/// 将笔记 HTML 转为 Markdown（覆盖常用富文本结构）与本地 Markdown 归档导出
public enum MarkdownExporter {
    public static func htmlToMarkdown(_ html: String, assetPath: (String) -> String? = { _ in nil }) -> String {
        var text = html
        // 代码块
        text = replace(pattern: "(?is)<pre[^>]*><code[^>]*>(.*?)</code></pre>", in: text) { match in
            let code = decodeEntities(match)
            return "\n```\n\(code)\n```\n"
        }
        text = replace(pattern: "(?is)<pre[^>]*>(.*?)</pre>", in: text) { match in
            "\n```\n\(decodeEntities(match))\n```\n"
        }
        // 图片（hello-asset:// 或普通 src）
        text = replace(pattern: "(?is)<img[^>]*src=\"([^\"]+)\"[^>]*>", in: text) { match, groups in
            let src = groups.first ?? ""
            let alt = extractAttribute("alt", from: match) ?? ""
            if src.hasPrefix("hello-asset://"), let id = src.split(separator: "/").last.map(String.init), let path = assetPath(id) {
                return "![\(alt)](\(path))"
            }
            return "![\(alt)](\(src))"
        }
        // 链接
        text = replace(pattern: "(?is)<a[^>]*href=\"([^\"]+)\"[^>]*>(.*?)</a>", in: text) { _, groups in
            let href = groups.first ?? ""
            let label = TextUtilities.stripHTML(groups.count > 1 ? groups[1] : href)
            return "[\(label)](\(href))"
        }
        // 行内格式
        text = text.replacingOccurrences(of: "(?is)<(strong|b)>(.*?)</(strong|b)>", with: "**$2**", options: .regularExpression)
        text = text.replacingOccurrences(of: "(?is)<(em|i)>(.*?)</(em|i)>", with: "*$2*", options: .regularExpression)
        text = text.replacingOccurrences(of: "(?is)<code[^>]*>(.*?)</code>", with: "`$1`", options: .regularExpression)
        // 标题
        text = text.replacingOccurrences(of: "(?is)<h1[^>]*>(.*?)</h1>", with: "\n# $1\n", options: .regularExpression)
        text = text.replacingOccurrences(of: "(?is)<h2[^>]*>(.*?)</h2>", with: "\n## $1\n", options: .regularExpression)
        text = text.replacingOccurrences(of: "(?is)<h3[^>]*>(.*?)</h3>", with: "\n### $1\n", options: .regularExpression)
        // 列表与引用
        text = text.replacingOccurrences(of: "(?is)<li[^>]*>(.*?)</li>", with: "\n- $1", options: .regularExpression)
        text = text.replacingOccurrences(of: "(?is)<blockquote[^>]*>(.*?)</blockquote>", with: "\n> $1\n", options: .regularExpression)
        // 段落与换行
        text = text.replacingOccurrences(of: "(?is)</p>|<br\\s*/?>", with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: "(?is)</div>", with: "\n", options: .regularExpression)
        text = text.replacingOccurrences(of: "(?is)<[^>]+>", with: "", options: .regularExpression)
        text = decodeEntities(text)
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        var result: [String] = []
        var previousBlank = false
        for line in lines {
            if line.isEmpty {
                if !previousBlank { result.append("") }
                previousBlank = true
            } else {
                result.append(line)
                previousBlank = false
            }
        }
        return result.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeEntities(_ text: String) -> String {
        text.replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
    }

    private static func extractAttribute(_ name: String, from tag: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: "\(name)=\"([^\"]*)\"", options: [.caseInsensitive]) else { return nil }
        let ns = tag as NSString
        guard let match = regex.firstMatch(in: tag, range: NSRange(location: 0, length: ns.length)), match.numberOfRanges > 1 else { return nil }
        return ns.substring(with: match.range(at: 1))
    }

    private static func replace(pattern: String, in text: String, transform: (String, [String]) -> String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return text }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        var result = ""
        var location = 0
        for match in matches {
            if match.range.location > location {
                result += ns.substring(with: NSRange(location: location, length: match.range.location - location))
            }
            var groups: [String] = []
            for index in 1..<match.numberOfRanges {
                let range = match.range(at: index)
                groups.append(range.location == NSNotFound ? "" : ns.substring(with: range))
            }
            result += transform(ns.substring(with: match.range), groups)
            location = match.range.location + match.range.length
        }
        if location < ns.length {
            result += ns.substring(with: NSRange(location: location, length: ns.length - location))
        }
        return result
    }

    private static func replace(pattern: String, in text: String, transform: (String) -> String) -> String {
        replace(pattern: pattern, in: text) { match, _ in transform(match) }
    }

    private static func sanitizeFilename(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r")
        let cleaned = name.components(separatedBy: invalid).joined(separator: "_").trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "未命名" : String(cleaned.prefix(60))
    }

    private static func extensionForMIME(_ mime: String) -> String {
        switch mime.lowercased() {
        case "image/png": return "png"
        case "image/jpeg", "image/jpg": return "jpg"
        case "image/gif": return "gif"
        case "image/webp": return "webp"
        case "image/heic": return "heic"
        default: return "bin"
        }
    }

    /// 导出 Markdown 归档（按日志年月、笔记目录组织，图片写入 attachments）
    public static func exportToDirectory(repository: Repository, directory: URL) async throws -> Int {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let attachmentsDirectory = directory.appendingPathComponent("attachments", isDirectory: true)
        try fileManager.createDirectory(at: attachmentsDirectory, withIntermediateDirectories: true)

        var written = 0
        let folders = try await repository.listFolders()
        let folderNames = Dictionary(uniqueKeysWithValues: folders.map { ($0.id, sanitizeFilename($0.name)) })
        let logs = try await repository.listLogs()
        for log in logs.reversed() {
            let monthDir = directory.appendingPathComponent("logs/\(log.date.prefix(7))", isDirectory: true)
            try fileManager.createDirectory(at: monthDir, withIntermediateDirectories: true)
            let body = log.html.isEmpty ? log.content : htmlToMarkdown(log.html)
            let content = "# \(DateHelper.displayDate(log.date))\n\n\(body)\n"
            try content.write(to: monthDir.appendingPathComponent("\(log.date).md"), atomically: true, encoding: .utf8)
            written += 1
        }

        let notes = try await repository.listNotes(limit: 100000, offset: 0)
        for note in notes {
            guard let detail = try await repository.getNote(id: note.id) else { continue }
            let assetIDs = TextUtilities.extractAssetIDs(from: detail.html)
            var assetPaths: [String: String] = [:]
            for id in assetIDs {
                guard let asset = try await repository.asset(id: id) else { continue }
                let filename = "\(id).\(extensionForMIME(asset.mime))"
                let target = attachmentsDirectory.appendingPathComponent(filename)
                if !fileManager.fileExists(atPath: target.path) {
                    try asset.data.write(to: target)
                }
                assetPaths[id] = filename
            }
            let folderLabel = note.folderId.flatMap { folderNames[$0] } ?? "未分类"
            let noteDir = directory.appendingPathComponent("notes/\(folderLabel)", isDirectory: true)
            try fileManager.createDirectory(at: noteDir, withIntermediateDirectories: true)
            let assetLookup: (String) -> String? = { id in
                guard let filename = assetPaths[id] else { return nil }
                return "../../attachments/\(filename)"
            }
            let body = htmlToMarkdown(detail.html, assetPath: assetLookup)
            let tagLine = note.tags.isEmpty ? "" : "\n标签：\(note.tags.map { "#\($0.name)" }.joined(separator: " "))\n"
            let markdown = "# \(note.displayTitle)\n\(tagLine)\n\(body)\n"
            let shortID = String(note.id.prefix(8))
            let filename = "\(sanitizeFilename(note.displayTitle))-\(shortID).md"
            try markdown.write(to: noteDir.appendingPathComponent(filename), atomically: true, encoding: .utf8)
            written += 1
        }

        let todos = try await repository.listTodos()
        var todoLines = ["# TodoList", ""]
        if todos.isEmpty { todoLines.append("暂无待办。") }
        for todo in todos {
            let due = todo.dueDate.map { " · 截止：\(DateHelper.displayDateTime($0, minutes: todo.dueMinutes))" } ?? ""
            let level = todo.importance == .normal ? "" : " · \(todo.importance.label)"
            todoLines.append("- [\(todo.completed ? "x" : " ")] \(todo.title)（\(todo.priority.fullLabel)\(level)\(due)）")
        }
        try todoLines.joined(separator: "\n").write(to: directory.appendingPathComponent("todos.md"), atomically: true, encoding: .utf8)
        written += 1

        let events = try await repository.listEvents()
        var eventLines = ["# 日历", ""]
        if events.isEmpty { eventLines.append("暂无日程。") }
        for event in events {
            let time = event.allDay ? "全天" : "\(DateHelper.timeString(minutes: event.startMinutes))-\(DateHelper.timeString(minutes: event.endMinutes))"
            eventLines.append("- \(DateHelper.displayShort(event.startDate)) \(time) \(event.title)\(event.notes.isEmpty ? "" : "：\(event.notes)")")
        }
        try eventLines.joined(separator: "\n").write(to: directory.appendingPathComponent("calendar.md"), atomically: true, encoding: .utf8)
        written += 1

        let links = try await repository.listQuickLinks()
        var linkLines = ["# 快捷链接", ""]
        if links.isEmpty { linkLines.append("暂无快捷链接。") }
        for link in links {
            let group = link.group.isEmpty ? "未分组" : link.group
            linkLines.append("- [\(link.name)](\(link.url))（\(group)）")
        }
        try linkLines.joined(separator: "\n").write(to: directory.appendingPathComponent("quick-links.md"), atomically: true, encoding: .utf8)
        written += 1
        return written
    }
}
