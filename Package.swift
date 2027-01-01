// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "HelloMac",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "HelloMac", targets: ["HelloMac"])
    ],
    targets: [
        .target(
            name: "HelloMacCore",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .executableTarget(
            name: "HelloMac",
            dependencies: ["HelloMacCore"],
            resources: [
                .copy("Resources/AppIcon.icns"),
                .copy("Resources/editor"),
            ],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .testTarget(
            name: "HelloMacTests",
            dependencies: ["HelloMacCore"]
        )
    ],
    swiftLanguageVersions: [.v5]
)
