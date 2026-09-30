import AVFoundation
import Testing
@testable import TinyClipCore

/// These need the clips from scripts/make-clips.sh, in the folder named by TINYCLIP_CLIPS.
private let clips = ProcessInfo.processInfo.environment["TINYCLIP_CLIPS"].map { URL(fileURLWithPath: $0) }

@Suite(.enabled(if: clips != nil), .serialized)
final class ConversionTests {
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("tinyclip-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    func clip(_ name: String) throws -> URL {
        let original = clips!.appendingPathComponent(name)
        try #require(FileManager.default.fileExists(atPath: original.path), "Run scripts/make-clips.sh again to get \(name)")
        let copy = folder.appendingPathComponent(name)
        try FileManager.default.copyItem(at: original, to: copy)
        return copy
    }

    func convert(_ name: String, megabytes: Double) async throws -> (source: SourceInfo, result: TinyClipCore.Result) {
        let file = try clip(name)
        let source = try await TinyClip.inspect(file)
        return (source, try await TinyClip.convert(file, source: source, destination: Destination(megabytes: megabytes)))
    }

    func files() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    @Test(arguments: [
        ("noisy.mov", 5), ("screen.mov", 3), ("still.mov", 0.5), ("wide.mov", 10), ("phone.mov", 5),
        ("phone portrait.mov", 10), ("short.mov", 0.2), ("odd size, long audio.mp4", 1),
        ("late, short audio.mov", 2), ("two pictures.mov", 3), ("vp9.mp4", 0.8), ("ten bit.mp4", 1),
        ("untagged sd.mp4", 1), ("pcm audio.mov", 2), ("opus audio.mp4", 2),
    ] as [(String, Double)])
    func fitsAndPlaysEverywhere(name: String, megabytes: Double) async throws {
        let (source, result) = try await convert(name, megabytes: megabytes)
        #expect(try TinyClip.fileSize(result.url) == result.bytes)
        #expect(result.bytes <= Int64(megabytes * 1_000_000))
        #expect(try files().count == 2)

        let made = try await TinyClip.inspect(result.url)
        #expect(made.playsEverywhere)
        #expect(made.hasAudio == source.hasAudio)
        #expect(abs(made.duration - source.duration) < 0.1)
        #expect(made.width == result.plan.width && made.height == result.plan.height)
        #expect(abs(Double(made.width) / Double(made.height) - Double(source.width) / Double(source.height)) < 0.01)
    }

    @Test func soundThatStartsLateStaysInPlace() async throws {
        let (_, result) = try await convert("late, short audio.mov", megabytes: 2)
        let asset = AVURLAsset(url: result.url)
        let audio = try #require(try await asset.loadTracks(withMediaType: .audio).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: audio, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ])
        reader.add(output)
        reader.startReading()
        var firstSound: Double?
        while firstSound == nil, let sample = output.copyNextSampleBuffer() {
            let bytes = try sample.dataBuffer?.dataBytes() ?? Data()
            let isLoud = bytes.withUnsafeBytes { $0.bindMemory(to: Int16.self).contains { abs(Int($0)) > 1000 } }
            if isLoud { firstSound = sample.presentationTimeStamp.seconds }
        }
        #expect(abs(try #require(firstSound) - 2) < 0.2)
    }

    @Test func usesThePictureThatPlayersShow() async throws {
        #expect(try await TinyClip.inspect(clip("two pictures.mov")).width == 1920)
    }

    @Test func tenBitVideoIsConvertedEvenIfItIsSmall() async throws {
        let source = try await TinyClip.inspect(clip("ten bit.mp4"))
        #expect(!TinyClip.alreadyFits(source, limitBytes: 100_000_000))
    }

    @Test(arguments: ["pcm audio.mov", "opus audio.mp4", "alac audio.m4v"])
    func soundThatPhonesDontPlayIsConvertedEvenIfTheFileIsSmall(name: String) async throws {
        let source = try await TinyClip.inspect(clip(name))
        #expect(!TinyClip.alreadyFits(source, limitBytes: 100_000_000))
    }

