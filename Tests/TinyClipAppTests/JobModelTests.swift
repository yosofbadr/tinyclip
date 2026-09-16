import AppKit
import SwiftUI
import Testing
@testable import TinyClipApp
@testable import TinyClipCore

@MainActor @Suite(.enabled(if: clips != nil), .serialized)
struct JobModelTests {
    let sandbox: Sandbox
    let model: JobModel
    var folder: URL { sandbox.folder }
    var store: TemporaryStore { sandbox.store }
    var pasteboard: NSPasteboard { sandbox.pasteboard }

    init() throws {
        sandbox = try Sandbox()
        model = sandbox.makeModel()
    }

    func clip(_ name: String) throws -> URL { try sandbox.clip(name) }
    func shoot(_ name: String) throws { try TinyClipAppTests.shoot(JobView(model: model), name) }

    @Test func convertsAndCopiesTheResult() async throws {
        defer { sandbox.remove() }
        try shoot("window-empty")
        try TinyClipAppTests.shoot(DropZone(model: model, isTargeted: true).padding(24).frame(width: 400), "window-empty-targeted")
        model.load([try clip("hdr portrait.mov")])
        try shoot("window-loading")
        try await wait { model.phase == .choosing }
        try shoot("window-choosing")
        try await wait { !model.preview.isLoading }
        #expect(model.preview.original != nil && model.preview.result != nil)
        try shoot("window-choosing-preview")
        model.selection = JobModel.custom
        try shoot("window-choosing-custom")
        model.selection = "email"
        model.convert(for: Destination.presets["discord"]!)
        try await wait { model.isPast(0.2) }
        try shoot("window-converting")
        try await wait { model.isSettled }
        try shoot("window-finished")
        let copied = pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL]
        #expect(copied?.map(\.lastPathComponent) == ["hdr portrait (Discord).mp4"])
        #expect(store.contains(copied![0]))
        #expect(try names(folder) == ["hdr portrait.mov", "store"])
        #expect(model.resultBytes <= 20_000_000)
        #expect(try Data(contentsOf: copied![0], options: .mappedIfSafe).count == Int(model.resultBytes))

        // Deciding to keep it afterwards leaves the clipboard's copy in place.
        model.keepResults()
        try shoot("window-kept")
        #expect(!model.hasTemporaryResults && model.problems.isEmpty)
        #expect(try names(folder) == ["hdr portrait (Discord).mp4", "hdr portrait.mov", "store"])
        #expect(FileManager.default.fileExists(atPath: copied![0].path))

        // Expiry removes the app's copy only.
        store.deleteExpired(after: .day, now: Date().addingTimeInterval(Lifetime.day.seconds - 600))
        #expect(try names(store.folder).count == 1)
        store.deleteExpired(after: .day, now: Date().addingTimeInterval(Lifetime.day.seconds + 600))
        #expect(try names(store.folder).isEmpty)
        #expect(try names(folder) == ["hdr portrait (Discord).mp4", "hdr portrait.mov", "store"])
    }

    @Test func keepSettingSavesBesideTheOriginal() async throws {
        defer { sandbox.remove() }
        sandbox.defaults.keepsFiles = true
        model.load([try clip("hdr0.mov")])
        try await wait { model.phase == .choosing }
        model.convert(for: Destination(megabytes: 5))
        try await wait { model.isSettled }
        #expect(try names(folder).count == 2 && !names(folder).contains("store"))
        #expect(!model.hasTemporaryResults)
    }

    @Test func cancelLeavesOnlyTheOriginal() async throws {
        defer { sandbox.remove() }
        model.load([try clip("noisy.mov")])
        try await wait { model.phase == .choosing }
        model.convert(for: Destination(megabytes: 25))
        try await wait { model.isPast(0) }
        model.cancel()
        try await wait { model.phase == .choosing }
        #expect(try names(folder) == ["noisy.mov", "store"])
        #expect(try names(store.folder).isEmpty)
        #expect(pasteboard.pasteboardItems?.isEmpty ?? true)
    }

    @Test func badFileInABatchDoesNotStopTheRest() async throws {
        defer { sandbox.remove() }
        model.load([try clip("tiny.mkv"), try clip("hdr0.mov"), try clip("silent.mov")])
        try await wait { model.phase == .choosing }
        #expect(model.videos.count == 2 && model.problems.count == 1)
        try shoot("window-batch")
        model.convert(for: Destination(megabytes: 5))
        try await wait { model.isSettled }
        #expect(model.results.count == 2, "\(model.problems.map(\.text))")
    }

    @Test func unreadableFileExplainsWhy() async throws {
        defer { sandbox.remove() }
        model.load([try clip("tiny.mkv")])
        try await wait { if case .failed = model.phase { true } else { false } }
        #expect(model.failureTitle == "Can't open tiny.mkv")
        try shoot("window-failed")
    }

    @Test func longVideoIsMarkedTooLong() async throws {
        defer { sandbox.remove() }
        model.load([try clip("long.mp4")])
        try await wait { model.phase == .choosing }
        #expect(model.forecast(for: Destination.presets["email"]!)?.verdict == .unusable)
        #expect(model.forecast(for: Destination(megabytes: 500))?.alreadyFits == true)
        #expect(model.convertTitle == "Convert Anyway")
        try await wait { !model.preview.isLoading }
        try shoot("window-long")
    }

    @Test func longNamesAndLongBatchesStillFit() async throws {
        defer { sandbox.remove() }
        let name = "Screen Recording 2026-09-22 at 14.03.27 (final version, reviewed by everyone on the team, with captions and the new ending).mov"
        model.load([try sandbox.clip("hdr0.mov", as: name)])
        try await wait { model.phase == .choosing }
        try await wait { !model.preview.isLoading }
        try shoot("window-names")
        model.convert(for: Destination(megabytes: 5))
        try await wait { model.isSettled }
        try TinyClipAppTests.shoot(PanelView(model: model, close: {}), "panel-names", isKey: false)

        let batch = sandbox.makeModel()
        batch.load(try (1...30).map { try sandbox.clip("tiny.mkv", as: "clip \($0).mkv") } + [try clip("silent.mov")])
        try await wait { batch.phase == .choosing }
        #expect(batch.problems.count == 30)
        #expect(summary(of: batch.problems).components(separatedBy: "\n").count == 4)
        let height = NSHostingView(rootView: JobView(model: batch)).fittingSize.height
        #expect(height < 640, "Taller than a small laptop screen can show")
        try TinyClipAppTests.shoot(JobView(model: batch), "window-long-batch")
    }
}
