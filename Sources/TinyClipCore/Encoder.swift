import AVFoundation

public struct TinyClipError: LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }

    static let damaged = TinyClipError("The video is damaged or incomplete.")
}

enum EncodeOutcome {
    case finished
    /// Stopped early, after this many seconds of video, because the file was already far over the limit.
    case overLimit(bytes: Int64, seconds: Double)
}

/// Runs one encode with Apple's hardware H.264 encoder.
struct Encoder {
    let asset: AVAsset
    let duration: Double

    /// `part` is the stretch to encode, in seconds. Nil means all of it.
    func run(plan: Plan, to url: URL, limitBytes: Int64, part: Range<Double>? = nil,
             progress: @escaping (Double) -> Void) async throws -> EncodeOutcome {
        guard let videoTrack = try await TinyClip.mainVideoTrack(of: asset) else {
            throw TinyClipError("This file has no video in it.")
        }
        var audioTracks: [AVAssetTrack] = []
        for track in try await asset.loadTracks(withMediaType: .audio) where try await track.load(.isEnabled) {
            audioTracks.append(track)
        }

        // `CMTime(seconds:)` rounds down, which can turn the start of a frame into the end of the one before.
        func time(_ seconds: Double) -> CMTime { CMTime(value: Int64((seconds * 60_000).rounded()), timescale: 60_000) }
        let start = time(part?.lowerBound ?? 0), end = time(min(part?.upperBound ?? duration, duration))

        let reader = try AVAssetReader(asset: asset)
        if part != nil { reader.timeRange = CMTimeRange(start: start, end: end) }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true

        let videoOutput = AVAssetReaderVideoCompositionOutput(videoTracks: [videoTrack], videoSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        ])
        let composition = try await composition(for: videoTrack, plan: plan)
        videoOutput.videoComposition = composition
        videoOutput.alwaysCopiesSampleData = false
        reader.add(videoOutput)

        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: plan.width,
            AVVideoHeightKey: plan.height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: plan.videoBitrate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoH264EntropyModeKey: AVVideoH264EntropyModeCABAC,
                AVVideoExpectedSourceFrameRateKey: max(1, Int(plan.fps.rounded())),
                AVVideoMaxKeyFrameIntervalDurationKey: 4,
            ],
        ])
        videoInput.expectsMediaDataInRealTime = false
        // A part can start just before a frame. At the usual 600 ticks a second, that frame and the sliver
        // before it get the same time, and then macOS can't show any frame of the file.
        if part != nil { videoInput.mediaTimeScale = 60_000 }
        writer.add(videoInput)

        var pumps = [Pump(output: videoOutput, input: videoInput, label: "video")]

        if plan.audioBitrate > 0, !audioTracks.isEmpty {
            let audioOutput = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: plan.audioChannels,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ])
            audioOutput.alwaysCopiesSampleData = false
            reader.add(audioOutput)
            let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: plan.audioChannels,
                AVEncoderBitRateKey: plan.audioBitrate,
            ])
            audioInput.expectsMediaDataInRealTime = false
            writer.add(audioInput)
            pumps.append(Pump(output: audioOutput, input: audioInput, label: "audio"))
        }

        guard reader.startReading() else { throw reader.error ?? TinyClipError("The video could not be read.") }
        guard writer.startWriting() else { throw writer.error ?? TinyClipError("The new file could not be written.") }
        writer.startSession(atSourceTime: start)

        let monitor = Monitor(url: url, limitBytes: limitBytes, duration: duration, progress: progress)
        pumps[0].onSample = monitor.check
        await withTaskCancellationHandler {
            await withTaskGroup(of: Void.self) { group in
                for pump in pumps { group.addTask { await pump.run(until: { monitor.stopped }) } }
            }
        } onCancel: {
            monitor.cancel()
        }

        if Task.isCancelled {
            reader.cancelReading()
            writer.cancelWriting()
            throw CancellationError()
        }

        if let (bytes, seconds) = monitor.excess {
            reader.cancelReading()
            writer.cancelWriting()
            return .overLimit(bytes: bytes, seconds: seconds)
        }
        if reader.status == .failed {
            writer.cancelWriting()
            // An invalid cursor means the file's index points past its end.
            if let code = (reader.error as? AVError)?.code,
               [.decodeFailed, .fileFailedToParse, .invalidSampleCursor].contains(code) { throw TinyClipError.damaged }
            let reason = reader.error.map { " (\($0.localizedDescription))" } ?? ""
            throw TinyClipError("The video could not be read to the end\(reason).")
        }
        // A full disk ends the writer early, and ending it again would crash.
        guard writer.status == .writing else {
            throw writer.error ?? TinyClipError("The new file could not be written.")
        }
        // Holds the last frame to the end. Without this, a still screen recording comes out short.
        writer.endSession(atSourceTime: end)
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw writer.error ?? TinyClipError("The new file could not be finished.")
        }
        return .finished
    }

    /// Applies rotation, converts HDR to standard colour and drops frames the plan doesn't need.
    /// It draws at the final size: composing a 4K frame first and shrinking it later takes twice as long.
    func composition(for track: AVAssetTrack, plan: Plan) async throws -> AVVideoComposition {
        let (size, rotation, sourceFPS) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate)
        let shown = CGRect(origin: .zero, size: size).applying(rotation)
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        layer.setTransform(rotation
            .concatenating(CGAffineTransform(translationX: -shown.minX, y: -shown.minY))
            .concatenating(CGAffineTransform(scaleX: Double(plan.width) / shown.width,
                                             y: Double(plan.height) / shown.height)), at: .zero)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: .positiveInfinity)
        instruction.layerInstructions = [layer]

        let composition = AVMutableVideoComposition()
        composition.instructions = [instruction]
        composition.renderSize = CGSize(width: plan.width, height: plan.height)
        composition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        composition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        composition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        composition.frameDuration = CMTime(seconds: 1 / plan.fps, preferredTimescale: 60_000)
        if plan.fps >= Double(sourceFPS) - 1 {
            composition.sourceTrackIDForFrameTiming = track.trackID
        }
        return composition
    }
}

