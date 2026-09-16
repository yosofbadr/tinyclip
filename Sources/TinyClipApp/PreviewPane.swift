import SwiftUI
import TinyClipCore

/// The original against the result, at full size, with what to expect in words.
struct PreviewPane: View {
    static let width = ResultPreview.size.width

    let model: JobModel
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let destination = model.destination(for: model.shownChoice)
        let forecast = destination.flatMap(model.forecast)
        VStack(alignment: .leading, spacing: 12) {
            Comparison(preview: model.preview)
            VStack(alignment: .leading, spacing: 2) {
                Text(title(destination, forecast)).fontWeight(.medium).lineLimit(1)
                Text(advice(destination, forecast))
                    .font(.callout).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.9)
            }
            // Always two lines, so the preview keeps its height whatever they say.
            .frame(height: 36)
            .accessibilityElement(children: .combine)
        }
        .frame(width: Self.width, alignment: .leading)
        .onChange(of: displayScale, initial: true) { model.preview.scale = displayScale }
    }

    private func title(_ destination: Destination?, _ forecast: Forecast?) -> String {
        guard let destination else { return "Custom size" }
        return forecast.map { "\(destination.name): \($0.summary)" } ?? destination.name
    }

    private func advice(_ destination: Destination?, _ forecast: Forecast?) -> String {
        guard let destination else { return "Type a size from 0.1 MB." }
        return forecast?.advice(for: destination) ?? ""
    }
}

/// The two pictures in one frame, with a divider to drag. The original is on the left.
/// It takes the height it is given and cuts off what doesn't fit.
struct Comparison: View {
    let preview: ResultPreview
    @State var split = 0.5

    var body: some View {
        Rectangle().fill(.quinary).overlay {
            if let original = preview.original {
                picture(original)
                if let result = preview.result {
                    picture(result).mask(alignment: .trailing) { Rectangle().frame(width: width * (1 - split)) }
                    divider
                }
            }
        }
        .overlay(alignment: .bottomLeading) { if preview.original != nil { Tag("Original").padding(8) } }
        .overlay(alignment: .bottomTrailing) { status.padding(8) }
        .frame(width: width)
        .clipShape(shape)
        .overlay { shape.strokeBorder(.separator, lineWidth: 0.5) }
        .contentShape(shape)
        .gesture(DragGesture(minimumDistance: 0).onChanged { move(to: $0.location.x / width) },
                 including: preview.result == nil ? .none : .all)
        .accessibilityElement()
        .accessibilityLabel("Preview, original on the left and result on the right")
        .accessibilityValue(preview.result == nil ? (preview.isLoading ? "Loading" : "Original only") : "\(Int(split * 100))% original")
        .accessibilityAdjustableAction { move(to: split + ($0 == .increment ? 0.1 : -0.1)) }
    }

    private var width: CGFloat { ResultPreview.size.width }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 10) }

    private func picture(_ image: CGImage) -> some View {
        Image(decorative: image, scale: 1).resizable().interpolation(.none)
            .frame(width: width, height: ResultPreview.size.height)
    }

    private var divider: some View {
        Rectangle().fill(.white).frame(width: 2)
            .overlay {
                Image(systemName: "chevron.left.chevron.right")
                    .font(.system(size: 11, weight: .bold)).foregroundStyle(.black.opacity(0.7))
                    .frame(width: 26, height: 26)
                    .background(.white, in: Circle())
            }
            .shadow(color: .black.opacity(0.35), radius: 2)
            .offset(x: width * (split - 0.5))
    }

    @ViewBuilder private var status: some View {
        if preview.isLoading {
            HStack(spacing: 5) {
                ProgressView().controlSize(.mini).environment(\.colorScheme, .dark)
                Text("Making a preview")
            }
            .modifier(TagStyle())
        } else if preview.hasFailed {
            Tag("No preview")
        } else if preview.result != nil {
            Tag("Result")
        }
    }

    private func move(to place: Double) { split = min(max(place, 0), 1) }
}

private struct Tag: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View { Text(text).modifier(TagStyle()) }
}

/// Readable on any picture, in light and dark.
private struct TagStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.caption.weight(.medium)).foregroundStyle(.white)
            .padding(.horizontal, 7).frame(height: 20)
            .background(.black.opacity(0.55), in: Capsule())
    }
}
