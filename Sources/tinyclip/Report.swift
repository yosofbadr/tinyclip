import Foundation
import TinyClipCore

/// The JSON printed by `--json`.
struct ConversionReport: Encodable {
    enum Status: String, Encodable {
        case converted, alreadyFits
        /// Only with --check: what converting would do.
        case planned
        /// It would look too bad. --force converts it anyway.
        case stopped
        case failed
    }
    struct Entry: Encodable {
        let path: String
        var status = Status.failed
        /// The file to send. The original when it already fits.
        var output: String?
        var bytes: Int64?
        var width, height: Int?
        var verdict: Verdict?
        var message: String?
    }
    var results: [Entry] = []
    var copied = false
}

func printJSON(_ value: some Encodable) {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    print(String(decoding: try! encoder.encode(value), as: UTF8.self))
}

/// The version of the app this command is in, even when it was started through a link to it.
func version() -> String {
    let contents = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
    let info = contents.flatMap { NSDictionary(contentsOf: $0.appending(path: "Info.plist")) }
    return info?["CFBundleShortVersionString"] as? String ?? "development build"
}
