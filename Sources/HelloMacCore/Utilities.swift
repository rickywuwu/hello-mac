import Foundation

public enum DateHelper {
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let dateTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy年M月d日 HH:mm"
        return formatter
    }()

    private static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        calendar.locale = Locale(identifier: "zh_CN")
        calendar.firstWeekday = 2
        return calendar
    }

    public static func nowISO() -> String {
        isoFormatter.string(from: Date())
    }

    public static func dateFromISO(_ iso: String?) -> Date? {
        guard let iso, !iso.isEmpty else { return nil }
        return isoFormatter.date(from: iso) ?? ISO8601DateFormatter().date(from: iso)
    }

    public static func key(from date: Date) -> String {
        dateFormatter.string(from: date)
    }

    public static func date(fromKey key: String) -> Date? {
        dateFormatter.date(from: key)
    }

    public static func todayKey() -> String {
        key(from: Date())
    }

    public static func addDays(_ days: Int, to key: String) -> String {
        guard let date = date(fromKey: key) else { return key }
        let next = calendar.date(byAdding: .day, value: days, to: date) ?? date
        return DateHelper.key(from: next)
    }

    public static func daysBetween(_ from: String, _ to: String) -> Int {
        guard let a = date(fromKey: from), let b = date(fromKey: to) else { return 0 }
        return calendar.dateComponents([.day], from: a, to: b).day ?? 0
    }

    public static func weekday(of key: String) -> Int {
        guard let date = date(fromKey: key) else { return 1 }
        return calendar.component(.weekday, from: date)
    }

    public static func startOfMonth(_ year: Int, _ month: Int) -> String {
        String(format: "%04d-%02d-01", year, month)
    }

    public static func shiftMonth(year: Int, month: Int, delta: Int) -> (year: Int, month: Int) {
        let total = year * 12 + (month - 1) + delta
        return (total / 12, total % 12 + 1)
    }

    public static func daysInMonth(year: Int, month: Int) -> Int {
        let date = calendar.date(from: DateComponents(year: year, month: month, day: 1)) ?? Date()
        return calendar.range(of: .day, in: .month, for: date)?.count ?? 30
    }

    public static func monthCells(year: Int, month: Int) -> [(key: String, day: Int, inMonth: Bool)] {
        let first = startOfMonth(year, month)
        let weekday = DateHelper.weekday(of: first) // Sunday = 1
        let mondayOffset = (weekday + 5) % 7
        let startKey = addDays(-mondayOffset, to: first)
        return (0..<42).map { index in
            let key = addDays(index, to: startKey)
            let day = Int(key.suffix(2)) ?? 0
            let inMonth = key.hasPrefix(String(format: "%04d-%02d", year, month))
            return (key, day, inMonth)
        }
    }

    public static func minutes(from date: Date) -> Int {
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        return (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
    }

    public static func timeString(minutes: Int?) -> String {
        guard let minutes else { return "全天" }
        return String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }

    public static func dateTime(from dateKey: String, minutes: Int?) -> Date? {
        guard let day = date(fromKey: dateKey) else { return nil }
        guard let minutes else { return day }
        return calendar.date(byAdding: .minute, value: minutes, to: day)
    }

    public static func displayDate(_ key: String) -> String {
        guard let date = date(fromKey: key) else { return key }
        let comps = calendar.dateComponents([.year, .month, .day, .weekday], from: date)
        let weekdays = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        let weekday = weekdays[max(0, min(6, (comps.weekday ?? 1) - 1))]
        return "\(comps.year ?? 0)年\(comps.month ?? 0)月\(comps.day ?? 0)日 \(weekday)"
    }

    public static func displayShort(_ key: String) -> String {
        guard let date = date(fromKey: key) else { return key }
        return dateTimeFormatter.string(from: date).components(separatedBy: " ").first ?? key
    }

    public static func displayDateTime(_ key: String, minutes: Int?) -> String {
        guard let date = dateTime(from: key, minutes: minutes) else { return key }
        if minutes == nil {
            return "\(DateHelper.displayShort(key)) 全天"
        }
        return dateTimeFormatter.string(from: date)
    }

    public static func relativeTime(_ iso: String?) -> String {
        guard let date = dateFromISO(iso) else { return "" }
        let seconds = Date().timeIntervalSince(date)
        if seconds < 60 { return "刚刚" }
        if seconds < 3600 { return "\(Int(seconds / 60)) 分钟前" }
        if seconds < 86400 { return "\(Int(seconds / 3600)) 小时前" }
        let days = Int(seconds / 86400)
        if days == 1 { return "昨天" }
        if days < 7 { return "\(days) 天前" }
        return DateHelper.displayShort(DateHelper.key(from: date))
    }

    public static func timeOfDay(from date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}

public enum TextUtilities {
    /// 将 HTML 转为纯文本摘要/搜索索引：按 UTF-8 字节单次扫描标签与实体，长笔记保存时比正则快数倍
    public static func stripHTML(_ html: String) -> String {
        let bytes = Array(html.utf8)
        let count = bytes.count
        var output: [UInt8] = []
        output.reserveCapacity(count)

        func isHTMLSpace(_ byte: UInt8) -> Bool {
            byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D || byte == 0x0B || byte == 0x0C
        }

        /// 解码常见 HTML 实体；实体均为 ASCII，直接在字节流中匹配
        func appendEntity(at index: inout Int) -> Bool {
            func match(_ pattern: StaticString, replacement: [UInt8]) -> Bool {
                let length = pattern.utf8CodeUnitCount
                guard count - index >= length else { return false }
                let start = pattern.utf8Start
                for offset in 0..<length where bytes[index + offset] != start[offset] {
                    return false
                }
                output.append(contentsOf: replacement)
                index += length
                return true
            }
            if match("&nbsp;", replacement: [0x20]) { return true }
            if match("&amp;", replacement: [0x26]) { return true }
            if match("&lt;", replacement: [0x3C]) { return true }
            if match("&gt;", replacement: [0x3E]) { return true }
            if match("&quot;", replacement: [0x22]) { return true }
            if match("&#39;", replacement: [0x27]) { return true }
            return false
        }

        var index = 0
        while index < count {
            let byte = bytes[index]
            if byte == 0x3C, let close = bytes[index...].firstIndex(of: 0x3E) {
                // 解析标签：去除空白并转小写，仅处理换行类标签，其余标签直接丢弃
                var name: [UInt8] = []
                var cursor = index + 1
                while cursor < close {
                    let current = bytes[cursor]
                    if !isHTMLSpace(current) {
                        name.append(current >= 65 && current <= 90 ? current + 32 : current)
                    }
                    cursor += 1
                }
                if name == [0x62, 0x72] || name == [0x62, 0x72, 0x2F] {
                    output.append(0x0A)
                } else if name.first == 0x2F {
                    let closing = Array(name.dropFirst())
                    switch closing {
                    case Array("p".utf8), Array("div".utf8), Array("li".utf8),
                         Array("h1".utf8), Array("h2".utf8), Array("h3".utf8),
                         Array("h4".utf8), Array("h5".utf8), Array("h6".utf8),
                         Array("tr".utf8), Array("blockquote".utf8), Array("pre".utf8):
                        output.append(0x0A)
                    default:
                        break
                    }
                }
                index = close + 1
                continue
            }
            if byte == 0x26, appendEntity(at: &index) {
                continue
            }
            output.append(byte)
            index += 1
        }

        var lines: [String] = []
        var lineStart = 0
        var cursor = 0
        while cursor <= output.count {
            if cursor == output.count || output[cursor] == 0x0A {
                var start = lineStart
                var end = cursor
                while start < end, isHTMLSpace(output[start]) { start += 1 }
                while end > start, isHTMLSpace(output[end - 1]) { end -= 1 }
                if start < end, let line = String(bytes: output[start..<end], encoding: .utf8) {
                    lines.append(line)
                }
                lineStart = cursor + 1
            }
            cursor += 1
        }
        return lines.joined(separator: "\n")
    }

    public static func snippet(_ text: String, length: Int = 90) -> String {
        let prefix = text.prefix(length + 1)
        if prefix.count <= length {
            return String(prefix).replacingOccurrences(of: "\n", with: " ")
        }
        let head = String(prefix.prefix(length)).replacingOccurrences(of: "\n", with: " ")
        return head + "…"
    }

    public static func extractAssetIDs(from html: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: "hello-asset://([A-Za-z0-9_-]+)") else { return [] }
        let ns = html as NSString
        let matches = regex.matches(in: html, range: NSRange(location: 0, length: ns.length))
        var result: [String] = []
        for match in matches {
            if match.numberOfRanges > 1 {
                let id = ns.substring(with: match.range(at: 1))
                if !result.contains(id) { result.append(id) }
            }
        }
        return result
    }

    public static func replaceAssetReferences(in html: String, using transform: (String) -> String) -> String {
        guard let regex = try? NSRegularExpression(pattern: "hello-asset://([A-Za-z0-9_-]+)") else { return html }
        let ns = html as NSString
        var result = ""
        var location = 0
        for match in regex.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            if match.range.location > location {
                result += ns.substring(with: NSRange(location: location, length: match.range.location - location))
            }
            if match.numberOfRanges > 1 {
                let id = ns.substring(with: match.range(at: 1))
                result += transform(id)
            }
            location = match.range.location + match.range.length
        }
        if location < ns.length {
            result += ns.substring(with: NSRange(location: location, length: ns.length - location))
        }
        return result
    }

    public static func isValidQuickLinkURL(_ input: String) -> Bool {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        // 允许 uTools 风格的 {query} 搜索模板占位符，校验时用临时词替换
        let candidate = trimmed.replacingOccurrences(of: "{query}", with: "hello")
        guard let components = URLComponents(string: candidate) else { return false }
        guard let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
        guard let host = components.host, !host.isEmpty else { return false }
        guard components.user == nil && components.password == nil else { return false }
        return true
    }

    /// 解析网页快开地址：支持多行 URL 与 {query} 搜索词替换
    public static func resolveQuickLinkURLs(_ link: QuickLink, query: String? = nil) -> [URL] {
        let encodedQuery: String = {
            guard let query, !query.isEmpty else { return "" }
            var allowed = CharacterSet.alphanumerics
            allowed.insert(charactersIn: "-._~")
            return query.addingPercentEncoding(withAllowedCharacters: allowed) ?? query
        }()
        return link.urlLines.compactMap { line in
            let filled = line.replacingOccurrences(of: "{query}", with: encodedQuery)
            guard isValidQuickLinkURL(filled), let url = URL(string: filled) else { return nil }
            return url
        }
    }
}
