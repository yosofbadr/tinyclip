import Foundation
import TinyClipCore

/// What a `tinyclip://` link asks for. Anything unexpected in the link rejects all of it,
/// so a typo can't convert the wrong file or use the wrong size.
///
///     tinyclip://open?file=<path>&file=<path>
///     tinyclip://quick?file=<path>&file=<path>[&keep=true]
///     tinyclip://convert?file=<path>&for=email[&keep=true]
///     tinyclip://convert?file=<path>&max=<megabytes>[&keep=true]
enum Request: Equatable {
    case open([URL])
    case quick([URL], keep: Bool? = nil)
    case convert([URL], Destination, keep: Bool? = nil)

    init(_ link: URL) throws {
        guard let parts = URLComponents(url: link, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "tinyclip", ["", "/"].contains(parts.path) else {
            throw TinyClipError("TinyClip doesn't understand this link.")
        }
        var files: [URL] = []
        var destinations: [Destination] = []
        var keep: Bool?
        for item in parts.queryItems ?? [] {
            let value = item.value ?? ""
            switch item.name {
            case "file": files.append(try Self.file(value))
            case "for": destinations.append(try Self.preset(value))
            case "max": destinations.append(try Self.size(value))
            case "keep":
                guard keep == nil, let parsed = Self.flag(value) else {
                    throw TinyClipError("“\(value)” isn't a valid keep setting. Use true or false.")
                }
                keep = parsed
            default: throw TinyClipError("TinyClip doesn't understand “\(item.name)” in this link.")
            }
        }
        guard !files.isEmpty else { throw TinyClipError("The link doesn't name a file.") }

        switch parts.host?.lowercased() {
        case "open" where destinations.isEmpty && keep == nil:
            self = .open(files)
        case "quick" where destinations.isEmpty:
            self = .quick(files, keep: keep)
        case "convert" where destinations.count == 1:
            self = .convert(files, destinations[0], keep: keep)
        case "convert":
            throw TinyClipError("The link has to give one destination or one size.")
        default:
            throw TinyClipError("TinyClip doesn't understand this link.")
        }
    }

    private static func file(_ path: String) throws -> URL {
        guard path.hasPrefix("/"), !path.contains("\0") else {
            throw TinyClipError("The link has to give the full path of each file.")
        }
        return URL(fileURLWithPath: path)
    }

    private static func preset(_ id: String) throws -> Destination {
        guard let destination = Destination.allPresets[id] else {
            throw TinyClipError("TinyClip doesn't have a destination called “\(id)”.")
        }
        return destination
    }

    private static func size(_ text: String) throws -> Destination {
        guard let megabytes = megabytes(from: text) else {
            throw TinyClipError("“\(text)” isn't a size TinyClip can use. Give a number of megabytes from 0.1 to 1,000,000.")
        }
        return Destination(megabytes: megabytes)
    }

    private static func flag(_ text: String) -> Bool? {
        switch text {
        case "true": true
        case "false": false
        default: nil
        }
    }
}

/// Reads a size, or returns nil if it isn't a plain number from 0.1 to 1,000,000.
/// `Double(_:format:)` is too lenient here: with a US locale it reads "1,5" as 1.
func megabytes(from text: String, decimalSeparator: String = ".") -> Double? {
    let plain = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: decimalSeparator, with: ".")
    guard plain.allSatisfy({ "0123456789.".contains($0) }), let value = Double(plain),
          (0.1...1_000_000).contains(value) else { return nil }
    return value
}
