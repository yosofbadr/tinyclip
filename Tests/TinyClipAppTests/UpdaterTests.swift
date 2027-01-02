import AppKit
import SwiftUI
import Testing
@testable import TinyClipApp

@MainActor
struct UpdaterTests {
    @Test func menuIncludesCheckForUpdatesAndSkipsUpdaterInTests() throws {
        _ = NSApplication.shared
        let delegate = AppDelegate()
        #expect(delegate.updaterController == nil)

        let menu = makeMainMenu(target: delegate)
        let appItems = menu.items.first { $0.title == "TinyClip" }?.submenu?.items ?? []
        let updateItem = try #require(appItems.first { $0.title == "Check for Updates…" })
        #expect(updateItem.action == #selector(AppDelegate.checkForUpdates))
        #expect(updateItem.target === delegate)
        #expect(!delegate.validateMenuItem(updateItem))
    }

    @Test func settingsRendersWithUpdateAction() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let host = NSHostingView(
            rootView: SettingsView(store: sandbox.store, checkForUpdates: {}).defaultAppStorage(sandbox.defaults)
        )
        #expect(host.fittingSize.width > 0 && host.fittingSize.height > 0)
    }
}
