import AppKit
import SwiftUI
import Testing
@testable import TinyClipApp
@testable import TinyClipCore

/// Drives the app through `Windows.handle`, which is where `tinyclip://` links arrive. Nothing is shown on screen.
@MainActor @Suite(.enabled(if: clips != nil), .serialized)
final class WindowsTests {
    let sandbox: Sandbox
    let windows: Windows
    private let quits = Counter()

    final class Counter { var count = 0 }

    init() throws {
        let sandbox = try Sandbox(), quits = quits
        self.sandbox = sandbox
        windows = Windows(defaults: sandbox.defaults, pasteboard: sandbox.pasteboard, store: sandbox.store,
                          isOnScreen: false, quit: { quits.count += 1 })
    }

    func link(_ action: String, _ files: [URL], _ rest: String = "") -> URL {
        var parts = URLComponents(string: "tinyclip://\(action)")!
        parts.queryItems = files.map { URLQueryItem(name: "file", value: $0.path) }
        return URL(string: parts.string! + rest)!
    }

    @Test func convertsQuietlyThenGoesAway() async throws {
        defer { sandbox.remove() }
        windows.handle(link("convert", [try sandbox.clip("hdr0.mov", as: "a & b +100%.mov")], "&for=discord"))
        let panel = try #require(windows.panels.first)
        panel.linger = 0.4
        var isPointerInside = true
        panel.isPointerInside = { isPointerInside }
        #expect(windows.jobs.isEmpty && !panel.canBecomeKey && !panel.canBecomeMain && !panel.isVisible)
        #expect(panel.styleMask.contains(.nonactivatingPanel) && !panel.hidesOnDeactivate)

        try await wait { panel.model.isPast(0.2) }
        try shoot(PanelView(model: panel.model, close: {}), "panel-converting", isKey: false)
        let working = panel.fittingSize
        try await wait { panel.model.isSettled }
        try shoot(PanelView(model: panel.model, close: {}), "panel-finished", isKey: false)
        #expect(panel.fittingSize == working)
        #expect(sandbox.copied.map(\.lastPathComponent) == ["a & b +100% (Discord).mp4"])
        #expect(sandbox.store.contains(sandbox.copied[0]))
        #expect(sandbox.defaults.lastChoice == "discord")

        // It stays while the pointer is on it.
        try await Task.sleep(for: .seconds(1.2))
        #expect(windows.panels.count == 1 && quits.count == 0)
        isPointerInside = false
        try await wait { windows.panels.isEmpty }
        #expect(quits.count == 1)
        #expect(FileManager.default.fileExists(atPath: sandbox.copied[0].path))
    }

    @Test func quickConvertUsesLastVideoChoiceAndBypassesChooser() async throws {
        defer { sandbox.remove() }
        sandbox.defaults.lastChoice = "discord"
        windows.quickConvert([try sandbox.clip("hdr0.mov")])
        let panel = try #require(windows.panels.first)
        #expect(windows.jobs.isEmpty)
        try await wait { panel.model.isSettled }
        #expect(sandbox.copied.map(\.lastPathComponent) == ["hdr0 (Discord).mp4"])
        #expect(sandbox.store.contains(sandbox.copied[0]))
    }

    @Test func asksInAWindowWhenTheResultWouldBeUnusable() async throws {
        defer { sandbox.remove() }
        windows.handle(link("convert", [try sandbox.clip("long.mp4")], "&max=5"))
        try await wait { !windows.jobs.isEmpty }
        let model = windows.jobs[0].model
        #expect(windows.panels.isEmpty && quits.count == 0)
        #expect(model.phase == .choosing && model.convertTitle == "Convert Anyway")
        #expect(model.selection == JobModel.custom && model.customMegabytes == 5)
        #expect(sandbox.copied.isEmpty && !FileManager.default.fileExists(atPath: sandbox.store.folder.path))
        // Declined, so it isn't a destination that was used.
        #expect(sandbox.defaults.lastChoice == nil)
    }

