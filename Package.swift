// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "tinyclip",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "TinyClipCore", targets: ["TinyClipCore"]),
        .executable(name: "TinyClipApp", targets: ["TinyClipApp"]),
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.11.2"),
    ],
    targets: [
        .target(name: "TinyClipCore"),
        .executableTarget(
            name: "TinyClipApp",
            dependencies: [
                "TinyClipCore",
                .product(name: "Sparkle", package: "Sparkle"),
            ]
        ),
        // Command-line helper, bundled in the app for the Raycast extension.
        .executableTarget(name: "tinyclip", dependencies: ["TinyClipCore"]),
        .testTarget(name: "TinyClipCoreTests", dependencies: ["TinyClipCore"]),
        .testTarget(name: "TinyClipAppTests", dependencies: ["TinyClipApp"]),
    ],
    swiftLanguageModes: [.v5]
)
