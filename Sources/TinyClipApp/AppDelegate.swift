import AppKit
import TinyClipCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    let windows: Windows

    override init() {
        // End-to-end tests pass `-pasteboardName` so they don't replace the real clipboard.
        let pasteboard = UserDefaults.standard.string(forKey: "pasteboardName").map { NSPasteboard(name: .init($0)) }
        windows = Windows(pasteboard: pasteboard ?? .general)
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMainMenu(target: self)
        NSApp.servicesProvider = self
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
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

    /// The Finder right-click item that opens the chooser. The name must match NSMessage in Info.plist.
    @objc func compressVideo(_ pasteboard: NSPasteboard, userData: String,
                            error: AutoreleasingUnsafeMutablePointer<NSString>) {
        let urls = serviceURLs(from: pasteboard)
        guard !urls.isEmpty else {
            error.pointee = "No video or photo was selected."
            return
        }
        windows.open(urls)
    }

    /// The Finder right-click item that converts immediately without opening the chooser.
    /// The name must match NSMessage in Info.plist.
    @objc func quickCompress(_ pasteboard: NSPasteboard, userData: String,
                             error: AutoreleasingUnsafeMutablePointer<NSString>) {
        let urls = serviceURLs(from: pasteboard)
        guard !urls.isEmpty else {
            error.pointee = "No video or photo was selected."
            return
        }
        windows.quickConvert(urls)
    }

    private func serviceURLs(from pasteboard: NSPasteboard) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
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
    @objc func openAbout() { showAboutPanel() }
    @objc func openWebsite() { NSWorkspace.shared.open(URL(string: "https://github.com/yosofbadr/tinyclip")!) }

    @objc func convertForChoice(_ item: NSMenuItem) {
        guard let (model, _, destination) = target(of: item) else { return }
        // Choosing it a second time means yes.
        let isConfirmed = model.destination(for: model.selection) == destination || !model.needsConfirmation(for: destination)
        model.select(destination)
        if isConfirmed { model.convert(for: destination) }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard item.action == #selector(convertForChoice(_:)) else { return true }
        guard let (_, choice, destination) = target(of: item) else {
            if let defaultChoice = item.representedObject as? String {
                item.title = Destination.presets[defaultChoice].map { "For \($0.name)" } ?? "Custom Size"
            }
            return false
        }
        item.title = choice == JobModel.custom ? "Custom Size" : "For \(destination.name)"
        return true
    }

    /// The front window's job and the destination this item stands for, if it can start now.
    private func target(of item: NSMenuItem) -> (JobModel, String, Destination)? {
        guard let model = (NSApp.keyWindow as? JobWindow)?.model, model.phase == .choosing else { return nil }
        let choice: String
        if model.choices.indices.contains(item.tag) {
            choice = model.choices[item.tag]
        } else if let given = item.representedObject as? String {
            choice = given
        } else {
            return nil
        }
        guard let destination = model.destination(for: choice) else { return nil }
        return (model, choice, destination)
    }
}
