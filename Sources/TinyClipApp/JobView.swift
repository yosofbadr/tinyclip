import TinyClipCore
import SwiftUI
import UniformTypeIdentifiers

/// The window's content, for every stage of a job.
struct JobView: View {
    let model: JobModel
    var close: () -> Void = {}
    @State private var isTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch model.phase {
            case .empty: DropZone(model: model, isTargeted: isTargeted)
            case .loading, .choosing: Header(model: model); Chooser(model: model)
            case .converting: Header(model: model); Converting(model: model)
            case .finished: Finished(model: model, close: close)
            case .failed(let message): Failed(model: model, message: message, close: close)
            }
        }
        .padding(24)
        .frame(width: isChoosing ? Chooser.width + 48 : 400)
        .fixedSize(horizontal: false, vertical: true)
        .overlay {
            // The drop zone shows this itself.
            if isTargeted, model.phase != .empty, model.phase != .converting {
                RoundedRectangle(cornerRadius: 10).strokeBorder(.tint, lineWidth: 3).padding(4)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            guard !files.isEmpty, model.phase != .converting else { return false }
            model.load(files)
            return true
        } isTargeted: { isTargeted = $0 }
    }

    /// The tiles and the preview set the width then.
    private var isChoosing: Bool { model.phase == .loading || model.phase == .choosing }
}

struct DropZone: View {
    @Bindable var model: JobModel
    let isTargeted: Bool

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "film")
                Image(systemName: "photo")
            }
            .font(.title).imageScale(.large)
            .foregroundStyle(isTargeted ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            .accessibilityHidden(true)
            Text("Drop a video or photo here").font(.headline)
            Button("Choose Files…") { model.isChoosingFiles = true }.keyboardShortcut(.defaultAction)
            Text("Or right-click one in Finder and choose Compress with TinyClip.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 12)
        .padding(.vertical, 32)
        .background {
            let shape = RoundedRectangle(cornerRadius: 12)
            shape.fill(.tint.opacity(isTargeted ? 0.1 : 0))
            shape.strokeBorder(isTargeted ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary),
                               style: StrokeStyle(lineWidth: isTargeted ? 2 : 1, dash: [6, 4]))
        }
        .fileImporter(isPresented: $model.isChoosingFiles, allowedContentTypes: [.movie, .image], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { model.load(urls) }
        }
    }
}

private struct Header: View {
    let model: JobModel

    var body: some View {
        HStack(spacing: 12) {
            Thumbnail(image: model.videos.first?.thumbnail, kind: model.mediaKind)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.name).font(.headline).lineLimit(1).truncationMode(.middle).help(model.name)
                Text(details).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var details: String {
        if model.phase == .loading { return "Reading…" }
        guard model.videos.count == 1, let source = model.videos.first?.source else {
            return "\(sizeText(model.totalBytes)) in total"
        }
        if source.kind == .image {
            return "\(sizeText(source.bytes)), \(source.width) × \(source.height)"
        }
        return "\(sizeText(source.bytes)), \(resolutionName(min(source.width, source.height))), \(clockText(source.duration))"
    }
}

private struct Converting: View {
    let model: JobModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ProgressView(value: model.progress).accessibilityLabel("Converting \(model.name)")
            HStack {
                Text(model.progressText).foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                Button("Cancel") { model.cancel() }.keyboardShortcut(.cancelAction)
            }
        }
    }
}

private struct Finished: View {
    let model: JobModel
    let close: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            ResultThumbnail(model: model)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.name).font(.headline).lineLimit(1).truncationMode(.middle).help(model.name)
                Text(model.sizeChange).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        VStack(alignment: .leading, spacing: 4) {
            CopiedLabel(model: model)
            if model.hasTemporaryResults {
                Text("TinyClip deletes its copy after \(model.lifetime.name).").font(.callout).foregroundStyle(.secondary)
            }
        }
        if !model.problems.isEmpty { Problems(problems: model.problems) }
        HStack {
            ResultButtons(model: model)
            Spacer()
            Button("Done", action: close).keyboardShortcut(.defaultAction)
        }
    }
}

private struct Failed: View {
    let model: JobModel
    let message: String
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            FailedTitle(model: model)
            Text(message).foregroundStyle(.secondary).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        HStack {
            Spacer()
            Button("Close", action: close).keyboardShortcut(.cancelAction)
            Button(model.videos.isEmpty ? "Choose Another…" : "Back", action: tryAgain).keyboardShortcut(.defaultAction)
        }
    }
    private func tryAgain() {
        model.startOver()
        if model.phase == .empty { model.isChoosingFiles = true }
    }
}
