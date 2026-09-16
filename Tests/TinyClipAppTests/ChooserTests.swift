import AppKit
import SwiftUI
import Testing
@testable import TinyClipApp
@testable import TinyClipCore

@MainActor @Suite(.enabled(if: clips != nil), .serialized)
struct ChooserTests {
    let sandbox: Sandbox

    init() throws { sandbox = try Sandbox() }

    /// Counts the encodes a preview asked for.
    final class Encodes { var plans: [Plan] = [] }

    private func model(_ clip: String, delay: Duration = .zero, encodes: Encodes) async throws -> JobModel {
        let preview = ResultPreview(delay: delay) { _, source, plan, _ in
            encodes.plans.append(plan)
            return try blank(source.width, source.height)
        }
        let model = sandbox.makeModel(preview: preview)
        model.load([try sandbox.clip(clip)])
        try await wait { model.phase == .choosing }
        return model
    }

    @Test func aPlanIsOnlyEncodedOnce() async throws {
        defer { sandbox.remove() }
        let encodes = Encodes()
        let model = try await model("hdr0.mov", encodes: encodes)
        model.select(Destination(megabytes: 5))
        try await wait { model.preview.result != nil && !model.preview.isLoading }
        let before = encodes.plans.count
        model.select(Destination(megabytes: 2))
        #expect(model.preview.result == nil && model.preview.original != nil && model.preview.isLoading)
        try await wait { !model.preview.isLoading }
        model.select(Destination(megabytes: 5))
        #expect(model.preview.result != nil && !model.preview.isLoading)
        #expect(encodes.plans.count == before + 1)
    }

    @Test func movingAcrossTilesOnlyEncodesTheLast() async throws {
        defer { sandbox.remove() }
        let encodes = Encodes()
        let model = try await model("hdr0.mov", delay: .milliseconds(300), encodes: encodes)
        for size in [2.0, 3, 4, 5] { model.select(Destination(megabytes: size)) }
        try await wait { !model.preview.isLoading }
        #expect(encodes.plans == [TinyClip.plan(model.videos[0].source, limitBytes: 5_000_000)])
    }

    @Test func hoveringShowsATileWithoutSelectingIt() async throws {
        defer { sandbox.remove() }
        let model = try await model("hdr0.mov", encodes: Encodes())
        model.selection = "email"
        model.hovered = "whatsapp"
        #expect(model.shownChoice == "whatsapp" && model.selection == "email")
        model.hovered = nil
        #expect(model.shownChoice == "email")
    }

    @Test func convertingStopsThePreview() async throws {
        defer { sandbox.remove() }
        let encodes = Encodes()
        let model = try await model("noisy.mov", delay: .seconds(60), encodes: encodes)
        model.convert(for: Destination(megabytes: 5))
        #expect(!model.preview.isLoading)
        await model.stop()
        #expect(encodes.plans.isEmpty)
    }

    @Test func aPreviewThatFailsKeepsTheOriginal() async throws {
        defer { sandbox.remove() }
        let model = sandbox.makeModel(preview: ResultPreview(delay: .zero) { _, _, _, _ in throw TinyClipError("No.") })
        model.load([try sandbox.clip("hdr0.mov")])
        try await wait { model.phase == .choosing }
        model.select(Destination(megabytes: 5))
        try await wait { !model.preview.isLoading }
        #expect(model.preview.hasFailed && model.preview.original != nil && model.preview.result == nil)
        try shoot(JobView(model: model), "window-preview-failed")
    }

    @Test func arrowsMoveThroughTheGrid() async throws {
        defer { sandbox.remove() }
        let model = try await model("hdr0.mov", encodes: Encodes())
        let last = JobModel.choices.count - 1, choices = JobModel.choices
        model.selection = choices[0]
        model.moveSelection(.left, columns: 2)
        model.moveSelection(.up, columns: 2)
        #expect(model.selection == choices[0])
        model.moveSelection(.down, columns: 2)
        #expect(model.selection == choices[2])
        model.selection = choices[last]
        model.moveSelection(.right, columns: 2)
        model.moveSelection(.down, columns: 2)
        #expect(model.selection == choices[last])
        // A short last row: down from above the gap lands on the last tile.
        model.selection = choices[last - 1]
        model.moveSelection(.down, columns: last)
        #expect(model.selection == choices[last])
    }

    @Test func everyServiceHasALogo() {
        defer { sandbox.remove() }
        for id in Destination.presetIDs where Logo.symbols[id] == nil {
            #expect(Logo.image(id, isDark: false) != nil, "App/Logos/\(id).svg is missing")
        }
    }
}

private func blank(_ width: Int, _ height: Int) throws -> CGImage {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    return try #require(context?.makeImage())
}
