import AppKit
import SwiftUI

/// A floating panel for a job that was started without a window. It never takes the keyboard,
/// so the user can keep typing in the app they are in.
final class JobPanel: NSPanel {
    let model: JobModel
    /// How long the panel stays once the work is done.
    var linger = NSWorkspace.shared.isVoiceOverEnabled ? 30.0 : 6.0
    /// Where the panel was put, or nil until it has been.
    var place: CGPoint?
    lazy var isPointerInside: () -> Bool = { [unowned self] in frame.contains(NSEvent.mouseLocation) }
    private var countdown: Task<Void, Never>?

    init(model: JobModel, sizeChanged: @escaping () -> Void, reportError: ((String) -> Void)? = nil) {
        self.model = model
        super.init(contentRect: .zero, styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        title = "TinyClip"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        isMovable = false
        isFloatingPanel = true
        hidesOnDeactivate = false
        canHide = false
        allowsToolTipsWhenApplicationIsInactive = true
        // Above other apps' windows, on every space, and beside an app in full screen.
        collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        animationBehavior = .none

        let material = NSVisualEffectView()
        material.material = .popover
        material.state = .active
        let content = FirstClickHostingView(rootView: PanelView(model: model, close: { [weak self] in self?.dismiss() }, reportError: reportError)
            .onGeometryChange(for: CGSize.self, of: \.size) { _ in
                // This can come in the middle of layout, when the content can't be measured yet.
                DispatchQueue.main.async(execute: sizeChanged)
            })
        content.safeAreaRegions = []
        content.autoresizingMask = [.width, .height]
        material.addSubview(content)
        contentView = material
        hostingView = content
    }

    private var hostingView: NSView?

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    var fittingSize: CGSize { hostingView?.fittingSize ?? .zero }

    func appear() {
        alphaValue = 0
        orderFrontRegardless()
        NSAnimationContext.runAnimationGroup {
            $0.duration = 0.2
            animator().alphaValue = 1
        }
    }

    func dismiss() {
        countdown?.cancel()
        guard isVisible else { return close() }
        NSAnimationContext.runAnimationGroup {
            $0.duration = 0.2
            animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.close() }
        }
    }

    /// Goes away after a while, starting over whenever the user is pointing at the panel or dragging from it.
    func startCountdown() {
        countdown?.cancel()
        countdown = Task { [weak self] in
            var waited = 0.0
            while let self, waited < linger {
                let step = min(0.5, linger)
                try? await Task.sleep(for: .seconds(step))
                if Task.isCancelled { return }
                waited = isPointerInside() || model.isDragging ? 0 : waited + step
            }
            self?.dismiss()
        }
    }
}

/// The panel is never the key window, so every click in it is a first click.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
