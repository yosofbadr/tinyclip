import Testing
@testable import TinyClipCore

private func source(seconds: Double, width: Int = 1920, height: Int = 1080, fps: Double = 30,
                    bitrate: Double = 40_000_000, h264: Bool = true, audio: Bool = true) -> SourceInfo {
    SourceInfo(bytes: Int64(bitrate * seconds / 8), duration: seconds, width: width, height: height, fps: fps,
               videoBitrate: bitrate, isH264: h264, isHDR: false, hasAudio: audio)
}

@Test func shortVideoKeepsItsResolution() {
    let plan = TinyClip.plan(source(seconds: 30), limitBytes: 25_000_000)
    #expect(plan.height == 1080)
    #expect(plan.verdict == .good)
}

@Test func longerVideoGetsASmallerPicture() {
    let plan = TinyClip.plan(source(seconds: 120), limitBytes: 25_000_000)
    #expect(plan.height < 1080)
}

@Test func tenMinutesInTenMegabytesIsRefused() {
    #expect(TinyClip.plan(source(seconds: 600), limitBytes: 10_000_000).verdict == .unusable)
}

@Test(arguments: [5.0, 60, 300, 900]) func planStaysInsideTheBudget(seconds: Double) {
    let limit: Int64 = 25_000_000
    let plan = TinyClip.plan(source(seconds: seconds), limitBytes: limit)
    #expect(Double(plan.videoBitrate + plan.audioBitrate) * seconds / 8 < Double(limit))
}

@Test func neverEnlargesOrDistortsPortraitVideo() {
    let plan = TinyClip.plan(source(seconds: 200, width: 1080, height: 1920), limitBytes: 25_000_000)
    #expect(plan.height > plan.width)
    #expect(plan.width <= 1080)
    #expect(plan.width % 2 == 0 && plan.height % 2 == 0)
    #expect(abs(Double(plan.height) / Double(plan.width) - 16.0 / 9) < 0.02)
}

@Test func highFrameRateDropsToThirtyBeforeResolution() {
    let plan = TinyClip.plan(source(seconds: 80, fps: 60), limitBytes: 25_000_000)
    #expect(plan.height == 1080)
    #expect(plan.fps == 30)
}

@Test func neverUsesMoreBitsThanTheSource() {
    let plan = TinyClip.plan(source(seconds: 10, bitrate: 1_000_000), limitBytes: 100_000_000)
    #expect(plan.videoBitrate <= 1_000_000)
}

@Test func suggestedDurationReallyIsGood() {
    var video = source(seconds: 600)
    video.duration = Planner.longestDuration(video, limitBytes: 25_000_000, atLeast: .good)
    #expect(video.duration > 30)
    #expect(TinyClip.plan(video, limitBytes: 25_000_000).verdict == .good)
}

@Test func silentVideoGetsNoAudioTrack() {
    #expect(TinyClip.plan(source(seconds: 30, audio: false), limitBytes: 25_000_000).audioBitrate == 0)
}

@Test func longerVideoNeverGetsABetterVerdict() {
    let order: [Verdict] = [.good, .soft, .poor, .unusable]
    for size in [(3840, 2160), (3024, 1964), (1920, 1080), (640, 360)] {
        let ranks = stride(from: 5.0, to: 1500, by: 5).map { seconds in
            order.firstIndex(of: TinyClip.plan(source(seconds: seconds, width: size.0, height: size.1), limitBytes: 25_000_000).verdict)!
        }
        #expect(ranks == ranks.sorted())
        #expect(ranks.last == 3)
    }
}

/// Bigger H.264 pictures don't play on phones, and Macs encode them in software, five times slower.
@Test(arguments: [(5120, 1440), (6016, 3384), (3384, 6016), (4000, 4000)])
func hugePictureShrinksToWhatPhonesPlay(width: Int, height: Int) {
    let plan = TinyClip.plan(source(seconds: 5, width: width, height: height), limitBytes: 500_000_000)
    #expect(max(plan.width, plan.height) <= 4096)
    #expect(plan.width * plan.height <= 4096 * 2304)
    #expect(abs(Double(plan.width) / Double(plan.height) - Double(width) / Double(height)) < 0.01)
}

@Test func stillRecordingGetsEnoughBitsForFullPictures() {
    let still = source(seconds: 60, width: 3024, height: 1964, fps: 0.1, bitrate: 0)
    let plan = TinyClip.plan(still, limitBytes: 18_000_000)
    #expect(plan.height == 1964)
    #expect(plan.videoBitrate > 1_500_000)
}

@Test func smallVideoWithUncommonSoundIsConverted() {
    var video = source(seconds: 5)
    #expect(TinyClip.alreadyFits(video, limitBytes: video.bytes))
    video.hasCommonAudio = false
    #expect(!TinyClip.alreadyFits(video, limitBytes: video.bytes))
}

/// The app and the Raycast extension look presets up, and pick their logos, by id.
@Test func everyPresetIsFoundUnderItsOwnID() {
    #expect(Destination.presetIDs.starts(with: ["email", "discord", "whatsapp"]))
    #expect(Destination.presetIDs.count == Destination.presets.count)
    for id in Destination.presetIDs { #expect(Destination.presets[id]?.id == id) }
    #expect(Destination(megabytes: 25).id == "custom")
}
