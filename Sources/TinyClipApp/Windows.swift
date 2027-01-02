import AppKit
import TinyClipCore
import SwiftUI

/// Every window and panel the app has open, and when it can quit.
@MainActor
final class Windows: NSObject, NSWindowDelegate {
    private(set) var jobs: [JobWindow] = []
    private(set) var panels: [JobPanel] = []
    private var settings: NSWindow?
    private(set) var feedback: NSWindow?
    private(set) var welcome: NSWindow?
    /// Work from closed windows that is still cleaning up.
    private var stopping: [Task<Void, Never>] = []
    /// How many Shortcuts actions are running. They have nothing to show, but the app can't quit under them.
    private var actions = 0
    /// How long the app waits for another action before it quits. A shortcut can run one for each of many videos.
    var actionLinger = 10.0

    private let defaults: UserDefaults
    private let pasteboard: NSPasteboard
    private let store: TemporaryStore
    private let pulse: AppPulse
    private let checkForUpdates: (@MainActor () -> Void)?
    /// Tests turn this off so nothing appears on the screen.
    private let isOnScreen: Bool
    private let quit: @MainActor () -> Void

    init(defaults: UserDefaults = .standard, pasteboard: NSPasteboard = .general, store: TemporaryStore = TemporaryStore(),
         pulse: AppPulse = .shared, isOnScreen: Bool = true, checkForUpdates: (@MainActor () -> Void)? = nil,
         quit: @escaping @MainActor () -> Void = Windows.terminate) {
        self.defaults = defaults
        self.pasteboard = pasteboard
        self.store = store
        self.pulse = pulse
        self.isOnScreen = isOnScreen
        self.checkForUpdates = checkForUpdates
        self.quit = quit
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(arrangePanels),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    /// Waits for the next turn of the run loop. Quitting waits for tasks on the main queue,
    /// and they can't run if `terminate` was called from one of them.
    private static func terminate() {
        NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0)
    }

    var hasWindow: Bool { !jobs.isEmpty || settings != nil || welcome != nil || feedback != nil }
    var isIdle: Bool { !hasWindow && panels.isEmpty && actions == 0 }

    /// Does what a `tinyclip://` link asks, or shows why it can't.
    func handle(_ link: URL) {
        do {
            switch try Request(link) {
            case .open(let files): open(files)
            case .convert(let files, let destination): convertQuietly(files, for: destination)
            }
        } catch {
            let model = makeModel()
            let panel = addPanel(for: model)
            model.fail(error.localizedDescription)
            show(panel)
        }
    }

    /// Shows the chooser, in a window that is still waiting for a video if there is one.
    @discardableResult
    func open(_ files: [URL]) -> JobWindow {
        let window = jobs.first { $0.model.phase == .empty } ?? addWindow(for: makeModel())
        window.model.load(files)
        show(window)
        return window
    }

    /// What to show when the user opens the app itself: the welcome the first time, then the window to drop a video on.
    func openFirst() {
        if defaults.hasSeenWelcome { open([]) } else { openWelcome() }
    }

    func openWelcome() {
        defaults.hasSeenWelcome = true
        let window = welcome ?? AppWindow(title: "Welcome to TinyClip", content: WelcomeView { [weak self] in self?.getStarted() })
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.delegate = self
        welcome = window
        show(window)
    }

    /// Opens the next window first, because closing the last one quits the app.
    private func getStarted() {
        if jobs.isEmpty { open([]) }
        welcome?.close()
    }

    func openSettings() {
        let content = SettingsView(
            store: store,
            pulse: pulse,
            showWelcome: { [weak self] in self?.openWelcome() },
            showFeedback: { [weak self] in self?.openFeedback() },
            checkForUpdates: checkForUpdates
        ).defaultAppStorage(defaults)
        let window = settings ?? AppWindow(title: "TinyClip Settings", content: content)
        window.delegate = self
        settings = window
        show(window)
    }

    func openFeedback(errorContext: String? = nil) {
        if let existing = feedback, errorContext == nil {
            show(existing)
            return
        }
        feedback?.close()
        let content = AppPulseFeedbackSheet(pulse: pulse, initialErrorContext: errorContext) { [weak self] in
            self?.feedback?.close()
        }
        let window = AppWindow(title: errorContext == nil ? "Send Feedback" : "Report Error", content: content)
        window.delegate = self
        feedback = window
        show(window)
    }

    /// Converts with only a panel to show for it.
    private func convertQuietly(_ files: [URL], for destination: Destination) {
        let model = makeModel()
        let panel = addPanel(for: model)
        model.load(files) { [weak self] in
            model.select(destination)
            // The result would look bad. The window shows how bad, and waits for a yes.
            if model.needsConfirmation(for: destination) {
                self?.moveToWindow(panel)
            } else {
                model.convert(for: destination)
            }
        }
        show(panel)
    }

