import SwiftUI

/// What the floating panel shows.
struct PanelView: View {
    let model: JobModel
    let close: () -> Void
    var reportError: ((String) -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if model.phase == .finished {
                ResultThumbnail(model: model)
            } else if isWorking {
                Thumbnail(image: model.videos.first?.thumbnail)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if isWorking || model.phase == .finished {
                        Text(model.name).font(.headline).lineLimit(1).truncationMode(.middle).help(model.name)
                    } else {
                        FailedTitle(model: model)
                    }
                    Spacer(minLength: 0)
                    CloseButton(label: isWorking ? "Cancel" : "Close", action: close)
                }
                switch model.phase {
                case .finished: finished
                case .failed(let message):
                    Text(message).font(.callout).foregroundStyle(.secondary)
                        .lineLimit(6).help(message).fixedSize(horizontal: false, vertical: true)
                    if let reportError {
                        HStack {
                            Spacer(minLength: 0)
                            Button("Report Error") {
                                reportError(model.errorReportContext(fallback: message))
                            }
                            .controlSize(.small)
                        }
                        .padding(.top, 2)
                    }
                default: working
                }
            }
            // Working and finished take the same room, so the panel doesn't jump.
            .frame(minHeight: isWorking || model.phase == .finished ? 68 : 0, alignment: .top)
        }
        .padding(12)
        .frame(width: 348, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        // The panel never has the keyboard, but its controls shouldn't look switched off.
        .environment(\.appearsActive, true)
    }

    private var isWorking: Bool { [.loading, .choosing, .converting].contains(model.phase) }

    @ViewBuilder private var working: some View {
        ProgressView(value: model.phase == .converting ? model.progress : nil)
            .progressViewStyle(PanelProgressStyle())
            .accessibilityLabel("Converting \(model.name)")
        Text(model.progressText).font(.callout).foregroundStyle(.secondary).monospacedDigit()
            .frame(minHeight: 20)
    }

    @ViewBuilder private var finished: some View {
        CopiedLabel(model: model).font(.callout)
        HStack {
            ViewThatFits(in: .horizontal) {
                Text(model.sizeChange)
                Text(sizeText(model.resultBytes))
            }
            .font(.callout).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 0)
            ResultButtons(model: model).controlSize(.small).fixedSize()
        }
        .frame(minHeight: 20)
        if !model.problems.isEmpty { Problems(problems: model.problems) }
    }
}

/// The standard bar turns grey in a window that isn't active, and the panel never is.
private struct PanelProgressStyle: ProgressViewStyle {
    func makeBody(configuration: Configuration) -> some View {
        Capsule().fill(.quaternary)
            .overlay(alignment: .leading) {
                GeometryReader { bar in
                    Capsule().fill(.tint).frame(width: bar.size.width * (configuration.fractionCompleted ?? 0))
                }
            }
            .clipShape(Capsule())
            .frame(height: 6)
            .padding(.vertical, 6)
    }
}

private struct CloseButton: View {
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark.circle.fill")
                .symbolRenderingMode(.hierarchical)
                .imageScale(.large)
                .foregroundStyle(.secondary)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}
