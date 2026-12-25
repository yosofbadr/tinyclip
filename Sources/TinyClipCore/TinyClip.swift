import AVFoundation
import VideoToolbox

public struct Result: Sendable {
    public let url: URL
    public let bytes: Int64
    public let plan: Plan
    public let attempts: Int
}

/// What a destination would do to a set of files. With several, the worst one decides.
public struct Forecast: Equatable, Sendable {
    /// Short side of the picture after converting. 0 when nothing needs converting.
    public let shortSide: Int
    public let verdict: Verdict
    public let alreadyFits: Bool
    /// Seconds of the hardest video that would still look good. 0 for photos.
    public let goodFor: Double
    public let mediaKind: MediaKind
    /// Planned pixel dimensions for photos (0 when nothing needs converting).
    public let width: Int
    public let height: Int

    public init(shortSide: Int, verdict: Verdict, alreadyFits: Bool, goodFor: Double,
                mediaKind: MediaKind = .video, width: Int = 0, height: Int = 0) {
        self.shortSide = shortSide
        self.verdict = verdict
        self.alreadyFits = alreadyFits
        self.goodFor = goodFor
        self.mediaKind = mediaKind
        self.width = width
        self.height = height
    }
}

public enum TinyClip {
    static let maximumAttempts = 6

    public static func isImage(_ url: URL) -> Bool { ImageEncoder.isImageFile(url) }

    public static func imageFrame(of url: URL) throws -> CGImage { try ImageEncoder.loadImage(of: url) }

    public static func imageThumbnail(of url: URL, maxPixelSize: Int = 240) -> CGImage? {
        ImageEncoder.thumbnail(of: url, maxPixelSize: maxPixelSize)
    }

