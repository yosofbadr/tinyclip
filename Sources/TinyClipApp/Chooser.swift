import SwiftUI
import TinyClipCore

/// The destinations, with a close-up of what the chosen one does to the video.
/// It takes the same room while the videos are being read, so the window doesn't jump.
struct Chooser: View {
    /// Two columns of four leave the preview enough height. A longer list gets a third.
    nonisolated static let columns = JobModel.choices.count > 8 ? 3 : 2
    static let tile = CGSize(width: 176, height: 80)
    static let gap: CGFloat = 8
    static let width = grid.width + 24 + PreviewPane.width

    private static let grid = CGSize(width: length(of: columns, tile.width),
                                     height: length(of: (JobModel.choices.count + columns - 1) / columns, tile.height))

    private static func length(of count: Int, _ side: CGFloat) -> CGFloat { CGFloat(count) * (side + gap) - gap }

    @Bindable var model: JobModel

    var body: some View {
        if !model.problems.isEmpty { Problems(problems: model.problems) }
        VStack(alignment: .leading, spacing: 8) {
            Text("Where is it going?").foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
            // Both sides are as tall as the grid, so they start and end on the same lines.
            HStack(spacing: 24) {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(Self.tile.width), spacing: Self.gap), count: Self.columns),
                          spacing: Self.gap) {
                    ForEach(model.choices, id: \.self) { Tile(model: model, choice: $0) }
                }
                .frame(width: Self.grid.width)
                .disabled(model.phase != .choosing)
                VStack(alignment: .trailing, spacing: 12) {
                    PreviewPane(model: model)
                    HStack(spacing: 12) {
                        Toggle("Save next to file", isOn: $model.keepsFiles)
                            .toggleStyle(.checkbox)
                            .disabled(model.phase != .choosing)
                            .help("Create the compressed file right next to the original")
                        Spacer(minLength: 0)
                        Button(action: model.convertSelection) { Text(model.convertTitle).frame(minWidth: 104) }
                            .controlSize(.large)
                            .keyboardShortcut(.defaultAction)
                            .disabled(model.phase != .choosing || model.destination(for: model.selection) == nil)
                    }
                }
                .frame(width: PreviewPane.width)
            }
            .frame(height: Self.grid.height)
        }
    }
}

private struct Tile: View {
    let model: JobModel
    let choice: String
    private static let nameHeight: CGFloat = 16

    var body: some View {
        let destination = model.destination(for: choice)
        let forecast = destination.flatMap(model.forecast)
        let isSelected = model.selection == choice
        // Plain secondary text is hard to read on the highlight.
        let details = isSelected ? Color.primary.opacity(0.75) : .secondary
        HStack(alignment: .top, spacing: 0) {
            // As tall as the name, so the logo is centred on it.
            Logo(id: choice).frame(width: 32, height: Self.nameHeight, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).frame(height: Self.nameHeight)
                Group {
                    if choice == JobModel.custom {
                        CustomSize(model: model)
                    } else if let destination {
                        Text("Under \(sizeText(destination.limitBytes))")
                    }
                    // The space keeps the line when there is nothing to say yet.
                    Text(forecast?.summary ?? " ").allowsHitTesting(false)
                }
                .font(.subheadline).foregroundStyle(details)
            }
            .lineLimit(1)
        }
        .allowsHitTesting(choice == JobModel.custom)
        .padding(16)
        .frame(width: Chooser.tile.width, height: Chooser.tile.height, alignment: .topLeading)
        .overlay(alignment: .topTrailing) {
            Warning(verdict: forecast?.verdict).frame(height: Self.nameHeight).padding(16)
        }
        // The button is behind the tile, so the size field can be on the tile without being inside the button.
        .background {
            Button { model.selection = choice } label: { Color.clear }
                .buttonStyle(TileButtonStyle(isSelected: isSelected))
                .simultaneousGesture(TapGesture(count: 2).onEnded { model.convertSelection() })
                .accessibilityLabel(destination.map { "\(name), under \(sizeText($0.limitBytes))" } ?? name)
                .accessibilityValue(forecast?.summary ?? "")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
        .onHover { isInside in
            if isInside { model.hovered = choice } else if model.hovered == choice { model.hovered = nil }
        }
    }

    private var name: String { Destination.preset(id: choice, for: model.mediaKind)?.name ?? "Custom size" }
}

private struct Warning: View {
    let verdict: Verdict?

    var body: some View {
        if verdict == .poor || verdict == .unusable {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(verdict == .poor ? .orange : .red)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// "[25] MB". The forecast follows along while the user types.
private struct CustomSize: View {
    @Bindable var model: JobModel
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            TextField("Size in megabytes", text: $text)
                .labelsHidden()
                .accessibilityLabel("Size in megabytes")
                .textFieldStyle(.plain)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .foregroundStyle(.primary)
                .padding(.horizontal, 4)
                .frame(width: 48)
                // The box is drawn past the text, so this line is no taller than in the other tiles.
                .background {
                    RoundedRectangle(cornerRadius: 4).fill(.background).strokeBorder(.separator).padding(.vertical, -1)
                }
                .focused($isFocused)
                .onKeyPress(.upArrow) { move(.up) }
                .onKeyPress(.downArrow) { move(.down) }
                .onKeyPress(.leftArrow) { isAtStart ? move(.left) : .ignored }
            Text("MB").allowsHitTesting(false).accessibilityHidden(true)
        }
        .onAppear { syncText() }
        .onChange(of: text) {
            model.customMegabytes = megabytes(from: text, decimalSeparator: Locale.current.decimalSeparator ?? ".") ?? 0
        }
        .onChange(of: model.customMegabytes) { if !isFocused { syncText() } }
        .onChange(of: isFocused) { if isFocused { model.selection = JobModel.custom } }
        .onChange(of: model.selection) { isFocused = model.selection == JobModel.custom }
    }

    private func syncText() {
        let formatted = model.customMegabytes.formatted(.number.grouping(.never).precision(.fractionLength(0...2)))
        if text != formatted { text = formatted }
    }

    /// Arriving with the arrow keys selects all of the number, so the left arrow can leave again.
    private var isAtStart: Bool {
        (NSApp.keyWindow?.firstResponder as? NSText)?.selectedRange.location == 0
    }

    private func move(_ direction: JobModel.Direction) -> KeyPress.Result {
        model.moveSelection(direction)
        return .handled
    }
}

private struct TileButtonStyle: ButtonStyle {
    let isSelected: Bool
    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10)
        shape
            .fill(isSelected ? AnyShapeStyle(.tint.opacity(0.16)) : AnyShapeStyle(.primary.opacity(isHovering && isEnabled ? 0.09 : 0.045)))
            .overlay { shape.fill(.primary.opacity(configuration.isPressed ? 0.08 : 0)) }
            .overlay { if isSelected { shape.strokeBorder(.tint, lineWidth: contrast == .increased ? 2.5 : 1.5) } }
            .contentShape(shape)
            .onHover { isHovering = $0 }
    }
}
