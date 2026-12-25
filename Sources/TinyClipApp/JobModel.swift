import AppKit
import AVFoundation
import Observation
import TinyClipCore

/// One job: the videos or photos it was given, and what is happening to them. A window or a panel shows it.
@MainActor @Observable
final class JobModel {
    enum Phase: Equatable { case empty, loading, choosing, converting, finished, failed(String) }

    struct Video: Identifiable {
        let id = UUID()
        let url: URL
        let source: SourceInfo
        let thumbnail: NSImage?
    }

    /// A file that could not be used, and why.
    struct Problem {
        let name: String
        let reason: String
    }

    enum Direction { case left, right, up, down }

    /// The default video chooser tiles, in order: the presets, then a size of the user's own.
    nonisolated static let choices = Destination.presetIDs + [custom]
    nonisolated static let custom = "custom"

    private(set) var phase: Phase = .empty { didSet { if phase != oldValue { updatePreview(); phaseChanged(self) } } }
    /// Everything the job was asked to handle, including files that turn out to be unreadable.
    private(set) var files: [URL] = []
    private(set) var videos: [Video] = []
    private(set) var mediaKind: MediaKind = .video
    private(set) var destination: Destination?
    private(set) var progress = 0.0
    private(set) var currentIndex = 0
    private(set) var isRetrying = false
    private(set) var results: [URL] = []
    private(set) var resultBytes: Int64 = 0
    /// False once something else has replaced the results on the clipboard.
    private(set) var isOnClipboard = false

    /// Files that could not be opened, and files that could not be converted or saved.
    private var unreadable: [Problem] = []
    private var failures: [Problem] = []
    var problems: [Problem] { unreadable + failures }

    /// The chooser's tiles for the current kind of file.
    var choices: [String] { Destination.presetIDs(for: mediaKind) + [Self.custom] }

    /// Save the compressed file right next to the original instead of in the temporary folder.
    /// Defaults to the Settings toggle until changed for this job.
    private var keepsFilesOverride: Bool?
    var keepsFiles: Bool {
        get { keepsFilesOverride ?? defaults.keepsFiles }
        set { keepsFilesOverride = newValue }
    }

    /// The tile that Return converts for.
    var selection: String { didSet { updatePreview() } }
    /// The tile under the pointer. The preview shows it without selecting it.
    var hovered: String? { didSet { updatePreview() } }
    /// The size in the custom tile. 0 while the field doesn't hold a usable number.
    var customMegabytes: Double {
        didSet {
            if !isSyncingMediaKind, customMegabytes > 0 {
                defaults.setCustomMegabytes(customMegabytes, for: mediaKind)
            }
            updatePreview()
        }
    }
    let preview: ResultPreview
    var isChoosingFiles = false
    /// True while the results are being dragged out.
    var isDragging = false

    @ObservationIgnored var phaseChanged: (JobModel) -> Void = { _ in }

    private let defaults: UserDefaults
    private let store: TemporaryStore
    private let pasteboard: NSPasteboard
    private var copiedChangeCount = 0
    private var isSyncingMediaKind = false
    /// The original for each entry in `results`.
    private var originals: [URL] = []
    private var task: Task<Void, Never>?

    init(defaults: UserDefaults = .standard, pasteboard: NSPasteboard = .general,
         store: TemporaryStore = TemporaryStore(), preview: ResultPreview? = nil) {
        self.defaults = defaults
        self.pasteboard = pasteboard
        self.store = store
        self.preview = preview ?? ResultPreview()
        customMegabytes = defaults.defaultCustomMegabytes(for: .video)
        selection = defaults.lastChoice.flatMap { Self.choices.contains($0) ? $0 : nil } ?? Self.choices[0]
    }

    var totalBytes: Int64 { videos.reduce(0) { $0 + $1.source.bytes } }
    var lifetime: Lifetime { defaults.temporaryLifetime }

