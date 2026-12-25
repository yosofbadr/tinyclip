import SwiftUI

/// Says the files are on the clipboard, saved next to the original, or no longer on the clipboard.
struct CopiedLabel: View {
    let model: JobModel

    var body: some View {
        if model.isOnClipboard || (!model.hasTemporaryResults && !model.usedOriginals) {
            Label { Text(model.copiedText) } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.white, .green)
            }
        } else {
            Label(model.copiedText, systemImage: "doc.on.clipboard").foregroundStyle(.secondary)
        }
    }
}

struct FailedTitle: View {
    let model: JobModel

    var body: some View {
        Label { Text(model.failureTitle).lineLimit(1).truncationMode(.middle).help(model.failureTitle) } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.white, .orange)
        }
        .font(.headline)
    }
}

struct ResultButtons: View {
    let model: JobModel

    var body: some View {
        if !model.isOnClipboard { Button("Copy Again") { model.copyResults() } }
        if model.hasTemporaryResults {
            Button(model.results.count == 1 ? "Keep File" : "Keep Files") { model.keepResults() }
                .help("Save next to the original")
        } else {
            Button("Show in Finder") { model.showInFinder() }
        }
    }
}

struct Problems: View {
    let problems: [JobModel.Problem]

    var body: some View {
        Label(summary(of: problems), systemImage: "exclamationmark.triangle")
            .font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .help(problems.map(\.text).joined(separator: "\n"))
    }
}
