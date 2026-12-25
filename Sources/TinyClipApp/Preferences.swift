import Foundation
import TinyClipCore

/// How long TinyClip keeps a copy that was only made to be sent.
enum Lifetime: String, CaseIterable {
    case hour, day, week

    var seconds: TimeInterval {
        switch self {
        case .hour: 60 * 60
        case .day: 24 * 60 * 60
        case .week: 7 * 24 * 60 * 60
        }
    }

    var name: String {
        switch self {
        case .hour: "an hour"
        case .day: "a day"
        case .week: "a week"
        }
    }
}

enum PreferenceKey {
    static let keepsFiles = "keepsFiles"
    static let lifetime = "temporaryLifetime"
    static let lastChoice = "lastChoice"
    static let lastImageChoice = "lastImageChoice"
    static let customMegabytes = "customMegabytes"
    static let customImageMegabytes = "customImageMegabytes"
    static let quickVideoChoice = "quickVideoChoice"
    static let quickImageChoice = "quickImageChoice"
    static let hasSeenWelcome = "hasSeenWelcome"

    /// Special value for Quick Compress pickers meaning "use whichever destination was picked last".
    static let quickLast = "last"
}

extension UserDefaults {
    /// Save new files beside the originals instead of deleting them later.
    var keepsFiles: Bool {
        get { bool(forKey: PreferenceKey.keepsFiles) }
        set { set(newValue, forKey: PreferenceKey.keepsFiles) }
    }

    var temporaryLifetime: Lifetime {
        get { string(forKey: PreferenceKey.lifetime).flatMap(Lifetime.init) ?? .day }
        set { set(newValue.rawValue, forKey: PreferenceKey.lifetime) }
    }

    /// The chooser row that was used last for videos.
    var lastChoice: String? {
        get { string(forKey: PreferenceKey.lastChoice) }
        set { set(newValue, forKey: PreferenceKey.lastChoice) }
    }

    /// The chooser row that was used last for photos.
    var lastImageChoice: String? {
        get { string(forKey: PreferenceKey.lastImageChoice) }
        set { set(newValue, forKey: PreferenceKey.lastImageChoice) }
    }

    var hasSeenWelcome: Bool {
        get { bool(forKey: PreferenceKey.hasSeenWelcome) }
        set { set(newValue, forKey: PreferenceKey.hasSeenWelcome) }
    }

    var customMegabytes: Double {
        get { max(double(forKey: PreferenceKey.customMegabytes), 0) }
        set { set(newValue, forKey: PreferenceKey.customMegabytes) }
    }

    var customImageMegabytes: Double {
        get { max(double(forKey: PreferenceKey.customImageMegabytes), 0) }
        set { set(newValue, forKey: PreferenceKey.customImageMegabytes) }
    }

    var quickVideoChoice: String {
        get { string(forKey: PreferenceKey.quickVideoChoice) ?? PreferenceKey.quickLast }
        set { set(newValue, forKey: PreferenceKey.quickVideoChoice) }
    }

    var quickImageChoice: String {
        get { string(forKey: PreferenceKey.quickImageChoice) ?? PreferenceKey.quickLast }
        set { set(newValue, forKey: PreferenceKey.quickImageChoice) }
    }

    func lastChoice(for kind: MediaKind) -> String? {
        kind == .image ? lastImageChoice : lastChoice
    }

    func setLastChoice(_ choice: String, for kind: MediaKind) {
        if kind == .image { lastImageChoice = choice } else { lastChoice = choice }
    }

    func defaultCustomMegabytes(for kind: MediaKind) -> Double {
        let saved = kind == .image ? customImageMegabytes : customMegabytes
        if saved > 0 { return saved }
        return kind == .image ? 0.5 : 25
    }

    func setCustomMegabytes(_ megabytes: Double, for kind: MediaKind) {
        if kind == .image { customImageMegabytes = megabytes } else { customMegabytes = megabytes }
    }

    /// The destination `Quick Compress with TinyClip` uses for this kind of file.
    func quickDestination(for kind: MediaKind) -> Destination {
        let configured = kind == .image ? quickImageChoice : quickVideoChoice
        let choice = configured == PreferenceKey.quickLast ? lastChoice(for: kind) : configured
        if choice == JobModel.custom {
            return Destination(megabytes: defaultCustomMegabytes(for: kind))
        }
        if let choice, let preset = Destination.preset(id: choice, for: kind) {
            return preset
        }
        let fallbackID = Destination.presetIDs(for: kind)[0]
        return Destination.preset(id: fallbackID, for: kind)!
    }
}
