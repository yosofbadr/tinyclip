import Foundation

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
    static let customMegabytes = "customMegabytes"
    static let hasSeenWelcome = "hasSeenWelcome"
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

    /// The chooser row that was used last.
    var lastChoice: String? {
        get { string(forKey: PreferenceKey.lastChoice) }
        set { set(newValue, forKey: PreferenceKey.lastChoice) }
    }

    var hasSeenWelcome: Bool {
        get { bool(forKey: PreferenceKey.hasSeenWelcome) }
        set { set(newValue, forKey: PreferenceKey.hasSeenWelcome) }
    }

    var customMegabytes: Double {
        get { max(double(forKey: PreferenceKey.customMegabytes), 0) }
        set { set(newValue, forKey: PreferenceKey.customMegabytes) }
    }
}
