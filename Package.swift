// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "RecordingApp",
    platforms: [
        .macOS(.v14),
        .iOS(.v17)
    ],
    dependencies: [],
    targets: [
        .executableTarget(
            name: "RecordingApp",
            path: "Sources/RecordingApp",
            exclude: ["Info.plist", "Assets.xcassets", "Resources", "RecordingApp.entitlements", "RecordingApp-iCloud.entitlements"]
        )
    ]
)
