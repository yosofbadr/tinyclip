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
    func compress(in store: TemporaryStore = TemporaryStore()) async throws -> IntentFile {
        let destination = megabytes.map(Destination.init(megabytes:)) ?? destination.destination
        let received = FileManager.default.temporaryDirectory.appending(path: "tinyclip-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: received) }
        do {
            let url = try video.fileURL ?? save(video, in: received)
            let source = try await TinyClip.inspect(url)
            if TinyClip.alreadyFits(source, destination: destination) { return video }
            try store.create()
            return IntentFile(fileURL: try await TinyClip.convert(url, source: source, destination: destination, in: store.folder).url)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw ActionError(message: "Can't shrink \(video.filename). \(explain(error))")
        }
    }

    /// Some actions pass on a file that was never on disk.
    private func save(_ file: IntentFile, in folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: (file.filename as NSString).lastPathComponent)
        try file.data.write(to: url)
        return url
    }
}

/// The "Compress Photo" action in Shortcuts.
struct CompressPhoto: AppIntent {
    static let title: LocalizedStringResource = "Compress Photo"
    static let description = IntentDescription("Makes a photo small enough to send or upload, and passes on the new file. A photo that already fits is passed on as it is.")
    static var parameterSummary: some ParameterSummary {
        Summary("Compress \(\.$photo) for \(\.$destination)") { \.$megabytes }
    }

    @Parameter(title: "Photo", supportedTypeIdentifiers: ["public.image"])
    var photo: IntentFile

    @Parameter(title: "Destination")
    var destination: PhotoDestinationEntity

    @Parameter(title: "Limit in MB", description: "Leave this empty to use the destination's own limit.",
               inclusiveRange: (0.1, 100_000))
    var megabytes: Double?

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        guard let windows = (NSApp.delegate as? AppDelegate)?.windows else { throw ActionError(message: "TinyClip isn't ready. Try again.") }
        return .result(value: try await windows.runAction { try await compress() })
    }

    func compress(in store: TemporaryStore = TemporaryStore()) async throws -> IntentFile {
        let destination = megabytes.map(Destination.init(megabytes:)) ?? destination.destination
        let received = FileManager.default.temporaryDirectory.appending(path: "tinyclip-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: received) }
        do {
            let url = try photo.fileURL ?? save(photo, in: received)
            let source = try await TinyClip.inspect(url)
            if TinyClip.alreadyFits(source, destination: destination) { return photo }
            try store.create()
            return IntentFile(fileURL: try await TinyClip.convert(url, source: source, destination: destination, in: store.folder).url)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw ActionError(message: "Can't shrink \(photo.filename). \(explain(error))")
        }
    }

    private func save(_ file: IntentFile, in folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: (file.filename as NSString).lastPathComponent)
        try file.data.write(to: url)
        return url
    }
}

/// Shortcuts shows this text. It shows a general message for any other kind of error.
struct ActionError: Error, CustomLocalizedStringResourceConvertible {
    let message: String
    var localizedStringResource: LocalizedStringResource { "\(message)" }
}

/// A video preset, for the Destination menu in Shortcuts.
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

/// A photo preset, for the Compress Photo action in Shortcuts.
struct PhotoDestinationEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Photo Destination"
    static let defaultQuery = PhotoDestinationQuery()

    let destination: Destination
    var id: String { destination.id }
    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(destination.name)", subtitle: "Under \(sizeText(destination.limitBytes))")
    }
}

struct PhotoDestinationQuery: EntityQuery {
    func entities(for ids: [String]) -> [PhotoDestinationEntity] {
        ids.compactMap { Destination.imagePresets[$0] }.map(PhotoDestinationEntity.init)
    }
    func suggestedEntities() -> [PhotoDestinationEntity] { entities(for: Destination.imagePresetIDs) }
    func defaultResult() -> PhotoDestinationEntity? { suggestedEntities().first }
}
