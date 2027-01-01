import Foundation

/// 编辑器 flush 的稳定数据契约。
///
/// WebKit 对 JavaScript object 的 Swift 桥接类型并不应作为协议的一部分，
/// 因此原生侧只接受网页端序列化后的 JSON 字符串。
public struct EditorBridgeSnapshot: Equatable, Sendable {
    public let noteId: String
    public let sessionId: String
    public let seq: Int
    public let revision: Int
    public let html: String
    public let dirty: Bool

    public init?(json: String) {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dictionary = object as? [String: Any],
              let noteId = dictionary["noteId"] as? String,
              !noteId.isEmpty,
              let sessionId = dictionary["sessionId"] as? String,
              !sessionId.isEmpty else {
            return nil
        }

        self.noteId = noteId
        self.sessionId = sessionId
        self.seq = (dictionary["seq"] as? NSNumber)?.intValue ?? 0
        self.revision = (dictionary["revision"] as? NSNumber)?.intValue ?? 1
        self.html = dictionary["html"] as? String ?? ""
        self.dirty = dictionary["dirty"] as? Bool ?? false
    }
}