    private func moveToWindow(_ panel: JobPanel) {
        let window = addWindow(for: panel.model)
        panels.removeAll { $0 === panel }
        panel.dismiss()
        show(window)
    }

    /// Runs work for Shortcuts. If Shortcuts opened the app, nobody can see it, so it quits by itself afterwards.
    func runAction<Value>(_ work: () async throws -> Value) async rethrows -> Value {
        actions += 1
        defer {
            actions -= 1
            Task {
                try? await Task.sleep(for: .seconds(actionLinger))
                if isIdle { quit() }
            }
        }
        return try await work()
    }

    /// Going back to the message to paste is the end of the job, so finished windows close themselves.
    func closeFinished() {
        for window in jobs where window.model.canCloseItself { window.close() }
    }

    /// Returns once nothing is running and every temporary file is cleaned up.
    func stopEverything() async {
        for model in models { await model.stop() }
        for task in stopping { await task.value }
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === settings { settings = nil }
        if window === welcome { welcome = nil }
        if window === feedback { feedback = nil }
        if let model = models(in: window).first { stopping.append(Task { await model.stop() }) }
        jobs.removeAll { $0 === window }
        panels.removeAll { $0 === window }
        // AppKit doesn't count panels when it looks for the last window, so the app decides for itself.
        if isIdle { quit() }
    }

    private var models: [JobModel] { jobs.map(\.model) + panels.map(\.model) }

    private func models(in window: NSWindow) -> [JobModel] {
        jobs.filter { $0 === window }.map(\.model) + panels.filter { $0 === window }.map(\.model)
    }

    private func makeModel() -> JobModel { JobModel(defaults: defaults, pasteboard: pasteboard, store: store, pulse: pulse) }

    private func addWindow(for model: JobModel) -> JobWindow {
        let window = JobWindow(model: model)
        window.delegate = self
        if let last = jobs.last {
            window.setFrameTopLeftPoint(last.cascadeTopLeft(from: NSPoint(x: last.frame.minX, y: last.frame.maxY)))
        }
        jobs.append(window)
        model.phaseChanged = { [weak self, weak window] model in
            window?.updateTitle()
            self?.phaseChanged(model)
            // One Dock bounce. Does nothing when TinyClip is already in front.
            if model.phase == .finished { NSApp?.requestUserAttention(.informationalRequest) }
        }
        window.updateTitle()
        return window
    }

    private func addPanel(for model: JobModel) -> JobPanel {
        let panel = JobPanel(
            model: model,
            sizeChanged: { [weak self] in self?.arrangePanels() },
            reportError: { [weak self] context in self?.openFeedback(errorContext: context) }
        )
        panel.delegate = self
        panels.append(panel)
        model.phaseChanged = { [weak self, weak panel] model in
            self?.phaseChanged(model)
            if model.phase == .finished { panel?.startCountdown() }
        }
        return panel
    }

    private func phaseChanged(_ model: JobModel) {
        switch model.phase {
        case .finished:
            // This job has just replaced whatever the others had copied.
            for other in models where other !== model { other.checkClipboard() }
            AccessibilityNotification.Announcement("\(model.name). \(model.copiedText)").post()
        case .failed(let message):
            AccessibilityNotification.Announcement(message).post()
        default:
            break
        }
    }

    @objc private func arrangePanels() {
        guard let screen = panels.first?.screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let area = screen.visibleFrame.insetBy(dx: PanelLayout.gap, dy: PanelLayout.gap)
        let frames = PanelLayout.arrange(panels.map { ($0.fittingSize, $0.place) }, in: area)
        for (panel, frame) in zip(panels, frames) where panel.place != frame.origin || panel.frame.size != frame.size {
            panel.setFrame(frame, display: true)
            panel.place = frame.origin
        }
    }

    private func show(_ window: NSWindow) {
        guard isOnScreen else { return }
        // TinyClip has no Dock icon or menu bar until it has a window. A quiet job doesn't need them.
        NSApp.setActivationPolicy(.regular)
        if NSApp.isHidden { NSApp.unhide(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Called once the panel has something in it, so it appears at the right size.
    private func show(_ panel: JobPanel) {
        arrangePanels()
        guard isOnScreen else { return }
        panel.appear()
        returnFocus()
    }

    /// Opening a link normally brings the app that handles it to the front. With only panels to show,
    /// TinyClip gives the front back. Hiding does that, and panels stay because they can't be hidden.
    func returnFocus() {
        guard NSApp.isActive, NSApp.activationPolicy() == .accessory, !hasWindow, !panels.isEmpty else { return }
        NSApp.hide(nil)
    }
}
