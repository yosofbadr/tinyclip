// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "tinyclip",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "TinyClipCore", targets: ["TinyClipCore"]),
        .executable(name: "TinyClipApp", targets: ["TinyClipApp"]),
    ],
    targets: [
        .target(name: "TinyClipCore"),
        .executableTarget(name: "TinyClipApp", dependencies: ["TinyClipCore"]),
        // Command-line helper, bundled in the app for the Raycast extension.
        .executableTarget(name: "tinyclip", dependencies: ["TinyClipCore"]),
        .testTarget(name: "TinyClipCoreTests", dependencies: ["TinyClipCore"]),
        .testTarget(name: "TinyClipAppTests", dependencies: ["TinyClipApp"]),
    ],
    swiftLanguageModes: [.v5]
)
