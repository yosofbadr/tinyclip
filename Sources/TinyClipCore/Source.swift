import AVFoundation

extension TinyClip {
    /// The same video with its colour spelled out, if macOS would get it wrong.
    static func withColourTags(_ asset: AVAsset) async throws -> AVAsset {
        guard let video = try await mainVideoTrack(of: asset) else { return asset }
        let (formats, rotation) = try await video.load(.formatDescriptions, .preferredTransform)
        let fixes = formats.map(colourFix)
        if fixes.allSatisfy({ $0 == nil }) { return asset }

        // A file on disk can't be changed, but a composition of its tracks can.
        let copy = AVMutableComposition()
        func add(_ track: AVAssetTrack) async throws -> AVMutableCompositionTrack? {
            let range = try await track.load(.timeRange)
            let added = copy.addMutableTrack(withMediaType: track.mediaType, preferredTrackID: track.trackID)
            try added?.insertTimeRange(range, of: track, at: range.start)
            return added
        }
        guard let picture = try await add(video) else { return asset }
        picture.preferredTransform = rotation
        for (format, fix) in zip(formats, fixes) {
            guard let fix else { continue }
            let size = CMVideoFormatDescriptionGetDimensions(format)
            let extensions = (CMFormatDescriptionGetExtensions(format) as? [CFString: Any] ?? [:]).merging(fix) { $1 }
            var tagged: CMFormatDescription?
            CMVideoFormatDescriptionCreate(allocator: nil, codecType: CMFormatDescriptionGetMediaSubType(format),
                                           width: size.width, height: size.height,
                                           extensions: extensions as CFDictionary, formatDescriptionOut: &tagged)
            picture.replaceFormatDescription(format, with: tagged)
        }
        for track in try await asset.loadTracks(withMediaType: .audio) where try await track.load(.isEnabled) {
            _ = try await add(track)
        }
        return copy
    }

    /// The colour tags to use instead of the file's own, or nil if macOS already reads it correctly.
    ///
    /// macOS marks standard-definition colour as BT.709 without converting it, which turns yellow towards orange.
    /// It does convert when the matrix is the only difference, so the primaries become BT.709 here.
    /// Untagged video counts as BT.709 from 720 lines up and BT.601 below, as in most players.
    private static func colourFix(for format: CMFormatDescription) -> [CFString: Any]? {
        func tag(_ key: CFString) -> CFString? {
            CMFormatDescriptionGetExtension(format, extensionKey: key).map { $0 as! CFString }
        }
        let primaries = tag(kCMFormatDescriptionExtension_ColorPrimaries)
        let transfer = tag(kCMFormatDescriptionExtension_TransferFunction)
        var matrix = tag(kCMFormatDescriptionExtension_YCbCrMatrix)

        if primaries == nil, transfer == nil, matrix == nil {
            // JPEG is BT.601 at every size.
            let isHD = CMVideoFormatDescriptionGetDimensions(format).height >= 720 && format.mediaSubType != .jpeg
            matrix = isHD ? kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2 : kCMFormatDescriptionYCbCrMatrix_ITU_R_601_4
        } else {
            // Codes 5 and 6 are BT.601 in Europe and America, and 1 is BT.709. In practice their transfer functions match.
            // macOS converts the rest correctly, such as the P3 primaries of a phone.
            guard let given = matrix, [5, 6].contains(CVYCbCrMatrixGetIntegerCodePointForString(given)),
                  primaries.map({ [5, 6].contains(CVColorPrimariesGetIntegerCodePointForString($0)) }) ?? true,
                  transfer.map({ [1, 5, 6].contains(CVTransferFunctionGetIntegerCodePointForString($0)) }) ?? true
            else { return nil }
            matrix = kCMFormatDescriptionYCbCrMatrix_ITU_R_601_4
        }
        return [
            kCMFormatDescriptionExtension_ColorPrimaries: kCMFormatDescriptionColorPrimaries_ITU_R_709_2,
            kCMFormatDescriptionExtension_TransferFunction: kCMFormatDescriptionTransferFunction_ITU_R_709_2,
            kCMFormatDescriptionExtension_YCbCrMatrix: matrix!,
        ]
    }

    /// MP4 and MOV files are a row of boxes that start with their size and type. After a broken download
    /// the last one is longer than what is left of the file. Such a file can still open and play for a while.
    static func isCutShort(_ url: URL) -> Bool {
        guard let file = try? FileHandle(forReadingFrom: url), let end = try? file.seekToEnd() else { return false }
        defer { try? file.close() }
        var position: UInt64 = 0
        while end - position >= 16 {
            guard (try? file.seek(toOffset: position)) != nil,
                  let header = try? file.read(upToCount: 16), header.count == 16 else { return false }
            func number(_ bytes: Range<Int>) -> UInt64 { header[bytes].reduce(0) { $0 << 8 | UInt64($1) } }
            // A size of 1 means the real one follows the type. 0 means "the rest of the file".
            let size = number(0..<4) == 1 ? number(8..<16) : number(0..<4)
            guard size >= 8 else { return false }
            if size > end - position {
                // Anything else here is junk after the video, which players ignore.
                return ["mdat", "moov", "moof"].contains(String(decoding: header[4..<8], as: UTF8.self))
            }
            position += size
        }
        return false
    }
}
