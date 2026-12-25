/// Where a file is going. Sizes are decimal megabytes, so a file that fits here
/// also fits a service that counts in mebibytes.
public struct Destination: Equatable, Identifiable, Sendable {
    /// Stable, so other parts can store it or look up a logo by it. "custom" for a size the user typed.
    public let id: String
    public let name: String
    public let limitBytes: Int64
    /// Optional cap on the longer side in pixels, such as GitHub's 3000 × 3000 px limit on profile pictures.
    public let maxDimension: Int?

    public init(id: String = "custom", name: String, limitBytes: Int64, maxDimension: Int? = nil) {
        self.id = id
        self.name = name
        self.limitBytes = limitBytes
        self.maxDimension = maxDimension
    }

    public init(megabytes: Double) {
        self.init(name: "\(formatNumber(megabytes)) MB", limitBytes: Int64(megabytes * 1_000_000))
    }

    /// Most common first. Services change these limits, so recheck before a release.
    private static let ordered = [
        // Gmail and Outlook.com both stop at 25 MB, and encoding an attachment adds about a third.
        // support.google.com/mail/answer/6584 and support.microsoft.com "Unable to attach files in Outlook.com"
        Destination(id: "email", name: "Email", limitBytes: 18_000_000),
        // Without Nitro. support.discord.com/hc/en-us/articles/25444343291031
        Destination(id: "discord", name: "Discord", limitBytes: 20_000_000),
        // As a video, not a document. Fast connections get 100 MB. faq.whatsapp.com/823886715479103
        Destination(id: "whatsapp", name: "WhatsApp", limitBytes: 64_000_000),
        // As a video, not a file. messenger.com/help/messenger-app/141024792690630
        Destination(id: "messenger", name: "Messenger", limitBytes: 25_000_000),
        // In a chat. learn.microsoft.com/microsoftteams/limits-specifications-teams
        Destination(id: "teams", name: "Teams", limitBytes: 100_000_000),
        // Repositories on a free plan; paid ones take 100 MB.
        // docs.github.com "Attaching files"
        Destination(id: "github", name: "GitHub", limitBytes: 10_000_000),
        // Also stops at 36,000 frames, 20 minutes at 30 fps. docs.joinmastodon.org/user/posting
        Destination(id: "mastodon", name: "Mastodon", limitBytes: 99_000_000),
    ]

    /// Presets shown for photos, tightest first.
    private static let orderedImages = [
        // Must be under 1 MB and smaller than 3000 × 3000 px. docs.github.com "Personalizing your profile"
        Destination(id: "github-profile", name: "GitHub Profile", limitBytes: 1_000_000, maxDimension: 2999),
        // Avatars up to 2 MB. docs.joinmastodon.org/user/profile
        Destination(id: "mastodon-profile", name: "Mastodon Profile", limitBytes: 2_000_000),
        // Profile and server avatars. support.discord.com "Per-Server Profiles"
        Destination(id: "discord-profile", name: "Discord Profile", limitBytes: 8_000_000),
        // Images in issues, pull requests and comments. docs.github.com "Attaching files"
        presets["github"]!,
        // Default image attachment limit on Mastodon. docs.joinmastodon.org/user/posting
        Destination(id: "mastodon-photo", name: "Mastodon", limitBytes: 16_000_000),
        presets["email"]!,
        presets["discord"]!,
    ]

    /// The order to list video presets in.
    public static let presetIDs = ordered.map(\.id)
    public static let presets = Dictionary(uniqueKeysWithValues: ordered.map { ($0.id, $0) })

    /// The order to list photo presets in.
    public static let imagePresetIDs = orderedImages.map(\.id)
    public static let imagePresets = Dictionary(uniqueKeysWithValues: orderedImages.map { ($0.id, $0) })

    /// Every preset id across videos and photos.
    public static let allPresets = presets.merging(imagePresets) { video, _ in video }

    public static func presetIDs(for kind: MediaKind) -> [String] {
        kind == .image ? imagePresetIDs : presetIDs
    }

    public static func preset(id: String, for kind: MediaKind? = nil) -> Destination? {
        switch kind {
        case .image: imagePresets[id] ?? presets[id]
        case .video: presets[id] ?? imagePresets[id]
        case nil: allPresets[id]
        }
    }
}

public func resolutionName(_ shortSide: Int) -> String { shortSide == 2160 ? "4K" : "\(shortSide)p" }

public func formatNumber(_ value: Double) -> String {
    let rounded = (value * 10).rounded() / 10
    return rounded == rounded.rounded() ? String(Int(rounded)) : String(rounded)
}