    @Test func copiesTheOriginalWhenItAlreadyFits() async throws {
        defer { sandbox.remove() }
        let original = try sandbox.clip("long.mp4")
        windows.handle(link("convert", [original], "&max=500"))
        let model = windows.panels[0].model
        try await wait { model.isSettled }
        #expect(model.usedOriginals && !model.hasTemporaryResults)
        #expect(sandbox.copied.map(\.path) == [original.path])
        #expect(try names(sandbox.folder) == ["long.mp4"])
        try shoot(PanelView(model: model, close: {}), "panel-already-fits", isKey: false)
    }

    @Test func severalJobsRunSideBySide() async throws {
        defer { sandbox.remove() }
        let first = link("convert", [try sandbox.clip("hdr0.mov")], "&max=5")
        let second = link("convert", [try sandbox.clip("hdr portrait.mov")], "&max=6")
        windows.handle(first)
        windows.handle(second)
        let panels = windows.panels
        #expect(panels.count == 2 && !panels[0].frame.intersects(panels[1].frame) && !panels[0].frame.isEmpty)
        #expect(panels[0].frame.size == panels[1].frame.size)

        try await wait { panels.allSatisfy(\.model.isSettled) }
        // The clipboard holds one job at a time. The other one says so, and can copy its file again.
        let replaced = try #require(panels.first { !$0.model.isOnClipboard }).model
        #expect(panels.filter(\.model.isOnClipboard).count == 1)
        #expect(panels[0].fittingSize == panels[1].fittingSize)
        try shoot(PanelView(model: replaced, close: {}), "panel-replaced", isKey: false)
        replaced.copyResults()
        #expect(sandbox.copied == replaced.results)

        panels[0].dismiss()
        #expect(quits.count == 0)
        panels[1].dismiss()
        #expect(quits.count == 1)
    }

    @Test func cancellingCleansUpAndQuittingWaitsForIt() async throws {
        defer { sandbox.remove() }
        windows.handle(link("convert", [try sandbox.clip("noisy.mov")], "&max=25"))
        let panel = windows.panels[0]
        try await wait { panel.model.isPast(0) }
        panel.dismiss()
        #expect(windows.isIdle && quits.count == 1)
        await windows.stopEverything()
        #expect(panel.model.phase == .choosing)
        #expect(try names(sandbox.store.folder).isEmpty && sandbox.copied.isEmpty)
    }

    @Test func aWindowDoesNotQuitTheAppUnderARunningPanel() async throws {
        defer { sandbox.remove() }
        windows.handle(link("convert", [try sandbox.clip("noisy.mov")], "&max=25"))
        let window = windows.open([])
        window.close()
        #expect(windows.jobs.isEmpty && quits.count == 0)
        windows.panels[0].dismiss()
        #expect(quits.count == 1)
        await windows.stopEverything()
    }

    @Test func problemsStayUntilDismissed() async throws {
        defer { sandbox.remove() }
        windows.handle(URL(string: "tinyclip://convert?file=/a.mov&max=lots")!)
        windows.handle(link("convert", [sandbox.folder.appendingPathComponent("gone.mov")], "&for=email"))
        let panels = windows.panels
        panels.forEach { $0.linger = 0.1 }
        try await wait { panels.allSatisfy { if case .failed = $0.model.phase { true } else { false } } }
        try shoot(PanelView(model: panels[0].model, close: {}), "panel-bad-link", isKey: false)
        try shoot(PanelView(model: panels[1].model, close: {}), "panel-failed", isKey: false)
        try await Task.sleep(for: .seconds(0.5))
        #expect(windows.panels.count == 2 && windows.jobs.isEmpty && sandbox.copied.isEmpty)
    }

    @Test func aFileThatCannotBeReadIsStillMentionedAtTheEnd() async throws {
        defer { sandbox.remove() }
        windows.handle(link("convert", [try sandbox.clip("tiny.mkv"), try sandbox.clip("hdr0.mov")], "&max=5"))
        let model = windows.panels[0].model
        try await wait { model.isSettled }
        #expect(model.results.count == 1 && model.problems.count == 1)
        try shoot(PanelView(model: model, close: {}), "panel-partial", isKey: false)
    }

