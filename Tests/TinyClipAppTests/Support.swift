import AppKit
import SwiftUI
import Testing
@testable import TinyClipApp
@testable import TinyClipCore

/// The clips from scripts/make-clips.sh, in the folder named by TINYCLIP_CLIPS.
let clips = ProcessInfo.processInfo.environment["TINYCLIP_CLIPS"].map { URL(fileURLWithPath: $0) }

/// A private folder, clipboard and set of preferences for one test.
@MainActor
final class Sandbox {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tinyclip-\(UUID().uuidString)")
    let pasteboard = NSPasteboard(name: .init("tinyclip-tests-\(UUID().uuidString)"))
    let store: TemporaryStore
    let defaults: UserDefaults
    private let suite = "tinyclip-tests-\(UUID().uuidString)"

    init() throws {
        // The logos are only in the built app. Use the originals.
        Logo.folder = URL(filePath: #filePath).appending(path: "../../../App/Logos").standardizedFileURL
        store = TemporaryStore(folder: folder.appendingPathComponent("store"))
        defaults = UserDefaults(suiteName: suite)!
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func makeModel(preview: ResultPreview? = nil) -> JobModel {
        JobModel(defaults: defaults, pasteboard: pasteboard, store: store, preview: preview)
    }

    func clip(_ name: String, as newName: String? = nil) throws -> URL {
        let copy = folder.appendingPathComponent(newName ?? name)
        try FileManager.default.copyItem(at: clips!.appendingPathComponent(name), to: copy)
        return copy
    }

    var copied: [URL] { pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL] ?? [] }

    func remove() {
        try? FileManager.default.removeItem(at: folder)
        defaults.removePersistentDomain(forName: suite)
        pasteboard.releaseGlobally()
    }
}

extension JobModel {
    var isSettled: Bool { if case .failed = phase { true } else { phase == .finished } }
    /// True once a conversion is under way, and also when it is over already.
    var isPast: (Double) -> Bool { { self.isSettled || self.progress > $0 } }
}

func names(_ folder: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
}

/// Returns as soon as `done` is true. The limit is only there to end a test that hangs: on a busy Mac
/// a conversion that takes a second can take minutes. Wait for something that stays true, because
/// a busy Mac can also skip past a short-lived state between two looks.
@MainActor
func wait(sourceLocation: SourceLocation = #_sourceLocation, until done: () -> Bool) async throws {
    let end = ContinuousClock.now + .seconds(300)
    while !done() {
        try #require(ContinuousClock.now < end, "Timed out waiting.", sourceLocation: sourceLocation)
        try await Task.sleep(for: .milliseconds(20))
    }
}

/// Looks like the front window without being on the screen.
private final class KeyWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}

/// Saves pictures of a view, light and dark, in the folder named by TINYCLIP_SHOTS.
@MainActor
func shoot(_ view: some View, _ name: String, isKey: Bool = true,
           appearances: [(String, NSAppearance.Name)] = [("light", .aqua), ("dark", .darkAqua)]) throws {
    guard let shots = ProcessInfo.processInfo.environment["TINYCLIP_SHOTS"] else { return }
    for (suffix, appearance) in appearances {
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)).environment(\.appearsActive, isKey))
        let type = isKey ? KeyWindow.self : NSWindow.self
        let window = type.init(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        window.setContentSize(host.fittingSize)
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width * 2), pixelsHigh: Int(host.bounds.height * 2),
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        bitmap.size = host.bounds.size
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!
            .write(to: URL(fileURLWithPath: shots).appendingPathComponent("\(name)-\(suffix).png"))
    }
}
