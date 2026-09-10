// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "tinyclip",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "TinyClipCore", targets: ["TinyClipCore"]),
    ],
    targets: [
        .target(name: "TinyClipCore"),
        // Command-line helper, bundled in the app for the Raycast extension.
        .executableTarget(name: "tinyclip", dependencies: ["TinyClipCore"]),
        .testTarget(name: "TinyClipCoreTests", dependencies: ["TinyClipCore"]),
    ],
    swiftLanguageModes: [.v5]
)
