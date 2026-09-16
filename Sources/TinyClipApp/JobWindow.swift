import AppKit
import Carbon.HIToolbox
import SwiftUI

/// The window for one job. The arrow keys move between its destinations, and 1 to 9 pick one.
final class JobWindow: AppWindow {
    let model: JobModel

    init(model: JobModel) {
        self.model = model
        let closer = Closer()
        super.init(title: "TinyClip", styleMask: [.titled, .closable, .miniaturizable],
                   content: JobView(model: model, close: { closer.window?.close() }))
        closer.window = self
        // The content starts with the video's name. The title is still used by the Window menu and VoiceOver.
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        updateTitle()
    }

    /// The content needs a way to close the window before there is one.
    private final class Closer { weak var window: NSWindow? }

    func updateTitle() { title = model.phase == .empty ? "TinyClip" : model.name }

    /// The chooser is wider than the other stages. The window grows and shrinks around its middle, and stays on the screen.
    override func setFrame(_ frame: NSRect, display: Bool) {
        var frame = frame
        if isVisible, frame.width != self.frame.width, frame.minX == self.frame.minX {
            frame.origin.x = (self.frame.midX - frame.width / 2).rounded()
            if let area = screen?.visibleFrame {
                frame.origin.x = max(min(frame.minX, area.maxX - frame.width), area.minX)
                frame.origin.y = max(frame.minY, area.minY)
            }
        }
        super.setFrame(frame, display: display)
    }

    override func keyDown(with event: NSEvent) {
        switch Int(event.keyCode) {
        case kVK_LeftArrow: model.moveSelection(.left)
        case kVK_RightArrow: model.moveSelection(.right)
        case kVK_UpArrow: model.moveSelection(.up)
        case kVK_DownArrow: model.moveSelection(.down)
        default:
            let hasModifiers = !event.modifierFlags.isDisjoint(with: [.command, .option, .control])
            if !hasModifiers, model.phase == .choosing, let number = event.characters.flatMap(Int.init),
               (1...9).contains(number), number <= JobModel.choices.count {
                model.selection = JobModel.choices[number - 1]
            } else {
                super.keyDown(with: event)
            }
        }
    }
}
