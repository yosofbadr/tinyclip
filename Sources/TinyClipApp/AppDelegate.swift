import AppKit
import TinyClipCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    let pulse: AppPulse
    let windows: Windows

    init(pulse: AppPulse = .shared) {
        self.pulse = pulse
        // End-to-end tests pass `-pasteboardName` so they don't replace the real clipboard.
        let pasteboard = UserDefaults.standard.string(forKey: "pasteboardName").map { NSPasteboard(name: .init($0)) }
        windows = Windows(pasteboard: pasteboard ?? .general, pulse: pulse)
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMainMenu(target: self)
        NSApp.servicesProvider = self
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        pulse.recordDailyActiveIfNeeded()
        deleteExpiredCopies()
        Timer.scheduledTimer(timeInterval: 60 * 60, target: self, selector: #selector(deleteExpiredCopies),
                             userInfo: nil, repeats: true)
        // False when a link, a right-click in the Finder or a dropped file opened the app.
        let openedByUser = notification.userInfo?[NSApplication.launchIsDefaultUserInfoKey] as? Bool ?? true
        if openedByUser, windows.isIdle { windows.openFirst() }
    }

    @objc private func deleteExpiredCopies() {
        TemporaryStore().deleteExpired(after: UserDefaults.standard.temporaryLifetime)
    }

    /// The Finder right-click item. The name must match NSMessage in Info.plist.
    @objc func compressVideo(_ pasteboard: NSPasteboard, userData: String,
                            error: AutoreleasingUnsafeMutablePointer<NSString>) {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
        guard !urls.isEmpty else {
            error.pointee = "No video was selected."
            return
        }
        windows.open(urls)
    }

    /// Dropped files arrive here, and so do `tinyclip://` links.
    func application(_ application: NSApplication, open urls: [URL]) {
        let files = urls.filter(\.isFileURL)
        if !files.isEmpty { windows.open(files) }
        for link in urls where !link.isFileURL { windows.handle(link) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !windows.hasWindow { windows.open([]) }
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) { windows.returnFocus() }
    func applicationDidResignActive(_ notification: Notification) { windows.closeFinished() }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Wait for running conversions to delete their temporary files.
        Task {
            await windows.stopEverything()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    @objc func newWindow() { windows.open([]) }
    @objc func openVideos() { windows.open([]).model.isChoosingFiles = true }
    @objc func openSettings() { windows.openSettings() }
    @objc func openWelcome() { windows.openWelcome() }
    @objc func openFeedback() { windows.openFeedback() }
    @objc func openAbout() { showAboutPanel() }
    @objc func openWebsite() { NSWorkspace.shared.open(URL(string: "https://github.com/yosofbadr/tinyclip")!) }

    @objc func convertForChoice(_ item: NSMenuItem) {
        guard let (model, destination) = target(of: item) else { return }
        // Choosing it a second time means yes.
        let isConfirmed = model.destination(for: model.selection) == destination || !model.needsConfirmation(for: destination)
        model.select(destination)
        if isConfirmed { model.convert(for: destination) }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action != #selector(convertForChoice(_:)) || target(of: item) != nil
    }

    /// The front window's job and the destination this item stands for, if it can start now.
    private func target(of item: NSMenuItem) -> (JobModel, Destination)? {
        guard let model = (NSApp.keyWindow as? JobWindow)?.model, model.phase == .choosing,
              let choice = item.representedObject as? String, let destination = model.destination(for: choice) else { return nil }
        return (model, destination)
    }
}
