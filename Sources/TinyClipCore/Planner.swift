import Foundation

public enum MediaKind: String, Equatable, Sendable, Codable {
    case video
    case image
}

public struct SourceInfo: Equatable, Sendable {
    public var kind: MediaKind
    public var bytes: Int64
    public var duration: Double
    /// Display size, after rotation.
    public var width: Int
    public var height: Int
    public var fps: Double
    public var videoBitrate: Double
    public var isH264: Bool
    public var isHDR: Bool
    public var hasAudio: Bool
    /// AAC, or no sound at all. Phones and browsers often stay silent for anything else in an MP4 or MOV.
    public var hasCommonAudio: Bool
    /// True for an image that actually has transparent pixels, so it must stay PNG instead of becoming JPEG.
    public var hasAlpha: Bool
    /// True for JPEG and PNG, which every browser and service accepts. False for HEIC, TIFF, WebP, etc.
    public var isCommonImageFormat: Bool

    public init(bytes: Int64, duration: Double, width: Int, height: Int, fps: Double,
                videoBitrate: Double, isH264: Bool, isHDR: Bool, hasAudio: Bool, hasCommonAudio: Bool = true,
                kind: MediaKind = .video, hasAlpha: Bool = false, isCommonImageFormat: Bool = true) {
        self.kind = kind
        self.bytes = bytes
        self.duration = duration
        self.width = width
        self.height = height
        self.fps = fps
        self.videoBitrate = videoBitrate
        self.isH264 = isH264
        self.isHDR = isHDR
        self.hasAudio = hasAudio
        self.hasCommonAudio = hasCommonAudio
        self.hasAlpha = hasAlpha
        self.isCommonImageFormat = isCommonImageFormat
    }

    public static func image(bytes: Int64, width: Int, height: Int, hasAlpha: Bool = false,
                             isCommonFormat: Bool = true) -> SourceInfo {
        SourceInfo(bytes: bytes, duration: 0, width: width, height: height, fps: 0, videoBitrate: 0,
                   isH264: false, isHDR: false, hasAudio: false, hasCommonAudio: true,
                   kind: .image, hasAlpha: hasAlpha, isCommonImageFormat: isCommonFormat)
    }

    /// H.264 in standard colour with AAC sound for videos; JPEG or PNG for photos.
    public var playsEverywhere: Bool {
        switch kind {
        case .video: isH264 && !isHDR && hasCommonAudio
        case .image: isCommonImageFormat
        }
    }
}

public enum Verdict: String, Sendable {
    case good
    /// Noticeably softer than the original.
    case soft
    /// Watchable, but blocky.
    case poor
    /// Not worth sending.
    case unusable
}

public struct Plan: Equatable, Sendable {
    public var width: Int
    public var height: Int
    public var fps: Double
    public var videoBitrate: Int
    /// 0 when the source has no audio.
    public var audioBitrate: Int
    public var audioChannels: Int
    public var verdict: Verdict
    /// Position in the quality ladder. Higher means a smaller picture.
    public var rung: Int
    /// Used for image previews so different size limits get separate cached results.
    public var targetBytes: Int64
    /// Optional pixel cap on the longer side for images.
    public var maxDimension: Int?

    public init(width: Int, height: Int, fps: Double, videoBitrate: Int, audioBitrate: Int,
                audioChannels: Int, verdict: Verdict, rung: Int, targetBytes: Int64 = 0, maxDimension: Int? = nil) {
        self.width = width
        self.height = height
        self.fps = fps
        self.videoBitrate = videoBitrate
        self.audioBitrate = audioBitrate
        self.audioChannels = audioChannels
        self.verdict = verdict
        self.rung = rung
        self.targetBytes = targetBytes
        self.maxDimension = maxDimension
    }

    public var shortSide: Int { min(width, height) }
}

