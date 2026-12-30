import AppKit

@main
struct HelloMain {
    @MainActor
    static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.regular)
        // swift run 没有 .app 的 Info.plist，单独从 SwiftPM 资源加载图标。
        if Bundle.main.bundleURL.pathExtension != "app",
           let url = Bundle.module.url(forResource: "AppIcon", withExtension: "icns") {
            application.applicationIconImage = NSImage(contentsOf: url)
        }
        application.run()
    }
}