    /// Reads the yellow, green and blue bars as RGB, from 0 to 255, one second in. It does its own maths so that
    /// macOS can't hide a mistake by guessing the colours.
    func bars(_ url: URL, isHD: Bool) async throws -> [Double] {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await TinyClip.mainVideoTrack(of: asset))
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        ])
        reader.add(output)
        reader.timeRange = CMTimeRange(start: CMTime(value: 1, timescale: 1), duration: .positiveInfinity)
        reader.startReading()
        let picture = try #require(output.copyNextSampleBuffer()?.imageBuffer)
        CVPixelBufferLockBaseAddress(picture, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(picture, .readOnly) }
        func value(_ plane: Int, _ row: Int, _ column: Int) -> Double {
            let start = CVPixelBufferGetBaseAddressOfPlane(picture, plane)! + row * CVPixelBufferGetBytesPerRowOfPlane(picture, plane)
            return Double(start.load(fromByteOffset: column, as: UInt8.self))
        }
        let (red, blue): (Double, Double) = isHD ? (0.2126, 0.0722) : (0.299, 0.114)
        let row = CVPixelBufferGetHeight(picture) / 4
        var colours: [Double] = []
        for place in [0.27, 0.49, 0.80] {
            let column = Int(Double(CVPixelBufferGetWidth(picture)) * place) / 2 * 2
            let y: Double = (value(0, row, column) - 16) / 219
            let cb: Double = (value(1, row / 2, column) - 128) / 224
            let cr: Double = (value(1, row / 2, column + 1) - 128) / 224
            let r: Double = y + 2 * (1 - red) * cr
            let b: Double = y + 2 * (1 - blue) * cb
            let g: Double = (y - red * r - blue * b) / (1 - red - blue)
            colours += [r, g, b].map { min(max($0, 0), 1) * 255 }
        }
        return colours
    }

    @Test(arguments: [("untagged hd.mp4", true, 1), ("untagged hd.mp4", true, 0.15),
                      ("untagged sd.mp4", false, 1), ("untagged sd.mp4", false, 0.1),
                      ("american sd.mp4", false, 1), ("european sd.mp4", false, 1)] as [(String, Bool, Double)])
    func coloursStayTheSame(name: String, isHD: Bool, megabytes: Double) async throws {
        let before = try await bars(clip(name), isHD: isHD)
        try FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        let after = try await bars(convert(name, megabytes: megabytes).result.url, isHD: true)
        let worst = zip(before, after).map { abs($0 - $1) }.max()!
        #expect(worst < 4, "\(before) became \(after)")
    }

    @Test func damagedVideoSaysSo() async throws {
        // Cut at the end, where most cameras and recorders write the index.
        let cut = try clip("late, short audio.mov")
        try shorten(cut)
        await #expect(throws: TinyClipError.damaged) { try await TinyClip.inspect(cut) }

        // TinyClip writes the index first, so this one still opens, and it is small enough to pass as fine.
        let (_, result) = try await convert("pcm audio.mov", megabytes: 2)
        try shorten(result.url)
        await #expect(throws: TinyClipError.damaged) { try await TinyClip.inspect(result.url) }
    }

    private func shorten(_ url: URL) throws {
        let file = try FileHandle(forWritingTo: url)
        try file.truncate(atOffset: UInt64(try TinyClip.fileSize(url)) * 6 / 10)
        try file.close()
    }

    @Test func previewShowsTheQualityOfThePlan() async throws {
        let file = try clip("noisy.mov")
        let source = try await TinyClip.inspect(file)
        let frames = AVAssetImageGenerator(asset: AVURLAsset(url: file))
        frames.requestedTimeToleranceBefore = .zero
        frames.requestedTimeToleranceAfter = .zero
        let original = try await frames.image(at: CMTime(seconds: source.duration / 2, preferredTimescale: 600)).image

        var scores: [Double] = []
        for limit in [100_000_000, 1_500_000] as [Int64] {
            let plan = TinyClip.plan(source, limitBytes: limit)
            let image = try await TinyClip.preview(file, source: source, plan: plan)
            #expect(image.width == plan.width && image.height == plan.height)
            scores.append(psnr(image, original))
        }
        #expect(scores[0] > scores[1] + 5, "\(scores)")
        #expect(try files() == ["noisy.mov"])
    }

    @Test(arguments: ["phone portrait.mov", "still.mov", "short.mov", "untagged sd.mp4"])
    func previewWorksAtEitherEnd(name: String) async throws {
        let file = try clip(name)
        let source = try await TinyClip.inspect(file)
        let plan = TinyClip.plan(source, limitBytes: 1_000_000)
        for seconds in [0, source.duration] {
            let image = try await TinyClip.preview(file, source: source, plan: plan, at: seconds)
            #expect(image.width == plan.width && image.height == plan.height)
        }
    }

    /// The preview's file starts two seconds earlier, here a moment before a frame.
    @Test func previewWorksJustBeforeAFrame() async throws {
        let file = try clip("noisy.mov")
        let source = try await TinyClip.inspect(file)
        let plan = TinyClip.plan(source, limitBytes: 100_000_000)
        _ = try await TinyClip.preview(file, source: source, plan: plan, at: 5 - 1 / 60_000)
    }

    /// Peak signal-to-noise ratio in decibels. Higher means closer, and both are stretched to the second one's size.
    private func psnr(_ first: CGImage, _ second: CGImage) -> Double {
        let count = second.width * second.height * 4
        let pixels = [first, second].map { image in
            var bytes = [UInt8](repeating: 0, count: count)
            let context = CGContext(data: &bytes, width: second.width, height: second.height, bitsPerComponent: 8,
                                    bytesPerRow: second.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: second.width, height: second.height))
            return bytes
        }
        // Every 97th value is plenty, and debug builds are slow.
        let errors = stride(from: 0, to: count, by: 97).map { pow(Double(pixels[0][$0]) - Double(pixels[1][$0]), 2) }
        return 10 * log10(255 * 255 * Double(errors.count) / errors.reduce(0, +))
    }

    @Test func framesAreDrawnAtTheFinalSize() async throws {
        let file = try clip("phone portrait.mov")
        let plan = TinyClip.plan(try await TinyClip.inspect(file), limitBytes: 2_000_000)
        let asset = AVURLAsset(url: file)
        let track = try #require(try await TinyClip.mainVideoTrack(of: asset))
        let composition = try await Encoder(asset: asset, duration: 4).composition(for: track, plan: plan)
        #expect(composition.renderSize == CGSize(width: plan.width, height: plan.height))
        #expect(plan.height < 3840 && plan.height > plan.width)
    }

    /// The software encoder took over four times this clip's length. The hardware one takes less than one.
    @Test func widePictureUsesTheHardwareEncoder() async throws {
        let start = Date()
        let (source, _) = try await convert("wide.mov", megabytes: 18)
        #expect(Date().timeIntervalSince(start) < source.duration * 2.5)
    }

    @Test func anAttemptFarOverTheLimitStopsEarly() async throws {
        let file = try clip("noisy.mov")
        let source = try await TinyClip.inspect(file)
        let encoder = Encoder(asset: AVURLAsset(url: file), duration: source.duration)
        let plan = TinyClip.plan(source, limitBytes: 25_000_000)
        func run(_ name: String, limit: Int64) async throws -> (EncodeOutcome, Duration) {
            let start = ContinuousClock.now
            let outcome = try await encoder.run(plan: plan, to: folder.appendingPathComponent(name), limitBytes: limit) { _ in }
            return (outcome, ContinuousClock.now - start)
        }
        let (whole, wholeTime) = try await run("whole.mp4", limit: 25_000_000)
        guard case .finished = whole else { Issue.record("The whole encode should fit"); return }
        let (stopped, stoppedTime) = try await run("stopped.mp4", limit: 2_000_000)
        guard case .overLimit(let bytes, let seconds) = stopped else { Issue.record("It should have stopped"); return }

        #expect(seconds < source.duration / 4)
        #expect(stoppedTime < wholeTime / 2, "\(stoppedTime) against \(wholeTime)")
        // The next attempt is planned from this guess, so it has to be roughly right.
        let guess = Double(bytes) / (await TinyClip.shareDone(of: file, at: seconds, duration: source.duration))
        let size = Double(try TinyClip.fileSize(folder.appendingPathComponent("whole.mp4")))
        #expect(abs(guess / size - 1) < 0.35, "guessed \(guess), was \(size)")
        #expect(try files() == ["noisy.mov", "whole.mp4"])
    }

    @Test func impossibleLimitLeavesNothingBehind() async throws {
        let file = try clip("two pictures.mov")
        let source = try await TinyClip.inspect(file)
        var working: URL?
        await #expect(throws: TinyClipError.self) {
            try await TinyClip.convert(file, source: source, destination: Destination(megabytes: 0.01),
                                      workingFolder: { working = $0 })
        }
        #expect(try files() == ["two pictures.mov"])
        #expect(!FileManager.default.fileExists(atPath: try #require(working).path))
    }

    /// Cancelling while the sound was being read used to hang or crash, but only at some moments.
    @Test(.timeLimit(.minutes(2))) func cancellingAtAnyMomentIsSafe() async throws {
        let file = try clip("noisy.mov")
        let source = try await TinyClip.inspect(file)
        await withTaskGroup(of: Void.self) { group in
            for moment in 1...40 {
                group.addTask {
                    let conversion = Task { try await TinyClip.convert(file, source: source, destination: Destination(megabytes: 25)) }
                    try? await Task.sleep(for: .milliseconds(moment * 15))
                    conversion.cancel()
                    _ = try? await conversion.value
                }
                if moment % 4 == 0 { await group.waitForAll() }
            }
        }
    }

    @Test func cancellingLeavesNothingBehind() async throws {
        let file = try clip("noisy.mov")
        let source = try await TinyClip.inspect(file)
        let (started, signal) = AsyncStream.makeStream(of: URL.self)
        let conversion = Task {
            var working: URL?
            return try await TinyClip.convert(file, source: source, destination: Destination(megabytes: 25),
                                             workingFolder: { working = $0 }) { _, _ in signal.yield(working!) }
        }
        var progress = started.makeAsyncIterator()
        let working = try #require(await progress.next())
        conversion.cancel()
        await #expect(throws: CancellationError.self) { try await conversion.value }
        #expect(try files() == ["noisy.mov"])
        #expect(!FileManager.default.fileExists(atPath: working.path))
    }
}
