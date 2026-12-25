import AppKit
import SwiftUI

/// The mark for a destination: a service's own logo, or a grey symbol where there is none to use.
///
/// To add a logo, put `<id>.svg` from https://cdn.simpleicons.org/<slug> in App/Logos. One that is too dark
/// for a dark window also needs `<id>@dark.svg`, from https://cdn.simpleicons.org/<slug>/white.
/// Raycast uses the same files and names, in raycast/assets/logos.
struct Logo: View {
    let id: String
    @Environment(\.colorScheme) private var colorScheme

    /// Simple Icons has no logo for Teams.
    static let symbols = ["email": "envelope.fill", "teams": "person.2.fill", JobModel.custom: "slider.horizontal.3"]
    /// Photo-specific presets reuse the parent service's logo.
    private static let aliases = [
        "github-profile": "github",
        "mastodon-profile": "mastodon",
        "mastodon-photo": "mastodon",
        "discord-profile": "discord",
    ]

    /// Where scripts/build-app.sh puts App/Logos. Tests point it at the originals.
    @MainActor static var folder = Bundle.main.resourceURL?.appending(path: "Logos")
    @MainActor private static var loaded: [String: NSImage] = [:]

    var body: some View {
        Group {
            if let image = Self.image(id, isDark: colorScheme == .dark) {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: Self.symbols[id] ?? "paperplane.fill").resizable().scaledToFit().foregroundStyle(.secondary)
            }
        }
        .frame(width: 20, height: 20)
        .accessibilityHidden(true)
    }

    @MainActor static func image(_ id: String, isDark: Bool) -> NSImage? {
        let base = aliases[id] ?? id
        guard symbols[base] == nil else { return nil }
        for name in isDark ? ["\(base)@dark", base] : [base] {
            if let image = loaded[name] { return image }
            if let url = folder?.appending(path: "\(name).svg"), let image = NSImage(contentsOf: url) {
                loaded[name] = image
                return image
            }
        }
        return nil
    }
}