public enum Planner {
    // Bits per pixel per frame. Measured with VMAF (0 to 100, compared at the source's
    // size) on six Apple aerials at 30 fps and two made-up recordings of scrolling code.
    // Camera footage at 0.03 scored 72 to 94 at 1080p, 76 to 80 at 4K and 62 to 85 at 360p.
    // A smaller picture with the same bits only won below about 0.02, and never won for the
    // recordings: 1964p at 0.01 scored 85, the same bits at 1080p scored 71.
    /// Below this, a smaller picture is as good or better.
    static let goodBPP = 0.03
    /// At 480p this scored about 25 to 50.
    static let floorBPP = 0.02
    /// Going from 0.10 to 0.15 added 2 or 3 points. More rarely shows, so the file may end up well under the limit.
    static let ceilingBPP = 0.15
    /// 360 and 240 are only used after an encode at 480 has missed the limit. With the same bits, 480 scored higher.
    static let shortSides = [2160, 1440, 1080, 720, 540, 480, 360, 240]
    static let smallestPlannedSide = 480
    /// The largest H.264 picture that phones play and the hardware encoder accepts (level 5.2).
    static let largestSide = 4096.0, largestArea = 4096.0 * 2304

    struct Rung { var width: Int, height: Int, fps: Double }

    static func ladder(for source: SourceInfo) -> [Rung] {
        let sourceShort = min(source.width, source.height), sourceLong = max(source.width, source.height)
        let shrink = min(1, largestSide / Double(sourceLong), (largestArea / Double(sourceShort * sourceLong)).squareRoot())
        let largest = shrink < 1 ? Int(Double(sourceShort) * shrink / 2) * 2 : sourceShort
        let sides = [largest] + shortSides.filter { $0 < largest }
        let rates = source.fps > 33 ? [source.fps, source.fps / (source.fps / 30).rounded(.up)] : [source.fps]
        return sides.flatMap { side in
            rates.map { fps in
                let scale = Double(side) / Double(sourceShort)
                return Rung(width: even(Double(source.width) * scale),
                            height: even(Double(source.height) * scale), fps: fps)
            }
        }
    }

    /// Picks the largest picture that `targetBytes` can carry well.
    public static func plan(_ source: SourceInfo, targetBytes: Double, minimumRung: Int = 0,
                            maxDimension: Int? = nil) -> Plan {
        if source.kind == .image {
            return planImage(source, targetBytes: targetBytes, maxDimension: maxDimension)
        }
        let total = targetBytes * 8 / max(source.duration, 0.1)
        let audio = source.hasAudio ? audioSettings(totalBitrate: total) : (bitrate: 0, channels: 0)
        let ladder = ladder(for: source)

        // Each frame and audio packet costs a few bytes in the MP4 index.
        let container = 16 * 8 * (source.fps + (source.hasAudio ? 47 : 0))
        let budget = max(total - Double(audio.bitrate) - container, 10_000)

        let sourceShort = min(source.width, source.height)
        let lastPlanned = ladder.lastIndex { min($0.width, $0.height) >= min(smallestPlannedSide, even(Double(sourceShort))) } ?? 0
        var index = min(minimumRung, ladder.count - 1)
        while index < lastPlanned, bpp(budget, ladder[index]) < goodBPP { index += 1 }
        let rung = ladder[index]

        // A still screen recording can average one frame a second, and nearly all of them are full pictures.
        var bitrate = min(budget, pixelRate(rung) * max(1, 10 / rung.fps) * ceilingBPP)
        if source.videoBitrate > 0 {
            // HEVC needs about 1.5 times the bits once it becomes H.264.
            bitrate = min(bitrate, source.videoBitrate * (source.isH264 ? 1 : 1.5))
        }
        return Plan(width: rung.width, height: rung.height, fps: rung.fps,
                    videoBitrate: Int(bitrate), audioBitrate: audio.bitrate, audioChannels: audio.channels,
                    verdict: verdict(budget: budget, rung: rung, source: source), rung: index)
    }

