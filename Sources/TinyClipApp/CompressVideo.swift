import AppIntents
import AppKit
import TinyClipCore

/// The "Compress Video" action in Shortcuts. scripts/build-app.sh adds the description Shortcuts reads.
struct CompressVideo: AppIntent {
    static let title: LocalizedStringResource = "Compress Video"
    static let description = IntentDescription("Makes a video small enough to send, and passes on the new file. A video that already fits is passed on as it is.")
    static var parameterSummary: some ParameterSummary {
        Summary("Compress \(\.$video) for \(\.$destination)") { \.$megabytes }
    }

    @Parameter(title: "Video", supportedTypeIdentifiers: ["public.movie"])
    var video: IntentFile

    @Parameter(title: "Destination")
    var destination: DestinationEntity

    @Parameter(title: "Limit in MB", description: "Leave this empty to use the destination's own limit.",
               inclusiveRange: (0.1, 100_000))
    var megabytes: Double?

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        guard let windows = (NSApp.delegate as? AppDelegate)?.windows else { throw ActionError(message: "TinyClip isn't ready. Try again.") }
        return .result(value: try await windows.runAction { try await compress() })
    }

    /// The new file goes in the app's own folder, and is deleted later like any other copy.
    func compress(in store: TemporaryStore = TemporaryStore(), pulse: AppPulse = .shared) async throws -> IntentFile {
        let destination = megabytes.map(Destination.init(megabytes:)) ?? destination.destination
        let preset = Telemetry.preset(for: destination)
        let inputExt = Telemetry.inputExtension(forFilename: video.filename)
        let received = FileManager.default.temporaryDirectory.appending(path: "tinyclip-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: received) }
        pulse.track("compress_started", properties: [
            "preset": preset,
            "input_ext": inputExt,
        ])
        do {
            let url = try video.fileURL ?? save(video, in: received)
            let source = try await TinyClip.inspect(url)
            let forecastVerdict = TinyClip.forecast([source], limitBytes: destination.limitBytes)?.verdict
            if TinyClip.alreadyFits(source, limitBytes: destination.limitBytes) {
                pulse.track("compress_succeeded", properties: [
                    "preset": preset,
                    "input_ext": inputExt,
                    "quality_warning": "false",
                ])
                return video
            }
            try store.create()
            let result = try await TinyClip.convert(url, source: source, destination: destination, in: store.folder)
            let hadQualityWarning = Telemetry.hasQualityWarning(forecast: forecastVerdict, result: result.plan.verdict)
            pulse.track("compress_succeeded", properties: [
                "preset": preset,
                "input_ext": inputExt,
                "quality_warning": hadQualityWarning ? "true" : "false",
            ])
            return IntentFile(fileURL: result.url)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            let errorKind = Telemetry.errorKind(for: error)
            pulse.track("compress_failed", properties: [
                "preset": preset,
                "input_ext": inputExt,
                "error_kind": errorKind,
            ])
            pulse.captureError(
                Telemetry.sanitizedError(error),
                context: "compress",
                properties: [
                    "preset": preset,
                    "input_ext": inputExt,
                    "error_kind": errorKind,
                ]
            )
            throw ActionError(message: "Can't shrink \(video.filename). \(explain(error))")
        }
    }

    /// Some actions pass on a video that was never a file.
    private func save(_ video: IntentFile, in folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: (video.filename as NSString).lastPathComponent)
        try video.data.write(to: url)
        return url
    }
}

/// Shortcuts shows this text. It shows a general message for any other kind of error.
struct ActionError: Error, CustomLocalizedStringResourceConvertible {
    let message: String
    var localizedStringResource: LocalizedStringResource { "\(message)" }
}

/// A preset, for the Destination menu in Shortcuts.
struct DestinationEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Destination"
    static let defaultQuery = DestinationQuery()

    let destination: Destination
    var id: String { destination.id }
    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(destination.name)", subtitle: "Under \(sizeText(destination.limitBytes))")
    }
}

struct DestinationQuery: EntityQuery {
    func entities(for ids: [String]) -> [DestinationEntity] {
        ids.compactMap { Destination.presets[$0] }.map(DestinationEntity.init)
    }
    func suggestedEntities() -> [DestinationEntity] { entities(for: Destination.presetIDs) }
    func defaultResult() -> DestinationEntity? { suggestedEntities().first }
}
