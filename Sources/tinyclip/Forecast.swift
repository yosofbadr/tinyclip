import Foundation
import TinyClipCore

/// The JSON printed by `--forecast`. The Raycast extension reads this.
private struct Report: Encodable {
    struct Video: Encodable { let path, name: String; let bytes: Int64; let duration: Double; let width, height: Int }
    struct Problem: Encodable { let path, message: String }
    struct Row: Encodable {
        let id, name: String
        let megabytes: Double
        let alreadyFits: Bool
        let resolution: String?
        let verdict: Verdict
        /// Seconds of the hardest video that would still look good.
        let goodFor: Double
    }
    var videos: [Video] = []
    var problems: [Problem] = []
    var destinations: [Row] = []
}

extension Verdict: Encodable {}

func printForecast(_ files: [URL], custom: Destination?) async -> Never {
    var report = Report()
    var sources: [SourceInfo] = []
    for file in files {
        do {
            let source = try await TinyClip.inspect(file)
            sources.append(source)
            report.videos.append(.init(path: file.path, name: file.lastPathComponent, bytes: source.bytes,
                                       duration: source.duration, width: source.width, height: source.height))
        } catch {
            report.problems.append(.init(path: file.path, message: error.localizedDescription))
        }
    }
    let kind: MediaKind = !sources.isEmpty && sources.allSatisfy { $0.kind == .image } ? .image : .video
    var destinations = Destination.presetIDs(for: kind).map { (id: $0, destination: Destination.preset(id: $0, for: kind)!) }
    if let custom { destinations.append((id: "custom", destination: custom)) }
    for (id, destination) in destinations {
        guard let forecast = TinyClip.forecast(sources, destination: destination) else { break }
        let resolution: String? = if forecast.alreadyFits {
            nil
        } else if forecast.mediaKind == .image {
            "\(forecast.width)×\(forecast.height)"
        } else {
            resolutionName(forecast.shortSide)
        }
        report.destinations.append(.init(
            id: id, name: destination.name, megabytes: Double(destination.limitBytes) / 1_000_000,
            alreadyFits: forecast.alreadyFits,
            resolution: resolution,
            verdict: forecast.verdict, goodFor: forecast.goodFor))
    }
    printJSON(report)
    exit(sources.isEmpty ? 1 : 0)
}
