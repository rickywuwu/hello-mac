import Foundation

/// 版本信息统一从 App Bundle 的 Info.plist 读取，避免界面与打包配置不一致
enum AppInfo {
    static let version: String = {
        if let value = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String, !value.isEmpty {
            return value
        }
        return "0.1.26"
    }()

    static let build: String = {
        if let value = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String, !value.isEmpty {
            return value
        }
        return "27"
    }()

    static let versionLabel = "v\(version)"
    static let fullVersionLabel = "\(versionLabel) (\(build))"
}
