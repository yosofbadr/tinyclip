import AppKit
import AVFoundation
import Foundation
import SwiftUI
import Testing
@testable import TinyClipApp
@testable import TinyClipCore

@MainActor @Suite(.serialized)
struct TelemetryTests {
    private final class RecordedRequests: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [URLRequest] = []

        func append(_ request: URLRequest) {
            lock.withLock { items.append(request) }
        }

        var all: [URLRequest] {
            lock.withLock { items }
        }
    }

    private func makePulse(
        defaults: UserDefaults,
        recorded: RecordedRequests,
        telemetryEnabled: Bool? = nil
    ) -> AppPulse {
        let pulse = AppPulse(
            config: AppPulseConfig(
                app: "tinyclip",
                processName: "TinyClip",
                defaultTelemetryEnabled: false
            ),
            userDefaults: defaults,
            transport: { request in
                recorded.append(request)
                let response = HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: nil
                )!
                return (Data(), response)
            },
            environment: [:]
        )
        if let telemetryEnabled {
            pulse.isTelemetryEnabled = telemetryEnabled
        }
        return pulse
    }

    @Test func sharedConfigDefaultsToOff() {
        #expect(AppPulse.shared.config.app == "tinyclip")
        #expect(AppPulse.shared.config.processName == "TinyClip")
        #expect(!AppPulse.shared.config.defaultTelemetryEnabled)
    }

    @Test func dailyActiveIsNoOpWhileTelemetryIsOff() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let recorded = RecordedRequests()
        let pulse = makePulse(defaults: sandbox.defaults, recorded: recorded)

        #expect(!pulse.isTelemetryEnabled)
        pulse.recordDailyActiveIfNeeded()
        await pulse.flush()
        #expect(recorded.all.isEmpty)

        pulse.isTelemetryEnabled = true
        pulse.recordDailyActiveIfNeeded()
        pulse.recordDailyActiveIfNeeded()
        await pulse.flush()
        #expect(recorded.all.count == 2)
    }

    @Test func coarseTelemetryHelpersStripPathsAndFilenames() {
        #expect(Telemetry.preset(for: Destination.presets["discord"]!) == "discord")
        #expect(Telemetry.preset(for: Destination(megabytes: 12)) == "custom")

        #expect(Telemetry.inputExtension(for: URL(fileURLWithPath: "/Users/user/Movies/private_clip.MOV")) == "mov")
        #expect(Telemetry.inputExtension(for: URL(fileURLWithPath: "/Users/user/Movies/no_extension")) == "none")
        #expect(Telemetry.inputExtension(forFilename: "demo.mp4") == "mp4")

        #expect(!Telemetry.hasQualityWarning(forecast: .good, result: .soft))
        #expect(Telemetry.hasQualityWarning(forecast: .poor, result: .soft))
        #expect(Telemetry.hasQualityWarning(forecast: .good, result: .unusable))

        let secretPath = "/Users/user/Movies/secret-file-name.mov"
        let fullDisk = NSError(
            domain: NSCocoaErrorDomain,
            code: NSFileWriteOutOfSpaceError,
            userInfo: [NSFilePathErrorKey: secretPath, NSLocalizedDescriptionKey: "Disk full for \(secretPath)"]
        )
        #expect(Telemetry.errorKind(for: fullDisk) == "disk_full")

        let sanitized = Telemetry.sanitizedError(fullDisk)
        #expect(!sanitized.localizedDescription.contains("secret-file-name"))
        #expect(!sanitized.localizedDescription.contains("/Users/user"))

        let summary = Telemetry.failureSummary(stage: "compress", preset: "email", inputExt: "mov", error: fullDisk)
        #expect(summary.contains("compress (email, mov)"))
        #expect(summary.contains("disk_full"))
        #expect(!summary.contains("secret-file-name"))
    }

    @Test func errorReportContextNeverIncludesFilenames() async throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let recorded = RecordedRequests()
        let pulse = makePulse(defaults: sandbox.defaults, recorded: recorded)
        let model = JobModel(defaults: sandbox.defaults, pasteboard: sandbox.pasteboard, store: sandbox.store, pulse: pulse)

        let missingA = sandbox.folder.appendingPathComponent("confidential-a.mov")
        let missingB = sandbox.folder.appendingPathComponent("confidential-b.mov")
        model.load([missingA, missingB])
        try await wait { if case .failed = model.phase { true } else { false } }

        let context = model.errorReportContext(fallback: "fallback")
        #expect(!context.contains("confidential-a"))
        #expect(!context.contains("confidential-b"))
        #expect(context.contains("file_missing"))
    }

    @Test func menuAndFeedbackWindowLifecycle() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        _ = NSApplication.shared
        let recorded = RecordedRequests()
        let pulse = makePulse(defaults: sandbox.defaults, recorded: recorded)

        let menu = makeMainMenu(target: AppDelegate(pulse: pulse))
        let helpItems = menu.items.first { $0.title == "Help" }?.submenu?.items ?? []
        let feedbackItem = try #require(helpItems.first { $0.title == "Send Feedback…" })
        #expect(feedbackItem.action == #selector(AppDelegate.openFeedback))

        var quits = 0
        let windows = Windows(
            defaults: sandbox.defaults,
            pasteboard: sandbox.pasteboard,
            store: sandbox.store,
            pulse: pulse,
            isOnScreen: false,
            quit: { quits += 1 }
        )
        windows.openFeedback()
        #expect(windows.feedback != nil && windows.hasWindow && !windows.isIdle)
        windows.feedback?.close()
        #expect(windows.feedback == nil && windows.isIdle && quits == 1)
    }

    @Test func failedViewsRenderCleanlyWithErrorReportButton() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let recorded = RecordedRequests()
        let pulse = makePulse(defaults: sandbox.defaults, recorded: recorded)
        let model = JobModel(defaults: sandbox.defaults, pasteboard: sandbox.pasteboard, store: sandbox.store, pulse: pulse)
        model.fail("TinyClip doesn't understand this link.")

        let jobHost = NSHostingView(rootView: JobView(model: model, close: {}))
        #expect(jobHost.fittingSize.width > 0 && jobHost.fittingSize.height > 0)

        let settingsHost = NSHostingView(rootView: SettingsView(store: sandbox.store, pulse: pulse).defaultAppStorage(sandbox.defaults))
        #expect(settingsHost.fittingSize.width > 0 && settingsHost.fittingSize.height > 0)
    }
}
