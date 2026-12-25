import AppKit
import CoreGraphics
import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import TinyClipApp
@testable import TinyClipCore

@MainActor @Suite(.serialized)
struct PhotoAndQuickCompressTests {
    let sandbox: Sandbox

    init() throws { sandbox = try Sandbox() }

    private func makePhoto(name: String = "avatar.png", width: Int = 1400, height: Int = 1400) throws -> URL {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        var state: UInt64 = 0xCAFE_BABE_1234_5678
        for i in stride(from: 0, to: bytes.count, by: 4) {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            bytes[i] = UInt8((state >> 24) & 0xFF)
            bytes[i + 1] = UInt8((state >> 32) & 0xFF)
            bytes[i + 2] = UInt8((state >> 40) & 0xFF)
            bytes[i + 3] = 255
        }
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = try #require(CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8,
                                             bytesPerRow: width * 4, space: space,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try #require(context.makeImage())
        let url = sandbox.folder.appendingPathComponent(name)
        let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        #expect(CGImageDestinationFinalize(dest))
        return url
    }

    @Test func photoChooserShowsPhotoPresetsAndSavesNextToFileWhenToggled() async throws {
        defer { sandbox.remove() }
        let photo = try makePhoto(name: "profile.png")
        let model = sandbox.makeModel()
        model.load([photo])
        try await wait { model.phase == .choosing }

        #expect(model.mediaKind == .image)
        #expect(model.choices.first == "github-profile")
        #expect(model.selection == "github-profile")
        #expect(model.customMegabytes == 0.5)
        #expect(!model.keepsFiles)

        try await wait { !model.preview.isLoading }
        #expect(model.preview.original != nil && model.preview.result != nil)
        try shoot(JobView(model: model), "window-photo-choosing-preview")

        // Turning on "Save next to file" in the chooser writes beside the original without flipping Settings.
        model.keepsFiles = true
        #expect(!sandbox.defaults.keepsFiles)
        model.convertSelection()
        try await wait { model.isSettled }
        try shoot(JobView(model: model), "window-photo-finished-saved")

        #expect(!model.hasTemporaryResults)
        #expect(model.copiedText == "Saved next to file and copied.")
        #expect(try names(sandbox.folder) == ["profile (GitHub Profile).jpg", "profile.png"])
        #expect(sandbox.copied.map(\.lastPathComponent) == ["profile (GitHub Profile).jpg"])
        #expect(model.resultBytes <= 1_000_000)
    }

    @Test func quickCompressPhotoBypassesChooserAndCopiesToClipboard() async throws {
        defer { sandbox.remove() }
        let photo = try makePhoto(name: "image.png")
        var quits = 0
        let windows = Windows(defaults: sandbox.defaults, pasteboard: sandbox.pasteboard, store: sandbox.store,
                              isOnScreen: false, quit: { quits += 1 })

        windows.quickConvert([photo])
        let panel = try #require(windows.panels.first)
        panel.linger = 0.2
        panel.isPointerInside = { false }
        #expect(windows.jobs.isEmpty)

        try await wait { panel.model.isSettled }
        try shoot(PanelView(model: panel.model, close: {}), "panel-photo-finished", isKey: false)
        #expect(sandbox.copied.map(\.lastPathComponent) == ["image (GitHub Profile).jpg"])
        #expect(sandbox.store.contains(sandbox.copied[0]))
        #expect(panel.model.resultBytes <= 1_000_000)
        #expect(try names(sandbox.folder) == ["image.png", "store"])

        // One-click Keep File from the panel copies the compressed photo next to the original.
        panel.model.keepResults()
        #expect(try names(sandbox.folder) == ["image (GitHub Profile).jpg", "image.png", "store"])

        try await wait { windows.panels.isEmpty }
        #expect(quits == 1)
    }

    @Test func quickCompressUsesConfiguredPresetAndKeepSetting() async throws {
        defer { sandbox.remove() }
        let photo = try makePhoto(name: "headshot.png")
        sandbox.defaults.quickImageChoice = "mastodon-profile"
        sandbox.defaults.keepsFiles = true

        let windows = Windows(defaults: sandbox.defaults, pasteboard: sandbox.pasteboard, store: sandbox.store,
                              isOnScreen: false, quit: {})
        windows.quickConvert([photo])
        let panel = try #require(windows.panels.first)
        try await wait { panel.model.isSettled }

        #expect(!panel.model.hasTemporaryResults)
        #expect(try names(sandbox.folder) == ["headshot (Mastodon Profile).jpg", "headshot.png"])
        #expect(sandbox.copied.map(\.lastPathComponent) == ["headshot (Mastodon Profile).jpg"])
    }

    @Test func convertLinkWithKeepTrueSavesNextToFileWithoutChangingSettings() async throws {
        defer { sandbox.remove() }
        let photo = try makePhoto(name: "banner.png")
        let windows = Windows(defaults: sandbox.defaults, pasteboard: sandbox.pasteboard, store: sandbox.store,
                              isOnScreen: false, quit: {})
        var parts = URLComponents(string: "tinyclip://convert")!
        parts.queryItems = [
            URLQueryItem(name: "file", value: photo.path),
            URLQueryItem(name: "for", value: "github-profile"),
            URLQueryItem(name: "keep", value: "true"),
        ]
        windows.handle(parts.url!)
        let panel = try #require(windows.panels.first)
        try await wait { panel.model.isSettled }

        #expect(!sandbox.defaults.keepsFiles)
        #expect(try names(sandbox.folder) == ["banner (GitHub Profile).jpg", "banner.png"])
    }

    @Test func everyPhotoPresetHasALogo() {
        defer { sandbox.remove() }
        for id in Destination.imagePresetIDs where Logo.symbols[id] == nil {
            #expect(Logo.image(id, isDark: false) != nil, "Light logo missing for \(id)")
            #expect(Logo.image(id, isDark: true) != nil, "Dark logo missing for \(id)")
        }
    }
}
