import AVFoundation
import Observation
import TinyClipCore

/// The close-up beside the tiles: the middle of one frame, before and after.
/// Results are kept per plan, so going back to a tile shows its picture at once.
@MainActor @Observable
final class ResultPreview {
    /// Encodes a moment of the video the way the plan says, and returns the frame at that second.
    typealias Maker = (_ url: URL, _ source: SourceInfo, _ plan: Plan, _ second: Double) async throws -> CGImage

    struct Subject: Equatable {
        let url: URL
        let source: SourceInfo
        /// Nil when the original is small enough to send as it is.
        let plan: Plan?
    }

    /// The pictures' size on screen, in points. The chooser shows a few points less of the height.
    static let size = CGSize(width: 320, height: 264)

    private(set) var original: CGImage?
    private(set) var result: CGImage?
    private(set) var isLoading = false
    private(set) var hasFailed = false

    /// Pixels per point. One pixel of the video has to be one pixel of the screen, or the blur doesn't show.
    @ObservationIgnored var scale: CGFloat = 2 { didSet { if scale != oldValue { forget() } } }

    private let make: Maker
    /// Waits this long before encoding, so moving the pointer across the tiles doesn't start one for each.
    private let delay: Duration
    /// What is being shown, or nil while paused.
    private var subject: Subject?
    /// The video the pictures are of.
    private var url: URL?
    private var finished: [(plan: Plan, image: CGImage)] = []
    private var task: Task<Void, Never>?

    init(delay: Duration = .milliseconds(250), make: @escaping Maker = { try await TinyClip.preview($0, source: $1, plan: $2, at: $3) }) {
        self.delay = delay
        self.make = make
    }

    func show(_ new: Subject) {
        guard new != subject else { return }
        if new.url != url { forget() }
        pause()
        url = new.url
        subject = new
        result = finished.first { $0.plan == new.plan }?.image
        hasFailed = false
        isLoading = original == nil || (new.plan != nil && result == nil)
        guard isLoading else { return }
        task = Task {
            do {
                try await load(new)
            } catch {
                if !Task.isCancelled { hasFailed = true }
            }
            if !Task.isCancelled { isLoading = false }
        }
    }

    /// Stops working, but keeps what is already there.
    func pause() {
        task?.cancel()
        task = nil
        isLoading = false
        subject = nil
    }

    private func forget() {
        pause()
        url = nil
        original = nil
        result = nil
        finished = []
    }

    private func load(_ subject: Subject) async throws {
        let second = subject.source.duration / 2
        let full = CGSize(width: subject.source.width, height: subject.source.height)
        // A picture with fewer pixels than that gives a smaller piece of the same shape.
        let pixels = min(scale, full.width / Self.size.width, full.height / Self.size.height)
        let piece = CGSize(width: max(1, (Self.size.width * pixels).rounded()),
                           height: max(1, (Self.size.height * pixels).rounded()))
        if original == nil {
            let frame: CGImage = if subject.source.kind == .image {
                try TinyClip.imageFrame(of: subject.url)
            } else {
                try await Self.frame(of: subject.url, at: second)
            }
            try Task.checkCancellation()
            original = try middle(of: frame, shownAt: full, size: piece)
        }
        guard let plan = subject.plan, result == nil else { return }
        try await Task.sleep(for: delay)
        let frame = try await make(subject.url, subject.source, plan, second)
        try Task.checkCancellation()
        let image = try middle(of: frame, shownAt: full, size: piece)
        finished = finished.suffix(23) + [(plan, image)]
        result = image
    }

    private static func frame(of url: URL, at second: Double) async throws -> CGImage {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        return try await generator.image(at: CMTime(seconds: second, preferredTimescale: 600)).image
    }
}

/// Cuts a piece from the middle of a frame, after stretching the frame to `full`. A smaller result is
/// stretched to the original's size, as a player would do, so both pieces show the same part of the picture.
/// It draws a new image because a cropped `CGImage` keeps the whole frame in memory.
private func middle(of frame: CGImage, shownAt full: CGSize, size: CGSize) throws -> CGImage {
    let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    context?.interpolationQuality = .high
    context?.draw(frame, in: CGRect(x: ((size.width - full.width) / 2).rounded(), y: ((size.height - full.height) / 2).rounded(),
                                    width: full.width, height: full.height))
    guard let image = context?.makeImage() else { throw TinyClipError("The preview could not be drawn.") }
    return image
}
