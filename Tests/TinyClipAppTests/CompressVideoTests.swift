import AppIntents
import Testing
@testable import TinyClipApp
@testable import TinyClipCore

/// The Shortcuts action, without Shortcuts.
@MainActor @Suite(.enabled(if: clips != nil))
struct CompressVideoTests {
    let sandbox: Sandbox
    init() throws { sandbox = try Sandbox() }

    private func action(_ video: IntentFile, megabytes: Double? = nil) throws -> CompressVideo {
        let action = CompressVideo()
        action.video = video
        action.destination = try #require(DestinationQuery().defaultResult())
        action.megabytes = megabytes
        return action
    }

    @Test func passesOnASmallerFile() async throws {
        defer { sandbox.remove() }
        let result = try await action(IntentFile(fileURL: sandbox.clip("hdr0.mov")), megabytes: 5).compress(in: sandbox.store)
        let url = try #require(result.fileURL)
        #expect(sandbox.store.contains(url) && url.lastPathComponent == "hdr0 (5 MB).mp4")
        #expect(try TinyClip.fileSize(url) <= 5_000_000)
        #expect(sandbox.copied.isEmpty)
    }

    @Test func passesOnAVideoThatFits() async throws {
        defer { sandbox.remove() }
        let original = try sandbox.clip("long.mp4")
        let result = try await action(IntentFile(fileURL: original), megabytes: 500).compress(in: sandbox.store)
        #expect(result.fileURL == original)
    }

    @Test func saysWhatIsWrong() async throws {
        defer { sandbox.remove() }
        // Only data, as when another action made the video.
        let video = IntentFile(data: Data("not a video".utf8), filename: "notes.mov")
        let error = await #expect(throws: ActionError.self) { try await action(video).compress(in: sandbox.store) }
        #expect(error?.message.hasPrefix("Can't shrink notes.mov. ") == true)
    }

    @Test func offersEveryPreset() {
        defer { sandbox.remove() }
        #expect(DestinationQuery().suggestedEntities().map(\.id) == Destination.presetIDs)
        #expect(DestinationQuery().entities(for: ["discord", "gone"]).map(\.id) == ["discord"])
    }

    @Test func theAppStaysOpenForAnActionThenQuits() async throws {
        defer { sandbox.remove() }
        var quits = 0
        let windows = Windows(defaults: sandbox.defaults, pasteboard: sandbox.pasteboard, store: sandbox.store,
                              isOnScreen: false, quit: { quits += 1 })
        windows.actionLinger = 0.1
        await windows.runAction {
            #expect(!windows.isIdle)
            windows.open([]).close()
            #expect(quits == 0)
        }
        try await wait { quits == 1 }
    }
}
