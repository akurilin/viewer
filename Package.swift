// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Viewer",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Viewer"),
        .testTarget(name: "ViewerTests", dependencies: ["Viewer"])
    ]
)
