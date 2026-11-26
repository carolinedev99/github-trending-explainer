// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "TrendBot",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "TrendBot", path: "Sources/TrendBot")
    ]
)