    /// Reads the files, then calls `next` if at least one of them can be used.
    func load(_ urls: [URL], then next: @escaping () -> Void = {}) {
        guard !urls.isEmpty, phase != .converting else { return }
        task?.cancel()
        files = urls
        videos = []
        results = []
        unreadable = []
        failures = []
        applyMediaKind(urls.allSatisfy(TinyClip.isImage) ? .image : .video)
        phase = .loading
        task = Task {
            for url in urls {
                do {
                    let source = try await TinyClip.inspect(url)
                    let thumbnail = await Self.thumbnail(for: url, source: source)
                    if Task.isCancelled { return }
                    videos.append(Video(url: url, source: source, thumbnail: thumbnail))
                } catch {
                    if Task.isCancelled { return }
                    unreadable.append(Problem(name: url.lastPathComponent, reason: explain(error)))
                }
            }
            guard !videos.isEmpty else {
                phase = .failed(problems.count == 1 ? problems[0].reason : summary(of: problems))
                return
            }
            let detected: MediaKind = videos.allSatisfy { $0.source.kind == .image } ? .image : .video
            applyMediaKind(detected)
            phase = .choosing
            next()
        }
    }

    private func applyMediaKind(_ kind: MediaKind) {
        let changed = mediaKind != kind
        mediaKind = kind
        isSyncingMediaKind = true
        defer { isSyncingMediaKind = false }
        if changed {
            customMegabytes = defaults.defaultCustomMegabytes(for: kind)
        }
        if let saved = defaults.lastChoice(for: kind), choices.contains(saved) {
            selection = saved
        } else if !choices.contains(selection) || changed {
            selection = choices[0]
        }
    }

    /// Shows a problem that isn't about a file, such as a link that makes no sense.
    func fail(_ message: String) { phase = .failed(message) }

    /// The destination a tile stands for, or nil while the custom size isn't usable.
    func destination(for choice: String) -> Destination? {
        if choice != Self.custom { return Destination.preset(id: choice, for: mediaKind) }
        return customMegabytes > 0 ? Destination(megabytes: customMegabytes) : nil
    }

    /// What this destination would do to the files.
    func forecast(for destination: Destination) -> Forecast? {
        TinyClip.forecast(videos.map(\.source), destination: destination)
    }

    /// True when the result would be too poor to send without asking.
    func needsConfirmation(for destination: Destination) -> Bool {
        forecast(for: destination)?.verdict == .unusable
    }

    func select(_ destination: Destination) {
        let preset = choices.first { Destination.preset(id: $0, for: mediaKind) == destination }
        if preset == nil { customMegabytes = Double(destination.limitBytes) / 1_000_000 }
        selection = preset ?? Self.custom
    }

    /// Moves through the grid. Going down to a short last row lands on its last tile.
    func moveSelection(_ direction: Direction, columns: Int = Chooser.columns) {
        let list = choices
        guard phase == .choosing, let index = list.firstIndex(of: selection) else { return }
        let last = list.count - 1
        let target = switch direction {
        case .left: index - 1
        case .right: index + 1
        case .up: index - columns
        case .down: index / columns < last / columns ? min(index + columns, last) : index
        }
        if list.indices.contains(target) { selection = list[target] }
    }

    func convertSelection() {
        if let destination = destination(for: selection) { convert(for: destination) }
    }

    /// The tile the preview is about.
    var shownChoice: String { hovered ?? selection }

    private func updatePreview() {
        guard phase == .choosing, let destination = destination(for: shownChoice),
              let video = hardestVideo(for: destination) else { return preview.pause() }
        let fits = TinyClip.alreadyFits(video.source, destination: destination)
        preview.show(.init(url: video.url, source: video.source,
                           plan: fits ? nil : TinyClip.plan(video.source, destination: destination)))
    }

    /// The file that decides the forecast.
    private func hardestVideo(for destination: Destination) -> Video? {
        let forecast = forecast(for: destination)
        return videos.first { TinyClip.forecast([$0.source], destination: destination) == forecast } ?? videos.first
    }

