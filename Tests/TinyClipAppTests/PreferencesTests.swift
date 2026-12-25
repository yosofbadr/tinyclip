import AppKit
import SwiftUI
import Testing
@testable import TinyClipApp
@testable import TinyClipCore

@MainActor @Suite(.serialized)
struct PreferencesTests {
    @Test func settingsAreRemembered() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let defaults = sandbox.defaults
        #expect(!defaults.keepsFiles && defaults.temporaryLifetime == .day)
        defaults.keepsFiles = true
        defaults.temporaryLifetime = .week
        #expect(defaults.keepsFiles && defaults.temporaryLifetime == .week)
        // The Settings window binds to these by key, so an unknown value has to be harmless.
        defaults.set("fortnight", forKey: PreferenceKey.lifetime)
        #expect(defaults.temporaryLifetime == .day)
        #expect(sandbox.makeModel().lifetime == .day)
    }

    @Test func quickDestinationsFollowLastUsedOrPinnedPreset() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let defaults = sandbox.defaults
        #expect(defaults.quickDestination(for: .video) == Destination.presets["email"])
        #expect(defaults.quickDestination(for: .image) == Destination.imagePresets["github-profile"])

        defaults.setLastChoice("discord", for: .video)
        defaults.setLastChoice("mastodon-profile", for: .image)
        #expect(defaults.quickDestination(for: .video) == Destination.presets["discord"])
        #expect(defaults.quickDestination(for: .image) == Destination.imagePresets["mastodon-profile"])

        defaults.quickVideoChoice = "github"
        defaults.quickImageChoice = JobModel.custom
        defaults.setCustomMegabytes(0.8, for: .image)
        #expect(defaults.quickDestination(for: .video) == Destination.presets["github"])
        #expect(defaults.quickDestination(for: .image) == Destination(megabytes: 0.8))
    }

    @Test(arguments: Lifetime.allCases) func copiesAreDeletedAfterTheirLifetime(_ lifetime: Lifetime) throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        try sandbox.store.create()
        let file = sandbox.store.folder.appendingPathComponent("a.mp4")
        // Encoding may have started long before the file was finished. Only the finish counts.
        try Data([1]).write(to: file)
        try FileManager.default.setAttributes([.creationDate: Date().addingTimeInterval(-30 * 24 * 60 * 60)], ofItemAtPath: file.path)
        sandbox.store.deleteExpired(after: lifetime, now: Date().addingTimeInterval(lifetime.seconds - 60))
        #expect(FileManager.default.fileExists(atPath: file.path))
        sandbox.store.deleteExpired(after: lifetime, now: Date().addingTimeInterval(lifetime.seconds + 60))
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func settingsPicture() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        try shoot(SettingsView(store: sandbox.store).defaultAppStorage(sandbox.defaults), "settings")
    }
}