/// Moves samples from one reader output to one writer input.
private final class Pump: @unchecked Sendable {
    let output: AVAssetReaderOutput
    let input: AVAssetWriterInput
    let queue: DispatchQueue
    var onSample: ((Double) -> Void)?
    private var done = false

    init(output: AVAssetReaderOutput, input: AVAssetWriterInput, label: String) {
        self.output = output
        self.input = input
        queue = DispatchQueue(label: "tinyclip.\(label)")
    }

    /// `stopped` is checked before each read. Cancelling the reader while another pump is reading
    /// from it can crash or hang, so the encoder does that only after every pump has returned.
    func run(until stopped: @escaping () -> Bool) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            input.requestMediaDataWhenReady(on: queue) { [self] in
                while !done, input.isReadyForMoreMediaData {
                    if !stopped(), let sample = output.copyNextSampleBuffer(), input.append(sample) {
                        onSample?(CMSampleBufferGetPresentationTimeStamp(sample).seconds)
                    } else {
                        done = true
                        input.markAsFinished()
                        continuation.resume()
                    }
                }
            }
        }
    }
}

/// Reports progress, and stops an encode that is far over the limit.
private final class Monitor: @unchecked Sendable {
    let url: URL
    let limitBytes: Int64
    let duration: Double
    let progress: (Double) -> Void
    private var frames = 0
    private let lock = NSLock()
    private var cancelled = false
    private var tooBig: (Int64, Double)?

    func cancel() { lock.withLock { cancelled = true } }
    var stopped: Bool { lock.withLock { cancelled || tooBig != nil } }
    var excess: (Int64, Double)? { lock.withLock { tooBig } }

    init(url: URL, limitBytes: Int64, duration: Double, progress: @escaping (Double) -> Void) {
        self.url = url
        self.limitBytes = limitBytes
        self.duration = duration
        self.progress = progress
    }

    func check(at time: Double) {
        frames += 1
        guard frames % 30 == 0 else { return }
        progress(min(max(time / duration, 0.01), 1))
        // An encode heading over the limit can still end below it, if the busy part came first. One slightly
        // over is worth finishing, because the exact size makes the next attempt a better fit.
        let written = bytesWritten()
        if written - limitBytes > limitBytes / 2 { lock.withLock { tooBig = (written, time) } }
    }

    /// Until it finishes, the writer keeps the video in "name.mp4.sb-…" and the file itself stays empty.
    private func bytesWritten() -> Int64 {
        let folder = url.deletingLastPathComponent()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasPrefix(url.lastPathComponent) }
            .compactMap { try? TinyClip.fileSize(folder.appendingPathComponent($0)) }.max() ?? 0
    }
}
