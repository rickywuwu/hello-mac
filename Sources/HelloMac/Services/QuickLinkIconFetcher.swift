import AppKit
import Foundation
import HelloMacCore

/// 从目标网站抓取 favicon / link rel="icon" 图标，并标准化为 128x128 PNG
@MainActor
enum QuickLinkIconFetcher {
    static func fetchIcon(for rawURL: String) async throws -> Data {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let probe = trimmed.replacingOccurrences(of: "{query}", with: "hello")
        guard let inputURL = URL(string: probe),
              let scheme = inputURL.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = inputURL.host, !host.isEmpty else {
            throw HelloError("请先输入合法的网页地址再获取图标")
        }

        var candidates: [URL] = []
        var finalHost = host

        // 1. 读取页面 HTML，解析 <link rel="icon" href="...">
        if let page = try? await fetchData(from: inputURL, accept: "text/html,application/xhtml+xml", maxBytes: 1_500_000) {
            finalHost = page.finalURL.host ?? host
            let html = String(data: page.data, encoding: .utf8) ?? String(decoding: page.data, as: UTF8.self)
            candidates.append(contentsOf: parseIconCandidates(html: html, baseURL: page.finalURL))
        }

        // 2. 兜底尝试站点根目录 favicon.ico
        if let rootIcon = URL(string: "\(scheme)://\(host)/favicon.ico") {
            candidates.append(rootIcon)
        }
        if finalHost != host, let rootIcon = URL(string: "\(scheme)://\(finalHost)/favicon.ico") {
            candidates.append(rootIcon)
        }

        var seen = Set<String>()
        for candidate in candidates where seen.insert(candidate.absoluteString).inserted {
            guard candidate.scheme?.lowercased() == "http" || candidate.scheme?.lowercased() == "https" else { continue }
            guard let response = try? await fetchData(from: candidate, accept: "image/*,*/*;q=0.8", maxBytes: 600_000) else { continue }
            if let png = normalizedIconData(from: response.data) {
                return png
            }
        }
        throw HelloError("未能从该网站获取到图标，请确认网址可访问")
    }

    private struct FetchResult {
        let data: Data
        let finalURL: URL
    }

    private static func fetchData(from url: URL, accept: String, maxBytes: Int) async throws -> FetchResult {
        var request = URLRequest(url: url)
        request.timeoutInterval = 6
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw HelloError("网站返回异常状态")
        }
        guard !data.isEmpty, data.count <= maxBytes else {
            throw HelloError("图标或页面过大")
        }
        return FetchResult(data: data, finalURL: response.url ?? url)
    }

    /// 解析 HTML 中声明为 icon / shortcut icon / apple-touch-icon 的地址
    private static func parseIconCandidates(html: String, baseURL: URL) -> [URL] {
        guard let tagRegex = try? NSRegularExpression(pattern: "<link\\b[^>]*>", options: [.caseInsensitive]) else { return [] }
        guard let attrRegex = try? NSRegularExpression(pattern: "([a-zA-Z_:][-a-zA-Z0-9_:.]*)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))", options: []) else { return [] }
        let ns = html as NSString
        let tags = tagRegex.matches(in: html, range: NSRange(location: 0, length: ns.length))
        var result: [URL] = []
        let preferredRelTokens = ["apple-touch-icon", "shortcut icon", "icon"]
        var parsed: [(rel: String, url: URL)] = []

        for tag in tags {
            let tagText = ns.substring(with: tag.range)
            let tagNS = tagText as NSString
            var attrs: [String: String] = [:]
            let attrMatches = attrRegex.matches(in: tagText, range: NSRange(location: 0, length: tagNS.length))
            for attr in attrMatches {
                let key = tagNS.substring(with: attr.range(at: 1)).lowercased()
                let value: String
                if attr.range(at: 2).location != NSNotFound {
                    value = tagNS.substring(with: attr.range(at: 2))
                } else if attr.range(at: 3).location != NSNotFound {
                    value = tagNS.substring(with: attr.range(at: 3))
                } else if attr.range(at: 4).location != NSNotFound {
                    value = tagNS.substring(with: attr.range(at: 4))
                } else {
                    value = ""
                }
                attrs[key] = value
            }
            guard let rel = attrs["rel"]?.lowercased(), let href = attrs["href"], !href.isEmpty else { continue }
            guard rel.contains("icon") else { continue }
            let decodedHref = href.replacingOccurrences(of: "&amp;", with: "&")
            if decodedHref.lowercased().hasPrefix("data:") { continue }
            if let url = URL(string: decodedHref, relativeTo: baseURL)?.absoluteURL {
                parsed.append((rel, url))
            }
        }

        // 优先 apple-touch-icon（通常是高清 PNG），其次普通 icon
        for token in preferredRelTokens {
            for item in parsed where item.rel.contains(token) {
                if !result.contains(item.url) { result.append(item.url) }
            }
        }
        for item in parsed where !result.contains(item.url) {
            result.append(item.url)
        }
        return result
    }

    /// 校验并转换为统一尺寸的 PNG，保证在列表中清晰且体积可控
    private static func normalizedIconData(from data: Data) -> Data? {
        guard let image = NSImage(data: data), image.size.width > 0, image.size.height > 0 else { return nil }
        let target: CGFloat = 128
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(target),
            pixelsHigh: Int(target),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return data
        }
        rep.size = NSSize(width: target, height: target)
        NSGraphicsContext.saveGraphicsState()
        if let context = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = context
            image.draw(in: NSRect(x: 0, y: 0, width: target, height: target), from: NSRect(origin: .zero, size: image.size), operation: .copy, fraction: 1.0)
        }
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:]) ?? data
    }
}
