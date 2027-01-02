import AppKit
import AVFoundation
import Observation
import TinyClipCore

/// One job: the videos it was given, and what is happening to them. A window or a panel shows it.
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

    /// The chooser's tiles, in order: the presets, then a size of the user's own.
    nonisolated static let choices = Destination.presetIDs + [custom]
    nonisolated static let custom = "custom"

    private(set) var phase: Phase = .empty { didSet { if phase != oldValue { updatePreview(); phaseChanged(self) } } }
    /// Everything the job was asked to handle, including files that turn out to be unreadable.
    private(set) var files: [URL] = []
    private(set) var videos: [Video] = []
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
    private(set) var lastFailureSummary: String?

    /// The tile that Return converts for.
    var selection: String { didSet { updatePreview() } }
    /// The tile under the pointer. The preview shows it without selecting it.
    var hovered: String? { didSet { updatePreview() } }
    /// The size in the custom tile. 0 while the field doesn't hold a usable number.
    var customMegabytes: Double {
        didSet {
            if customMegabytes > 0 { defaults.customMegabytes = customMegabytes }
            updatePreview()
        }
    }
    let preview: ResultPreview
    var isChoosingFiles = false
    /// True while the results are being dragged out.
    var isDragging = false

    @ObservationIgnored var phaseChanged: (JobModel) -> Void = { _ in }
    @ObservationIgnored let pulse: AppPulse

    private let defaults: UserDefaults
    private let store: TemporaryStore
    private let pasteboard: NSPasteboard
    private var copiedChangeCount = 0
    /// The original for each entry in `results`.
    private var originals: [URL] = []
    private var task: Task<Void, Never>?

    init(defaults: UserDefaults = .standard, pasteboard: NSPasteboard = .general,
         store: TemporaryStore = TemporaryStore(), preview: ResultPreview? = nil,
         pulse: AppPulse = .shared) {
        self.defaults = defaults
        self.pasteboard = pasteboard
        self.store = store
        self.preview = preview ?? ResultPreview()
        self.pulse = pulse
        customMegabytes = defaults.customMegabytes > 0 ? defaults.customMegabytes : 25
        selection = defaults.lastChoice.flatMap { Self.choices.contains($0) ? $0 : nil } ?? Self.choices[0]
    }

    var totalBytes: Int64 { videos.reduce(0) { $0 + $1.source.bytes } }
    var lifetime: Lifetime { defaults.temporaryLifetime }

    /// Reads the videos, then calls `next` if at least one of them can be used.
    func load(_ urls: [URL], then next: @escaping () -> Void = {}) {
        guard !urls.isEmpty, phase != .converting else { return }
        task?.cancel()
        files = urls
        videos = []
        results = []
        unreadable = []
        failures = []
        lastFailureSummary = nil
        phase = .loading
        task = Task {
            for url in urls {
                do {
                    let source = try await TinyClip.inspect(url)
                    let thumbnail = await Self.thumbnail(for: url)
                    if Task.isCancelled { return }
                    videos.append(Video(url: url, source: source, thumbnail: thumbnail))
                } catch {
                    if Task.isCancelled { return }
                    let inputExt = Telemetry.inputExtension(for: url)
                    unreadable.append(Problem(name: url.lastPathComponent, reason: explain(error)))
                    lastFailureSummary = Telemetry.failureSummary(stage: "inspect", inputExt: inputExt, error: error)
                }
            }
            guard !videos.isEmpty else {
                phase = .failed(problems.count == 1 ? problems[0].reason : summary(of: problems))
                return
            }
            phase = .choosing
            next()
        }
    }

    /// Shows a problem that isn't about a video, such as a link that makes no sense.
    func fail(_ message: String) {
        lastFailureSummary = "link — \(AppPulse.sanitize(message, preserveNewlines: false))"
        phase = .failed(message)
    }

    func errorReportContext(fallback: String? = nil) -> String {
        if let lastFailureSummary, !lastFailureSummary.isEmpty { return lastFailureSummary }
        if !problems.isEmpty {
            return Array(Set(problems.map(\.reason))).sorted().joined(separator: "; ")
        }
        if let fallback {
            let cleaned = AppPulse.sanitize(fallback, preserveNewlines: false)
            if !cleaned.isEmpty { return cleaned }
        }
        return "TinyClip error"
    }

    /// The destination a tile stands for, or nil while the custom size isn't usable.
    func destination(for choice: String) -> Destination? {
        if choice != Self.custom { return Destination.presets[choice] }
        return customMegabytes > 0 ? Destination(megabytes: customMegabytes) : nil
    }

    /// What this destination would do to the videos.
    func forecast(for destination: Destination) -> Forecast? {
        TinyClip.forecast(videos.map(\.source), limitBytes: destination.limitBytes)
    }

    /// True when the result would be too poor to send without asking.
    func needsConfirmation(for destination: Destination) -> Bool {
        forecast(for: destination)?.verdict == .unusable
    }

    func select(_ destination: Destination) {
        let preset = Self.choices.first { Destination.presets[$0] == destination }
        if preset == nil { customMegabytes = Double(destination.limitBytes) / 1_000_000 }
        selection = preset ?? Self.custom
    }

    /// Moves through the grid. Going down to a short last row lands on its last tile.
    func moveSelection(_ direction: Direction, columns: Int = Chooser.columns) {
        guard phase == .choosing, let index = Self.choices.firstIndex(of: selection) else { return }
        let last = Self.choices.count - 1
        let target = switch direction {
        case .left: index - 1
        case .right: index + 1
        case .up: index - columns
        case .down: index / columns < last / columns ? min(index + columns, last) : index
        }
        if Self.choices.indices.contains(target) { selection = Self.choices[target] }
    }

    func convertSelection() {
        if let destination = destination(for: selection) { convert(for: destination) }
    }

    /// The tile the preview is about.
    var shownChoice: String { hovered ?? selection }

    private func updatePreview() {
        guard phase == .choosing, let destination = destination(for: shownChoice),
              let video = hardestVideo(for: destination) else { return preview.pause() }
        let fits = TinyClip.alreadyFits(video.source, limitBytes: destination.limitBytes)
        preview.show(.init(url: video.url, source: video.source,
                           plan: fits ? nil : TinyClip.plan(video.source, limitBytes: destination.limitBytes)))
    }

    /// The video that decides the forecast.
    private func hardestVideo(for destination: Destination) -> Video? {
        let forecast = forecast(for: destination)
        return videos.first { TinyClip.forecast([$0.source], limitBytes: destination.limitBytes) == forecast } ?? videos.first
    }

    func convert(for destination: Destination) {
        guard phase == .choosing else { return }
        self.destination = destination
        defaults.lastChoice = selection
        progress = 0
        currentIndex = 0
        isRetrying = false
        results = []
        originals = []
        resultBytes = 0
        failures = []
        lastFailureSummary = nil
        phase = .converting
        let folder = defaults.keepsFiles ? nil : store.folder
        let preset = Telemetry.preset(for: destination)
        task = Task {
            let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Converting video")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            for (index, video) in videos.enumerated() {
                currentIndex = index
                isRetrying = false
                let inputExt = Telemetry.inputExtension(for: video.url)
                let forecastVerdict = TinyClip.forecast([video.source], limitBytes: destination.limitBytes)?.verdict
                pulse.track("compress_started", properties: [
                    "preset": preset,
                    "input_ext": inputExt,
                ])
                do {
                    let hadQualityWarning: Bool
                    if TinyClip.alreadyFits(video.source, limitBytes: destination.limitBytes) {
                        results.append(video.url)
                        resultBytes += video.source.bytes
                        hadQualityWarning = false
                    } else {
                        if folder != nil { try store.create() }
                        let count = Double(videos.count)
                        let result = try await TinyClip.convert(video.url, source: video.source, destination: destination, in: folder, progress: { attempt, fraction in
                            Task { @MainActor in
                                guard self.phase == .converting, self.currentIndex == index else { return }
                                self.isRetrying = attempt > 1
                                self.progress = (Double(index) + fraction) / count
                            }
                        })
                        results.append(result.url)
                        resultBytes += result.bytes
                        hadQualityWarning = Telemetry.hasQualityWarning(forecast: forecastVerdict, result: result.plan.verdict)
                    }
                    originals.append(video.url)
                    pulse.track("compress_succeeded", properties: [
                        "preset": preset,
                        "input_ext": inputExt,
                        "quality_warning": hadQualityWarning ? "true" : "false",
                    ])
                } catch is CancellationError {
                    phase = .choosing
                    return
                } catch {
                    let errorKind = Telemetry.errorKind(for: error)
                    failures.append(Problem(name: video.url.lastPathComponent, reason: explain(error)))
                    lastFailureSummary = Telemetry.failureSummary(stage: "compress", preset: preset, inputExt: inputExt, error: error)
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
        lastFailureSummary = nil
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

    /// True when every video was small enough to send as it is.
    var usedOriginals: Bool { !results.isEmpty && results == originals }

    /// True while a finished file is in the app's folder and will be deleted.
    var hasTemporaryResults: Bool { results.contains(where: store.contains) }

    /// True when the clipboard has everything and there is nothing left to say.
    var canCloseItself: Bool { phase == .finished && problems.isEmpty && isOnClipboard && !isDragging }

    /// Copies the finished files beside their originals. The clipboard still points at the first copy.
    func keepResults() {
        guard phase == .finished, let destination else { return }
        failures = []
        var keptCount = 0
        for (index, file) in results.enumerated() where store.contains(file) {
            do {
                results[index] = try TinyClip.keep(file, beside: originals[index], destination: destination)
                keptCount += 1
            } catch {
                failures.append(Problem(name: file.lastPathComponent, reason: explain(error)))
                lastFailureSummary = Telemetry.failureSummary(stage: "keep", error: error)
                pulse.captureError(Telemetry.sanitizedError(error), context: "keep")
            }
        }
        if keptCount > 0 {
            pulse.track("kept_file", properties: [
                "preset": Telemetry.preset(for: destination),
            ])
        }
    }

    func showInFinder() { NSWorkspace.shared.activateFileViewerSelecting(results) }

    private static func thumbnail(for url: URL) async -> NSImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 240, height: 240)
        guard let image = try? await generator.image(at: CMTime(seconds: 1, preferredTimescale: 600)).image else { return nil }
        return NSImage(cgImage: image, size: .zero)
    }
}