    func convert(for destination: Destination) {
        guard phase == .choosing else { return }
        self.destination = destination
        defaults.setLastChoice(selection, for: mediaKind)
        progress = 0
        currentIndex = 0
        isRetrying = false
        results = []
        originals = []
        resultBytes = 0
        failures = []
        phase = .converting
        let folder = keepsFiles ? nil : store.folder
        task = Task {
            let reason = mediaKind == .image ? "Compressing photo" : "Converting video"
            let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: reason)
            defer { ProcessInfo.processInfo.endActivity(activity) }
            for (index, video) in videos.enumerated() {
                currentIndex = index
                isRetrying = false
                do {
                    if TinyClip.alreadyFits(video.source, destination: destination) {
                        results.append(video.url)
                        resultBytes += video.source.bytes
                    } else {
                        if folder != nil { try store.create() }
                        let count = Double(videos.count)
                        let result = try await TinyClip.convert(video.url, source: video.source, destination: destination, in: folder, progress: { attempt, fraction in
                            Task { @MainActor in
                                guard self.phase == .converting, self.currentIndex == index else { return }
                                self.isRetrying = video.source.kind == .video && attempt > 1
                                self.progress = (Double(index) + fraction) / count
                            }
                        })
                        results.append(result.url)
                        resultBytes += result.bytes
                    }
                    originals.append(video.url)
                } catch is CancellationError {
                    phase = .choosing
                    return
                } catch {
                    failures.append(Problem(name: video.url.lastPathComponent, reason: explain(error)))
                }
            }
            if results.isEmpty {
                phase = .failed(problems.count == 1 ? problems[0].reason : summary(of: problems))
            } else {
                copyResults()
                phase = .finished
            }
        }
    }

    func cancel() { task?.cancel() }

    /// Returns once any running work has stopped and cleaned up after itself.
    func stop() async {
        task?.cancel()
        await task?.value
    }

    func startOver() {
        failures = []
        if videos.isEmpty {
            files = []
            unreadable = []
        }
        phase = videos.isEmpty ? .empty : .choosing
    }

    func copyResults() {
        pasteboard.clearContents()
        pasteboard.writeObjects(results as [NSURL])
        copiedChangeCount = pasteboard.changeCount
        isOnClipboard = true
    }

    func checkClipboard() {
        if phase == .finished { isOnClipboard = pasteboard.changeCount == copiedChangeCount }
    }

    /// True when every file was small enough to send as it is.
    var usedOriginals: Bool { !results.isEmpty && results == originals }

    /// True while a finished file is in the app's folder and will be deleted.
    var hasTemporaryResults: Bool { results.contains(where: store.contains) }

    /// True when the clipboard has everything and there is nothing left to say.
    var canCloseItself: Bool { phase == .finished && problems.isEmpty && isOnClipboard && !isDragging }

    /// Copies the finished files beside their originals. The clipboard still points at the first copy.
    func keepResults() {
        guard phase == .finished, let destination else { return }
        failures = []
        for (index, file) in results.enumerated() where store.contains(file) {
            do {
                results[index] = try TinyClip.keep(file, beside: originals[index], destination: destination)
            } catch {
                failures.append(Problem(name: file.lastPathComponent, reason: explain(error)))
            }
        }
    }

    func showInFinder() { NSWorkspace.shared.activateFileViewerSelecting(results) }

    private static func thumbnail(for url: URL, source: SourceInfo) async -> NSImage? {
        if source.kind == .image {
            guard let image = TinyClip.imageThumbnail(of: url, maxPixelSize: 240) else { return nil }
            return NSImage(cgImage: image, size: .zero)
        }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 240, height: 240)
        guard let image = try? await generator.image(at: CMTime(seconds: 1, preferredTimescale: 600)).image else { return nil }
        return NSImage(cgImage: image, size: .zero)
    }
}
