import AppKit
import SwiftUI
import TinyClipCore

struct Thumbnail: View {
    let image: NSImage?
    var kind: MediaKind = .video

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: kind == .image ? "photo" : "film").font(.title3).foregroundStyle(.secondary)
            }
        }
        .frame(width: 64, height: 48)
        .background(.quaternary)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.separator, lineWidth: 0.5) }
        .accessibilityHidden(true)
    }
}

/// The thumbnail of a finished job. Dragging it drags the files.
struct ResultThumbnail: View {
    let model: JobModel

    var body: some View {
        let image = model.videos.first?.thumbnail
        Thumbnail(image: image, kind: model.mediaKind)
            .overlay { DragSource(files: model.results, image: image) { model.isDragging = $0 } }
            .help("Drag this into a message or window")
    }
}

/// Drags plain file URLs. SwiftUI's `onDrag` takes one item, and doesn't say when the drag is over.
private struct DragSource: NSViewRepresentable {
    let files: [URL]
    let image: NSImage?
    let isDragging: (Bool) -> Void

    func makeNSView(context: Context) -> DragView { DragView() }

    func updateNSView(_ view: DragView, context: Context) {
        view.files = files
        view.image = image
        view.isDragging = isDragging
    }

    final class DragView: NSView, NSDraggingSource {
        var files: [URL] = []
        var image: NSImage?
        var isDragging: (Bool) -> Void = { _ in }

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        /// Without this the view never sees the drag that follows.
        override func mouseDown(with event: NSEvent) {}

        override func mouseDragged(with event: NSEvent) {
            let items = files.map { file in
                let item = NSDraggingItem(pasteboardWriter: file as NSURL)
                let picture = image ?? NSWorkspace.shared.icon(forFile: file.path)
                item.setDraggingFrame(fit(picture.size), contents: picture)
                return item
            }
            if !items.isEmpty { beginDraggingSession(with: items, event: event, source: self) }
        }

        private func fit(_ size: CGSize) -> CGRect {
            let scale = min(bounds.width / max(size.width, 1), bounds.height / max(size.height, 1))
            let fitted = CGSize(width: size.width * scale, height: size.height * scale)
            return CGRect(x: bounds.midX - fitted.width / 2, y: bounds.midY - fitted.height / 2,
                          width: fitted.width, height: fitted.height)
        }

        /// Only copies, so the Finder can't move the file away. Dropping on TinyClip itself does nothing.
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .outsideApplication ? .copy : []
        }

        func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) { isDragging(true) }
        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) { isDragging(false) }
    }
}
