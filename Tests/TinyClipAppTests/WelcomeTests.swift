import AppKit
import SwiftUI
import Testing
@testable import TinyClipApp
@testable import TinyClipCore

@MainActor @Suite(.serialized)
struct WelcomeTests {
    @Test func welcomeComesFirstAndOnlyOnce() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        var quits = 0
        let windows = Windows(defaults: sandbox.defaults, pasteboard: sandbox.pasteboard, store: sandbox.store,
                              isOnScreen: false, quit: { quits += 1 })
        windows.openFirst()
        #expect(windows.welcome != nil && windows.jobs.isEmpty)
        windows.welcome?.close()
        #expect(windows.welcome == nil && quits == 1)
        windows.openFirst()
        #expect(windows.welcome == nil && windows.jobs.count == 1)
    }

    @Test func picture() throws {
        let icon = URL(filePath: #filePath).appending(path: "../../../App/AppIcon.png").standardizedFileURL
        NSApplication.shared.applicationIconImage = NSImage(contentsOf: icon)
        try shoot(WelcomeView {}, "welcome")
    }

    @Test func systemErrorsAreExplained() {
        let path = "/Users/someone/Movies/a.mov"
        let full = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError, userInfo: [NSFilePathErrorKey: path])
        #expect(explain(full).hasPrefix("The disk is full"))
        let wrapped = NSError(domain: "AVFoundationErrorDomain", code: -11800, userInfo: [NSUnderlyingErrorKey: full])
        #expect(explain(wrapped).hasPrefix("The disk is full"))
        let unknown = NSError(domain: "AVFoundationErrorDomain", code: -11800, userInfo: [NSLocalizedDescriptionKey: "Failed (-12780) \(path)"])
        #expect(!explain(unknown).contains("-12780") && !explain(unknown).contains(path))
        #expect(explain(TinyClipError("As written.")) == "As written.")
    }
}
