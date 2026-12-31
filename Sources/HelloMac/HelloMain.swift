import AppKit

@main
struct HelloMain {
    @MainActor
    static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.regular)
        // 优先直接读取应用包内置图标，避免系统图标缓存导致更新后仍显示旧图标；swift run 回退到 SwiftPM 资源。
        let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
            ?? Bundle.module.url(forResource: "AppIcon", withExtension: "icns")
        if let iconURL, let iconImage = NSImage(contentsOf: iconURL) {
            application.applicationIconImage = iconImage
        }
        application.run()
    }
}
