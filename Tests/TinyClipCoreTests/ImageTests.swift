import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import TinyClipCore

final class ImageTests {
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("tinyclip-img-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    /// Writes a synthetic noisy image so PNG/JPEG sizes are realistic and non-trivial.
    private func makeImage(width: Int, height: Int, transparentCorner: Bool = false) throws -> CGImage {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        var state: UInt64 = 0x1234_5678_9ABC_DEF0
        for i in stride(from: 0, to: bytes.count, by: 4) {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            bytes[i] = UInt8((state >> 24) & 0xFF)
            bytes[i + 1] = UInt8((state >> 32) & 0xFF)
            bytes[i + 2] = UInt8((state >> 40) & 0xFF)
            bytes[i + 3] = 255
        }
        if transparentCorner {
            for y in 0..<min(100, height) {
                for x in 0..<min(100, width) {
                    let offset = (y * width + x) * 4
                    bytes[offset] = 0
                    bytes[offset + 1] = 0
                    bytes[offset + 2] = 0
                    bytes[offset + 3] = 0
                }
            }
        }
        let info = CGImageAlphaInfo.premultipliedLast.rawValue
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = try #require(CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8,
                                             bytesPerRow: width * 4, space: space, bitmapInfo: info))
        return try #require(context.makeImage())
    }

    private func write(_ image: CGImage, name: String, type: UTType,
                       properties: [CFString: Any]? = nil) throws -> URL {
        let url = folder.appendingPathComponent(name)
        let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, properties as CFDictionary?)
        #expect(CGImageDestinationFinalize(dest))
        return url
    }

    @Test func opaquePNGShrinksToJPEGUnderGitHubProfileLimit() async throws {
        let file = try write(try makeImage(width: 1400, height: 1400), name: "avatar.png", type: .png)
        let originalBytes = try TinyClip.fileSize(file)
        #expect(originalBytes > 1_000_000)

        let source = try await TinyClip.inspect(file)
        #expect(source.kind == .image)
        #expect(source.width == 1400 && source.height == 1400)
        #expect(!source.hasAlpha)
        #expect(source.isCommonImageFormat)

        let github = try #require(Destination.imagePresets["github-profile"])
        #expect(!TinyClip.alreadyFits(source, destination: github))

        let result = try await TinyClip.convert(file, source: source, destination: github)
        #expect(result.url.lastPathComponent == "avatar (GitHub Profile).jpg")
        #expect(result.bytes <= github.limitBytes)
        #expect(try TinyClip.fileSize(result.url) == result.bytes)
        // Original untouched.
        #expect(try TinyClip.fileSize(file) == originalBytes)

        let made = try await TinyClip.inspect(result.url)
        #expect(made.kind == .image && made.playsEverywhere)
        #expect(made.width <= 2999 && made.height <= 2999)
    }

    @Test func transparentPNGKeepsAlphaAndFitsUnderLimit() async throws {
        let file = try write(try makeImage(width: 1200, height: 1200, transparentCorner: true), name: "logo.png", type: .png)
        #expect(try TinyClip.fileSize(file) > 1_000_000)

        let source = try await TinyClip.inspect(file)
        #expect(source.kind == .image && source.hasAlpha)

        let github = try #require(Destination.imagePresets["github-profile"])
        let result = try await TinyClip.convert(file, source: source, destination: github)
        #expect(result.url.pathExtension == "png")
        #expect(result.bytes <= github.limitBytes)

        let made = try await TinyClip.inspect(result.url)
        #expect(made.hasAlpha)
        #expect(made.bytes <= github.limitBytes)
    }

    @Test func oversizedDimensionsShrinkToMaxDimensionEvenWhenSmall() async throws {
        // Solid colour 3600x2400 JPEG is tiny in bytes, but violates GitHub Profile's 3000px cap.
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = try #require(CGContext(data: nil, width: 3600, height: 2400, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: space,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 3600, height: 2400))
        let file = try write(try #require(context.makeImage()), name: "wide.jpg", type: .jpeg,
                             properties: [kCGImageDestinationLossyCompressionQuality: 0.5])

        let source = try await TinyClip.inspect(file)
        let github = try #require(Destination.imagePresets["github-profile"])
        #expect(source.bytes < github.limitBytes)
        #expect(!TinyClip.alreadyFits(source, destination: github))

        let result = try await TinyClip.convert(file, source: source, destination: github)
        let made = try await TinyClip.inspect(result.url)
        #expect(made.width <= 2999 && made.height <= 2999)
        #expect(abs(Double(made.width) / Double(made.height) - 1.5) < 0.01)
    }

    @Test func heicConvertsToJPEGForWebCompatibility() async throws {
        let file = try write(try makeImage(width: 400, height: 400), name: "photo.heic", type: .heic)
        let source = try await TinyClip.inspect(file)
        #expect(source.kind == .image && !source.playsEverywhere)

        let github = try #require(Destination.imagePresets["github-profile"])
        #expect(!TinyClip.alreadyFits(source, destination: github))

        let result = try await TinyClip.convert(file, source: source, destination: github)
        #expect(result.url.pathExtension == "jpg")
        #expect(try await TinyClip.inspect(result.url).playsEverywhere)
    }

    @Test func exifRotatedPortraitComesOutUpright() async throws {
        // 1200x800 pixels rotated 90° CW (EXIF orientation 6) -> displayed as 800x1200 portrait.
        let file = try write(try makeImage(width: 1200, height: 800), name: "portrait.jpg", type: .jpeg,
                             properties: [kCGImagePropertyOrientation: 6, kCGImageDestinationLossyCompressionQuality: 0.95])
        let source = try await TinyClip.inspect(file)
        #expect(source.width == 800 && source.height == 1200)

        let result = try await TinyClip.convert(file, source: source, destination: Destination(megabytes: 0.2))
        let made = try await TinyClip.inspect(result.url)
        #expect(made.height > made.width)
        #expect(result.bytes <= 200_000)
    }

    @Test func smallReadyJPEGAlreadyFitsAndKeepPreservesExtension() async throws {
        let file = try write(try makeImage(width: 300, height: 300), name: "ready.jpg", type: .jpeg,
                             properties: [kCGImageDestinationLossyCompressionQuality: 0.8])
        let source = try await TinyClip.inspect(file)
        let github = try #require(Destination.imagePresets["github-profile"])
        #expect(TinyClip.alreadyFits(source, destination: github))

        let tempDir = folder.appendingPathComponent("temp")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let result = try await TinyClip.convert(file, source: source, destination: Destination(megabytes: 0.1), in: tempDir)
        let kept = try TinyClip.keep(result.url, beside: file, destination: Destination(megabytes: 0.1))
        #expect(kept.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL)
        #expect(kept.pathExtension == "jpg")
    }

    @Test func previewReturnsCompressedImage() async throws {
        let file = try write(try makeImage(width: 800, height: 600), name: "sample.png", type: .png)
        let source = try await TinyClip.inspect(file)
        let github = try #require(Destination.imagePresets["github-profile"])
        let plan = TinyClip.plan(source, destination: github)
        let preview = try await TinyClip.preview(file, source: source, plan: plan)
        #expect(preview.width > 0 && preview.height > 0)
    }

    @Test func damagedAnimatedGIFAndSVGGiveClearErrors() async throws {
        let damaged = folder.appendingPathComponent("broken.png")
        try Data("not an image".utf8).write(to: damaged)
        await #expect(throws: TinyClipError.self) { try await TinyClip.inspect(damaged) }

        let svg = folder.appendingPathComponent("icon.svg")
        try Data("<svg xmlns='http://www.w3.org/2000/svg'></svg>".utf8).write(to: svg)
        await #expect(throws: TinyClipError.self) { try await TinyClip.inspect(svg) }

        let gif = folder.appendingPathComponent("anim.gif")
        let dest = try #require(CGImageDestinationCreateWithURL(gif as CFURL, UTType.gif.identifier as CFString, 2, nil))
        let frame = try makeImage(width: 32, height: 32)
        CGImageDestinationAddImage(dest, frame, nil)
        CGImageDestinationAddImage(dest, frame, nil)
        #expect(CGImageDestinationFinalize(dest))
        await #expect(throws: TinyClipError.self) { try await TinyClip.inspect(gif) }
    }

    @Test func everyImagePresetIsFoundUnderItsOwnID() {
        #expect(Destination.imagePresetIDs.first == "github-profile")
        #expect(Destination.imagePresetIDs.count == Destination.imagePresets.count)
        for id in Destination.imagePresetIDs {
            #expect(Destination.imagePresets[id]?.id == id)
            #expect(Destination.allPresets[id] != nil)
        }
    }
}
