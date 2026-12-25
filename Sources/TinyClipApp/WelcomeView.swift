import SwiftUI

/// The three ways to hand TinyClip a video. Shown once, and again from the Help menu or Settings.
struct WelcomeView: View {
    let close: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 24) {
            VStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 80, height: 80).accessibilityHidden(true)
                Text("Welcome to TinyClip").font(.title.bold()).accessibilityAddTraits(.isHeader)
                Text("It makes a video or photo small enough to send, then copies it or saves it next to the original.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            VStack(alignment: .leading, spacing: 18) {
                Way(symbol: "cursorarrow.click.2", title: "Right-click a video or photo in Finder",
                    text: "Choose Compress with TinyClip to pick a limit, or Quick Compress with TinyClip to convert straight to your clipboard.") {
                    Button("Not there? Turn it on in System Settings…") { openURL(Self.keyboardSettings) }
                        .help("Click Keyboard Shortcuts, then Services, then Files and Folders")
                }
                Way(symbol: "square.and.arrow.down", title: "Drop files on the TinyClip window",
                    text: "Open TinyClip whenever you need the window.")
                Way(symbol: "command", title: "Use Raycast",
                    text: "With the TinyClip extension, select a video and run Compress Video.")
            }
            Button(action: close) { Text("Get Started").frame(minWidth: 120) }
                .keyboardShortcut(.defaultAction)
                .controlSize(.large)
        }
        .padding(.horizontal, 36)
        .padding(.top, 12)
        .padding(.bottom, 28)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }

    private static let keyboardSettings = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!
}

private struct Way<Extra: View>: View {
    let symbol: String
    let title: String
    let text: String
    @ViewBuilder var extra: Extra

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.title2).foregroundStyle(.tint).frame(width: 32).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                extra.buttonStyle(.link).padding(.top, 2)
            }
        }
    }
}

extension Way where Extra == EmptyView {
    init(symbol: String, title: String, text: String) {
        self.init(symbol: symbol, title: title, text: text) {}
    }
}