    @Test func openShowsTheChooser() async throws {
        defer { sandbox.remove() }
        windows.handle(link("open", [try sandbox.clip("hdr0.mov"), try sandbox.clip("silent.mov")]))
        #expect(windows.panels.isEmpty && windows.jobs.count == 1)
        let window = windows.jobs[0]
        try await wait { window.model.phase == .choosing }
        #expect(window.model.videos.count == 2 && window.title == "2 videos" && sandbox.copied.isEmpty)
    }

    @Test func arrowsAndReturnChooseADestination() async throws {
        defer { sandbox.remove() }
        sandbox.defaults.lastChoice = "discord"
        let window = windows.open([try sandbox.clip("hdr0.mov")])
        try await wait { window.model.phase == .choosing }
        #expect(window.model.selection == "discord")
        window.layoutIfNeeded()
        let top = window.frame.maxY
        press(NSLeftArrowFunctionKey, 123, in: window)
        press(NSLeftArrowFunctionKey, 123, in: window)
        #expect(window.model.selection == "email")
        press(NSRightArrowFunctionKey, 124, in: window)
        #expect(window.model.selection == JobModel.choices[1])
        press(Int(UnicodeScalar("1").value), 18, in: window)
        #expect(window.model.selection == "email")
        window.model.selection = "whatsapp"
        // Return works once SwiftUI has updated the button.
        try await wait {
            if window.model.phase == .choosing { press(13, 36, in: window) }
            return window.model.phase != .choosing
        }
        #expect(window.model.destination == Destination.presets["whatsapp"])
        try await wait { window.model.isSettled }
        window.layoutIfNeeded()
        #expect(window.frame.maxY == top, "The title bar should stay where it is when the window shrinks")
        #expect(sandbox.makeModel().selection == "whatsapp")
    }

    @Test func destinationsHaveNamesForVoiceOver() async throws {
        defer { sandbox.remove() }
        // SwiftUI only describes its views once a screen reader has announced itself.
        NSApplication.shared.setValue(true, forKey: "accessibilityEnhancedUserInterface")
        defer { NSApplication.shared.setValue(false, forKey: "accessibilityEnhancedUserInterface") }
        let window = windows.open([try sandbox.clip("hdr0.mov")])
        try await wait { window.model.phase == .choosing }
        window.layoutIfNeeded()
        let content = try #require(window.contentView)
        try await wait { accessibilityLabels(in: content).contains("Size in megabytes") }
        let labels = accessibilityLabels(in: content)
        let presets = Destination.presetIDs.compactMap { Destination.presets[$0] }
        for name in presets.map({ "\($0.name), under \(sizeText($0.limitBytes))" }) + ["Custom size, under 25 MB", "Convert"] {
            #expect(labels.contains(name), "\(labels)")
        }
    }

    /// SwiftUI's elements answer the accessibility methods without declaring the protocol.
    private func accessibilityLabels(in element: NSObject) -> [String] {
        func read(_ key: String) -> Any? { element.responds(to: Selector(key)) ? element.value(forKey: key) : nil }
        let children = read("accessibilityChildren") as? [NSObject] ?? []
        return [read("accessibilityLabel") as? String].compactMap { $0 } + children.flatMap(accessibilityLabels)
    }

    @Test func theMenuBarConvertsForTheFrontWindow() throws {
        defer { sandbox.remove() }
        _ = NSApplication.shared
        let menu = makeMainMenu(target: AppDelegate())
        #expect(menu.items.map(\.title) == ["TinyClip", "File", "Edit", "Convert", "Window", "Help"])
        let items = menu.items.compactMap(\.submenu).flatMap(\.items)
        let shortcuts = items.filter { !$0.keyEquivalent.isEmpty }.map { "\($0.keyEquivalentModifierMask.rawValue)\($0.keyEquivalent)" }
        #expect(Set(shortcuts).count == shortcuts.count)
        #expect(items.first { $0.title == "Settings…" }?.keyEquivalent == ",")
        #expect(items.filter { $0.representedObject is String }.prefix(4).map(\.keyEquivalent) == ["1", "2", "3", "4"])
    }

    private func press(_ character: Int, _ code: UInt16, in window: NSWindow) {
        let text = String(UnicodeScalar(character)!)
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                     windowNumber: window.windowNumber, context: nil, characters: text,
                                     charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
        if !window.performKeyEquivalent(with: event) { window.sendEvent(event) }
    }
}
