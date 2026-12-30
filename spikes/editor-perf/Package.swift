// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "EditorPerfSpike",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "EditorPerfSpike",
            resources: [
                .copy("Resources")
            ]
        )
    ],
    swiftLanguageVersions: [.v5]
)