    /// Estimates the dimensions and quality verdict for an image. The actual encoder uses binary search
    /// to fill the limit accurately, so this stays fast for live forecasts.
    private static func planImage(_ source: SourceInfo, targetBytes: Double, maxDimension: Int?) -> Plan {
        let origW = max(1, source.width), origH = max(1, source.height)
        var width = origW, height = origH
        if let maxDimension, max(width, height) > maxDimension {
            let scale = Double(maxDimension) / Double(max(width, height))
            width = max(1, Int((Double(width) * scale).rounded()))
            height = max(1, Int((Double(height) * scale).rounded()))
        }

        let pixels = Double(width * height)
        // Typical high-quality JPEG sits around 0.14 B/px; transparent PNG scales roughly with the source's density.
        let bytesPerPixel: Double
        if source.hasAlpha {
            let sourceDensity = Double(source.bytes) / Double(max(1, origW * origH))
            bytesPerPixel = min(1.8, max(0.35, sourceDensity))
        } else {
            bytesPerPixel = 0.14
        }

        let estimatedBytes = pixels * bytesPerPixel
        if estimatedBytes > targetBytes {
            let scale = (targetBytes / estimatedBytes).squareRoot()
            width = max(1, Int((Double(width) * scale).rounded()))
            height = max(1, Int((Double(height) * scale).rounded()))
        }

        let shortSide = min(width, height)
        let origShort = min(origW, origH)
        let ratio = Double(shortSide) / Double(max(1, origShort))
        let imageVerdict: Verdict
        if shortSide < min(180, origShort) {
            imageVerdict = .unusable
        } else if shortSide < min(400, origShort) && ratio < 0.4 {
            imageVerdict = .poor
        } else if ratio < 0.75 && shortSide < 1200 {
            imageVerdict = .soft
        } else {
            imageVerdict = .good
        }

        return Plan(width: width, height: height, fps: 0, videoBitrate: 0, audioBitrate: 0, audioChannels: 0,
                    verdict: imageVerdict, rung: 0, targetBytes: Int64(targetBytes.rounded()), maxDimension: maxDimension)
    }

    /// Longest video, in seconds, that stays at `verdict` or better for this limit.
    public static func longestDuration(_ source: SourceInfo, limitBytes: Int64, atLeast verdict: Verdict) -> Double {
        guard source.kind == .video else { return 0 }
        let order: [Verdict] = [.unusable, .poor, .soft, .good]
        func passes(_ seconds: Double) -> Bool {
            var copy = source
            copy.duration = seconds
            let result = plan(copy, targetBytes: Double(limitBytes) * 0.95).verdict
            return order.firstIndex(of: result)! >= order.firstIndex(of: verdict)!
        }
        var low = 0.0, high = 36_000.0
        for _ in 0..<30 {
            let middle = (low + high) / 2
            if passes(middle) { low = middle } else { high = middle }
        }
        return low
    }

    static func verdict(budget: Double, rung: Rung, source: SourceInfo) -> Verdict {
        let short = min(rung.width, rung.height)
        let density = bpp(budget, rung)
        // An efficient source can need fewer bits than the threshold assumes.
        let matchesSource = source.videoBitrate > 0 && short == min(source.width, source.height)
            && budget >= source.videoBitrate * (source.isH264 ? 1 : 1.5)
        if matchesSource { return .good }
        if density < floorBPP || short < min(smallestPlannedSide, source.width, source.height) { return .unusable }
        if density < goodBPP { return .poor }
        if short >= min(1080, source.width, source.height) { return .good }
        return short >= 720 ? .soft : .poor
    }

    static func audioSettings(totalBitrate: Double) -> (bitrate: Int, channels: Int) {
        switch totalBitrate {
        case 1_500_000...: (128_000, 2)
        case 600_000...: (96_000, 2)
        case 300_000...: (64_000, 1)
        default: (48_000, 1)
        }
    }

    static func pixelRate(_ rung: Rung) -> Double { Double(rung.width * rung.height) * rung.fps }
    static func bpp(_ bitrate: Double, _ rung: Rung) -> Double { bitrate / pixelRate(rung) }
    static func even(_ value: Double) -> Int { max(2, Int((value / 2).rounded()) * 2) }
}
