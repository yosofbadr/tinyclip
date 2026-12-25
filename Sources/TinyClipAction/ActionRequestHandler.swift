import AppKit
import Foundation
import UniformTypeIdentifiers

/// Finder Quick Action (`com.apple.services`) that hands selected videos or photos
/// to the host TinyClip app over `tinyclip://open` or `tinyclip://quick`.
@objc(ActionRequestHandler)
final class ActionRequestHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        let host = Bundle.main.object(forInfoDictionaryKey: "TinyClipActionHost") as? String ?? "open"
        let providers = (context.inputItems as? [NSExtensionItem] ?? [])
            .flatMap { $0.attachments ?? [] }
            .filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }

        guard !providers.isEmpty else {
            context.completeRequest(returningItems: nil, completionHandler: nil)
            return
        }

        let lock = NSLock()
        var urls = Array<URL?>(repeating: nil, count: providers.count)
        let group = DispatchGroup()

        for (index, provider) in providers.enumerated() {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                let resolved: URL? = switch item {
                case let url as URL: url
                case let data as Data: URL(dataRepresentation: data, relativeTo: nil)
                case let text as String: URL(fileURLWithPath: text)
                default: nil
                }
                if let resolved, resolved.isFileURL {
                    lock.withLock { urls[index] = resolved }
                }
            }
        }

        group.notify(queue: .main) {
            let files = urls.compactMap { $0 }
            guard let link = Self.tinyclipURL(host: host, files: files) else {
                context.completeRequest(returningItems: nil, completionHandler: nil)
                return
            }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = host == "open"
            NSWorkspace.shared.open(link, configuration: configuration) { _, error in
                if let error {
                    NSLog("TinyClip Quick Action failed to open %@: %@", link.absoluteString, error.localizedDescription)
                }
                context.completeRequest(returningItems: nil, completionHandler: nil)
            }
        }
    }

    private static func tinyclipURL(host: String, files: [URL]) -> URL? {
        guard !files.isEmpty else { return nil }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let query = files.compactMap { file -> String? in
            guard let encoded = file.path.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
            return "file=\(encoded)"
        }.joined(separator: "&")
        guard !query.isEmpty else { return nil }
        return URL(string: "tinyclip://\(host)?\(query)")
    }
}
