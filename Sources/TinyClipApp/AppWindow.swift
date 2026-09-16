import AppKit
import Carbon.HIToolbox
import SwiftUI

/// A window that is as big as its SwiftUI content. Escape closes it.
class AppWindow: NSWindow {
    init(title: String, styleMask: StyleMask = [.titled, .closable], content: some View) {
        super.init(contentRect: .zero, styleMask: styleMask, backing: .buffered, defer: false)
        self.title = title
        isReleasedWhenClosed = false
        isRestorable = false
        let controller = NSHostingController(rootView: content)
        controller.sizingOptions = .preferredContentSize
        contentViewController = controller
        layoutIfNeeded()
        center()
    }

    override func keyDown(with event: NSEvent) {
        if Int(event.keyCode) == kVK_Escape { cancelOperation(nil) } else { super.keyDown(with: event) }
    }

    override func cancelOperation(_ sender: Any?) { performClose(sender) }
}