    public static func inspect(_ url: URL) async throws -> SourceInfo {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw TinyClipError("The file has been moved or deleted.")
        }
        if ImageEncoder.isImageFile(url) {
            return try ImageEncoder.inspect(url)
        }
        // VP9 in an MP4 is common in downloads, and macOS only decodes it for apps that ask.
        VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_VP9)
        let asset = AVURLAsset(url: url)
        let main: AVAssetTrack?
        let duration: Double
        do {
            main = try await mainVideoTrack(of: asset)
            duration = try await asset.load(.duration).seconds
        } catch let error as AVError where error.code == .fileFailedToParse {
            throw TinyClipError.damaged
        } catch {
            throw TinyClipError("macOS can't open this file. MKV, WebM and AVI are not supported.")
        }
        if isCutShort(url) { throw TinyClipError.damaged }
        guard let track = main else { throw TinyClipError("This file has no video in it.") }
        guard duration.isFinite, duration > 0 else { throw TinyClipError("This video has no length.") }
        guard try await track.load(.isDecodable) else {
            throw TinyClipError("macOS can't play the kind of video in this file.")
        }

        let (size, transform, fps, bitrate, formats, traits) = try await track.load(
            .naturalSize, .preferredTransform, .nominalFrameRate, .estimatedDataRate,
            .formatDescriptions, .mediaCharacteristics)
        let shown = CGRect(origin: .zero, size: size).applying(transform)
        var hasAudio = false, isAAC = true
        for audio in try await asset.loadTracks(withMediaType: .audio) where try await audio.load(.isEnabled) {
            hasAudio = true
            for format in try await audio.load(.formatDescriptions)
            where ![.mpeg4AAC, .mpeg4AAC_HE, .mpeg4AAC_HE_V2].contains(format.mediaSubType) { isAAC = false }
        }
        return SourceInfo(
            bytes: try fileSize(url), duration: duration,
            width: Int(abs(shown.width).rounded()), height: Int(abs(shown.height).rounded()),
            fps: fps > 0 ? Double(fps) : 30, videoBitrate: Double(bitrate),
            isH264: formats.allSatisfy(isCommonH264),
            isHDR: traits.contains(.containsHDRVideo), hasAudio: hasAudio, hasCommonAudio: isAAC)
    }

    /// Some files carry a second picture, such as a thumbnail or a depth map. Players show the enabled one.
    static func mainVideoTrack(of asset: AVAsset) async throws -> AVAssetTrack? {
        let tracks = try await asset.loadTracks(withMediaType: .video)
        for track in tracks where try await track.load(.isEnabled) { return track }
        return tracks.first
    }

    /// Phones and browsers don't play the H.264 profiles above High, such as 10-bit and 4:4:4.
    private static func isCommonH264(_ format: CMFormatDescription) -> Bool {
        guard format.mediaSubType == .h264 else { return false }
        let atoms = CMFormatDescriptionGetExtension(
            format, extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Any]
        guard let configuration = atoms?["avcC"] as? Data, configuration.count > 1 else { return true }
        let profile = configuration[configuration.startIndex + 1]
        return profile <= 100
    }

    public static func plan(_ source: SourceInfo, limitBytes: Int64, maxDimension: Int? = nil) -> Plan {
        let target = source.kind == .image ? Double(limitBytes) : Double(limitBytes) * 0.95
        return Planner.plan(source, targetBytes: target, maxDimension: maxDimension)
    }

    public static func plan(_ source: SourceInfo, destination: Destination) -> Plan {
        plan(source, limitBytes: destination.limitBytes, maxDimension: destination.maxDimension)
    }

    /// True when the original can be sent as it is.
    public static func alreadyFits(_ source: SourceInfo, limitBytes: Int64, maxDimension: Int? = nil) -> Bool {
        guard source.bytes <= limitBytes, source.playsEverywhere else { return false }
        if source.kind == .image, let maxDimension, max(source.width, source.height) > maxDimension { return false }
        return true
    }

    public static func alreadyFits(_ source: SourceInfo, destination: Destination) -> Bool {
        alreadyFits(source, limitBytes: destination.limitBytes, maxDimension: destination.maxDimension)
    }

    public static func forecast(_ sources: [SourceInfo], limitBytes: Int64, maxDimension: Int? = nil) -> Forecast? {
        guard !sources.isEmpty else { return nil }
        let kind: MediaKind = sources.allSatisfy { $0.kind == .image } ? .image : .video
        let pending = sources.filter { !alreadyFits($0, limitBytes: limitBytes, maxDimension: maxDimension) }
        guard !pending.isEmpty else {
            return Forecast(shortSide: 0, verdict: .good, alreadyFits: true, goodFor: 0, mediaKind: kind)
        }
        let order: [Verdict] = [.unusable, .poor, .soft, .good]
        let plans = pending.map { (source: $0, plan: plan($0, limitBytes: limitBytes, maxDimension: maxDimension)) }
        let worst = plans.min {
            (order.firstIndex(of: $0.plan.verdict)!, $0.plan.shortSide) < (order.firstIndex(of: $1.plan.verdict)!, $1.plan.shortSide)
        }!
        return Forecast(shortSide: worst.plan.shortSide, verdict: worst.plan.verdict, alreadyFits: false,
                        goodFor: Planner.longestDuration(worst.source, limitBytes: limitBytes, atLeast: .good),
                        mediaKind: worst.source.kind, width: worst.plan.width, height: worst.plan.height)
    }

    public static func forecast(_ sources: [SourceInfo], destination: Destination) -> Forecast? {
        forecast(sources, limitBytes: destination.limitBytes, maxDimension: destination.maxDimension)
    }

    /// Writes a new file that is never larger than the limit, in `folder` or else beside the original.
    /// `workingFolder` receives the temporary folder, so the caller can delete it if interrupted.
    public static func convert(_ url: URL, source: SourceInfo, destination: Destination, in folder: URL? = nil,
                               workingFolder: (URL) -> Void = { _ in },
                               progress: @escaping (_ attempt: Int, _ fraction: Double) -> Void = { _, _ in }
    ) async throws -> Result {
        if source.kind == .image {
            return try convertImage(url, source: source, destination: destination, in: folder,
                                    workingFolder: workingFolder, progress: progress)
        }
        let limit = destination.limitBytes
        let folder = folder ?? url.deletingLastPathComponent()
        // AVAssetWriter can leave a second copy next to its output, so it gets a folder of its own.
        // This folder is on the same disk as the new file, which makes the final move instant.
        let working = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                  appropriateFor: folder, create: true)
        workingFolder(working)
        defer { try? FileManager.default.removeItem(at: working) }
        let temporary = working.appendingPathComponent("tinyclip.mp4")

        let encoder = Encoder(asset: try await withColourTags(AVURLAsset(url: url)), duration: source.duration)
        var target = Double(limit) * 0.95
        var rung = 0
        var missesAtRung = 0

        for attempt in 1...maximumAttempts {
            try? FileManager.default.removeItem(at: temporary)
            let plan = Planner.plan(source, targetBytes: target, minimumRung: rung)
            let outcome = try await encoder.run(plan: plan, to: temporary, limitBytes: limit) {
                progress(attempt, $0)
            }

            let size: Double
            switch outcome {
            case .finished: size = Double(try fileSize(temporary))
            case .overLimit(let bytes, let seconds):
                size = Double(bytes) / (await shareDone(of: url, at: seconds, duration: source.duration))
            }
            if case .finished = outcome, size <= Double(limit) {
                try await verify(temporary, expectedDuration: source.duration)
                try Task.checkCancellation()
                let output = freeURL(in: folder, base: url.deletingPathExtension().lastPathComponent,
                                     suffix: destination.name)
                try FileManager.default.moveItem(at: temporary, to: output)
                return Result(url: output, bytes: Int64(size), plan: plan, attempts: attempt)
            }

            // The encoder overshot. Ask for less, and shrink the picture if that isn't enough.
            target *= Double(limit) / size * 0.95
            missesAtRung = plan.rung == rung ? missesAtRung + 1 : 1
            rung = missesAtRung >= 2 ? plan.rung + 1 : plan.rung
            if missesAtRung >= 2 { missesAtRung = 0 }
        }
        throw TinyClipError("This video could not be brought under \(formatNumber(Double(limit) / 1e6)) MB. No file was written.")
    }

    private static func convertImage(_ url: URL, source: SourceInfo, destination: Destination, in folder: URL?,
                                     workingFolder: (URL) -> Void,
                                     progress: @escaping (_ attempt: Int, _ fraction: Double) -> Void) throws -> Result {
        let limit = destination.limitBytes
        let folder = folder ?? url.deletingLastPathComponent()
        let working = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                  appropriateFor: folder, create: true)
        workingFolder(working)
        defer { try? FileManager.default.removeItem(at: working) }

        let encoded = try ImageEncoder.encode(url, source: source, limitBytes: limit,
                                              maxDimension: destination.maxDimension, progress: progress)
        try Task.checkCancellation()
        let temporary = working.appendingPathComponent("tinyclip.\(encoded.fileExtension)")
        try encoded.data.write(to: temporary, options: .atomic)
        let bytes = try fileSize(temporary)
        guard bytes <= limit else {
            throw TinyClipError("This image could not be brought under \(formatNumber(Double(limit) / 1e6)) MB. No file was written.")
        }
        let output = freeURL(in: folder, base: url.deletingPathExtension().lastPathComponent,
                             suffix: destination.name, fileExtension: encoded.fileExtension)
        try FileManager.default.moveItem(at: temporary, to: output)
        let plan = Plan(width: encoded.width, height: encoded.height, fps: 0, videoBitrate: 0,
                        audioBitrate: 0, audioChannels: 0,
                        verdict: Planner.plan(source, targetBytes: Double(limit), maxDimension: destination.maxDimension).verdict,
                        rung: 0, targetBytes: limit, maxDimension: destination.maxDimension)
        return Result(url: output, bytes: bytes, plan: plan, attempts: encoded.attempts)
    }

    /// How much of the work is done at `seconds`, from 0 to 1. Used to guess the full size of an unfinished encode.
    /// Busy stretches also take up more of the original, so a frame's place in that file tells more than the clock.
    /// It returns the larger of the two, because a guess that is too big costs quality and one too small only time.
    static func shareDone(of url: URL, at seconds: Double, duration: Double) async -> Double {
        let byTime = seconds / duration
        guard let track = try? await mainVideoTrack(of: AVURLAsset(url: url)),
              let first = track.makeSampleCursorAtFirstSampleInDecodeOrder(),
              let last = track.makeSampleCursorAtLastSampleInDecodeOrder(),
              let now = track.makeSampleCursor(presentationTimeStamp: CMTime(seconds: seconds, preferredTimescale: 60_000))
        else { return min(max(byTime, 0.01), 1) }
        let start = first.currentSampleStorageRange.offset, end = last.currentSampleStorageRange.offset
        let byPlace = end > start ? Double(now.currentSampleStorageRange.offset - start) / Double(end - start) : 0
        return min(max(byTime, byPlace, 0.01), 1)
    }

    /// The frame at `seconds`, or in the middle, as it will look after converting.
    /// Encodes the two seconds before it too, because the first frames get more bits than the rest.
    public static func preview(_ url: URL, source: SourceInfo, plan: Plan, at seconds: Double? = nil) async throws -> CGImage {
        if source.kind == .image {
            let limit = plan.targetBytes > 0 ? plan.targetBytes : source.bytes
            return try ImageEncoder.preview(url, source: source, limitBytes: limit, maxDimension: plan.maxDimension)
        }
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("tinyclip-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let file = temporary.appendingPathComponent("preview.mp4")

        let end = min(max(seconds ?? source.duration / 2, 0), source.duration)
        let start = max(0, end - 2)
        // One more frame, so there is a picture at `end` itself.
        let length = end - start + 1 / plan.fps
        var silent = plan
        silent.audioBitrate = 0
        let encoder = Encoder(asset: try await withColourTags(AVURLAsset(url: url)), duration: source.duration)
        _ = try await encoder.run(plan: silent, to: file, limitBytes: .max, part: start..<(start + length)) { _ in }

        let frames = AVAssetImageGenerator(asset: AVURLAsset(url: file))
        frames.requestedTimeToleranceBefore = .zero
        frames.requestedTimeToleranceAfter = .zero
        return try await frames.image(at: CMTime(value: Int64(((end - start) * 60_000).rounded()), timescale: 60_000)).image
    }

    /// Copies a finished file beside the original and returns where it went.
    public static func keep(_ file: URL, beside original: URL, destination: Destination) throws -> URL {
        let ext = file.pathExtension.isEmpty ? "mp4" : file.pathExtension
        let output = freeURL(in: original.deletingLastPathComponent(),
                             base: original.deletingPathExtension().lastPathComponent,
                             suffix: destination.name, fileExtension: ext)
        try FileManager.default.copyItem(at: file, to: output)
        return output
    }

    static func verify(_ url: URL, expectedDuration: Double) async throws {
        let asset = AVURLAsset(url: url)
        let (playable, duration) = try await asset.load(.isPlayable, .duration)
        guard playable, abs(duration.seconds - expectedDuration) < max(0.5, expectedDuration * 0.01) else {
            throw TinyClipError("The new file is incomplete, so it was deleted.")
        }
    }

    static func freeURL(in folder: URL, base: String, suffix: String, fileExtension: String = "mp4") -> URL {
        var candidate = folder.appendingPathComponent("\(base) (\(suffix)).\(fileExtension)")
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base) (\(suffix) \(number)).\(fileExtension)")
            number += 1
        }
        return candidate
    }

    static func fileSize(_ url: URL) throws -> Int64 {
        (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
    }
}
