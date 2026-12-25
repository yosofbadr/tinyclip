import AVFoundation
import TinyClipCore

/// The words the window and the panel share.
extension JobModel {
    /// The file's name, or how many there are.
    var name: String {
        let shown = phase == .finished ? results : videos.isEmpty ? files : videos.map(\.url)
        if shown.count == 1 { return shown[0].lastPathComponent }
        if !videos.isEmpty {
            if videos.allSatisfy({ $0.source.kind == .image }) { return "\(shown.count) photos" }
            if videos.allSatisfy({ $0.source.kind == .video }) { return "\(shown.count) videos" }
            return "\(shown.count) files"
        }
        if files.allSatisfy(TinyClip.isImage) { return "\(shown.count) photos" }
        return "\(shown.count) videos"
    }

    /// What went wrong, above the reason.
    var failureTitle: String {
        if files.isEmpty { return "TinyClip can't use this link" }
        return "Can't \(videos.isEmpty ? "open" : "shrink") \(name)"
    }

    /// The button that starts the job. It says so when the result will look bad.
    var convertTitle: String {
        let forecast = destination(for: selection).flatMap(forecast)
        if forecast?.alreadyFits == true { return videos.count == 1 ? "Copy Original" : "Copy Originals" }
        return switch forecast?.verdict {
        case .poor, .unusable: "Convert Anyway"
        default: "Convert"
        }
    }

    var progressText: String {
        if phase == .loading { return "Reading…" }
        if isRetrying { return "Too big, trying again smaller…" }
        let verb = mediaKind == .image ? "Compressing" : "Converting"
        var text = videos.count > 1 ? "\(verb) \(currentIndex + 1) of \(videos.count)" : verb
        if let destination {
            let isPreset = Destination.allPresets.values.contains(destination)
            text += isPreset ? " for \(destination.name)" : " to fit \(destination.name)"
        }
        return "\(text), \(Int(progress * 100))%"
    }

    var copiedText: String {
        if !hasTemporaryResults, !usedOriginals {
            return isOnClipboard ? "Saved next to file and copied." : "Saved next to file."
        }
        if !isOnClipboard { return "Something else is on the clipboard now." }
        if usedOriginals { return results.count == 1 ? "Already fits. Original copied." : "Already fit. Originals copied." }
        return "Copied. Press ⌘V to paste."
    }

    var sizeChange: String {
        results.count == videos.count && resultBytes != totalBytes
            ? "\(sizeText(totalBytes)) to \(sizeText(resultBytes))" : sizeText(resultBytes)
    }
}

extension Forecast {
    var opinion: String {
        switch verdict {
        case .good: "good"
        case .soft: "soft"
        case .poor: "poor"
        case .unusable: "very poor"
        }
    }

    /// "720p, soft" for videos; "2048×2048, good" for photos.
    var summary: String {
        if alreadyFits { return "Already fits" }
        if mediaKind == .image { return "\(width)×\(height), \(opinion)" }
        return "\(resolutionName(shortSide)), \(opinion)"
    }

    /// One line about what to expect.
    func advice(for destination: Destination) -> String {
        if alreadyFits { return "Small enough already. TinyClip copies the original." }
        if mediaKind == .image {
            switch verdict {
            case .good: return "Should look close to the original."
            case .soft: return "Fine detail will be slightly softer."
            case .poor, .unusable: return "\(sizeText(destination.limitBytes)) is very small for an image this size."
            }
        }
        switch verdict {
        case .good: return "Should look close to the original."
        case .soft: return "Small text and fine detail will be softer."
        case .poor, .unusable:
            let limit = sizeText(destination.limitBytes)
            return goodFor < 1 ? "\(limit) is too small for good quality."
                : "\(limit) fits about \(clockText(goodFor)) of this video at good quality."
        }
    }
}

extension JobModel.Problem {
    var text: String { "\(name): \(reason)" }
}

/// The first few problems. A long batch can have more than a window can show.
func summary(of problems: [JobModel.Problem]) -> String {
    let problems = problems.map(\.text)
    let shown = problems.count > 4 ? problems.prefix(3) + ["And \(problems.count - 3) more."] : problems[...]
    return shown.joined(separator: "\n")
}

func sizeText(_ bytes: Int64) -> String {
    if bytes < 1_000_000 { return "\(min(999, max(1, Int((Double(bytes) / 1_000).rounded())))) KB" }
    let megabytes = Double(bytes) / 1_000_000
    return megabytes >= 1000 ? "\(formatNumber(megabytes / 1000)) GB" : "\(formatNumber(megabytes)) MB"
}

func clockText(_ seconds: Double) -> String {
    let total = Int(seconds)
    return total >= 3600
        ? String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
        : String(format: "%d:%02d", total / 60, total % 60)
}

/// Says what happened and what to do about it. System errors can hold paths, codes or nothing useful.
func explain(_ error: Error) -> String {
    if let error = error as? TinyClipError { return error.message }
    var next: NSError? = error as NSError
    while let error = next {
        switch (error.domain, error.code) {
        case (NSCocoaErrorDomain, NSFileWriteOutOfSpaceError), (NSPOSIXErrorDomain, Int(ENOSPC)),
             (AVFoundationErrorDomain, AVError.diskFull.rawValue):
            return "The disk is full. Free up some space, then try again."
        case (NSCocoaErrorDomain, NSFileWriteNoPermissionError), (NSCocoaErrorDomain, NSFileWriteVolumeReadOnlyError):
            return "TinyClip can't save in this folder. Move the file somewhere else, then try again."
        case (NSCocoaErrorDomain, NSFileReadNoPermissionError), (NSPOSIXErrorDomain, Int(EACCES)), (NSPOSIXErrorDomain, Int(EPERM)):
            return "TinyClip isn't allowed to read this file. Move it to another folder, then try again."
        case (NSCocoaErrorDomain, NSFileNoSuchFileError), (NSCocoaErrorDomain, NSFileReadNoSuchFileError):
            return "The file has been moved or deleted."
        default:
            next = error.userInfo[NSUnderlyingErrorKey] as? NSError
        }
    }
    return "macOS couldn't process this file. Try again, or open it in Preview or QuickTime Player."
}
