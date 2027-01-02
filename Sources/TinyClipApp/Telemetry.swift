import AVFoundation
import Foundation
import TinyClipCore

extension AppPulse {
    static let shared = AppPulse(
        config: AppPulseConfig(
            app: "tinyclip",
            processName: "TinyClip",
            defaultTelemetryEnabled: false
        )
    )
}

struct SanitizedError: LocalizedError, Sendable {
    let kind: String
    let detail: String

    var errorDescription: String? { "\(kind): \(detail)" }
}

enum Telemetry {
    static func preset(for destination: Destination) -> String {
        Destination.presets[destination.id] != nil ? destination.id : "custom"
    }

    static func inputExtension(for url: URL) -> String {
        inputExtension(forFilename: url.lastPathComponent)
    }

    static func inputExtension(forFilename filename: String) -> String {
        let raw = (filename as NSString).pathExtension.lowercased()
        let cleaned = String(raw.unicodeScalars.filter { $0.isASCII && CharacterSet.alphanumerics.contains($0) }.prefix(12))
        return cleaned.isEmpty ? "none" : cleaned
    }

    static func hasQualityWarning(forecast: Verdict?, result: Verdict?) -> Bool {
        [forecast, result].contains { $0 == .poor || $0 == .unusable }
    }

    static func errorKind(for error: Error) -> String {
        if let error = error as? TinyClipError {
            return tinyClipErrorKind(for: error.message)
        }
        var next: NSError? = error as NSError
        while let current = next {
            switch (current.domain, current.code) {
            case (NSCocoaErrorDomain, NSFileWriteOutOfSpaceError),
                 (NSPOSIXErrorDomain, Int(ENOSPC)),
                 (AVFoundationErrorDomain, AVError.diskFull.rawValue):
                return "disk_full"
            case (NSCocoaErrorDomain, NSFileWriteNoPermissionError),
                 (NSCocoaErrorDomain, NSFileWriteVolumeReadOnlyError):
                return "write_permission"
            case (NSCocoaErrorDomain, NSFileReadNoPermissionError),
                 (NSPOSIXErrorDomain, Int(EACCES)),
                 (NSPOSIXErrorDomain, Int(EPERM)):
                return "read_permission"
            case (NSCocoaErrorDomain, NSFileNoSuchFileError),
                 (NSCocoaErrorDomain, NSFileReadNoSuchFileError):
                return "file_missing"
            default:
                next = current.userInfo[NSUnderlyingErrorKey] as? NSError
            }
        }
        let nsError = error as NSError
        switch nsError.domain {
        case AVFoundationErrorDomain: return "avfoundation_\(nsError.code)"
        case NSCocoaErrorDomain: return "cocoa_\(nsError.code)"
        case NSPOSIXErrorDomain: return "posix_\(nsError.code)"
        default: return "unknown"
        }
    }

    /// Strips system error text that may contain filenames or paths before handing an error to AppPulse.
    static func sanitizedError(_ error: Error) -> Error {
        if error is TinyClipError { return error }
        let kind = errorKind(for: error)
        let nsError = error as NSError
        return SanitizedError(kind: kind, detail: "\(nsError.domain) (\(nsError.code)) — \(explain(error))")
    }

    static func failureSummary(stage: String, preset: String? = nil, inputExt: String? = nil, error: Error) -> String {
        let meta = [preset, inputExt].compactMap { $0 }.joined(separator: ", ")
        let header = meta.isEmpty ? stage : "\(stage) (\(meta))"
        return "\(header) — \(errorKind(for: error)): \(explain(error))"
    }

    private static func tinyClipErrorKind(for message: String) -> String {
        if message.contains("moved or deleted") { return "file_missing" }
        if message.contains("damaged or incomplete") { return "damaged_video" }
        if message.contains("MKV, WebM and AVI") { return "unsupported_format" }
        if message.contains("no video in it") { return "no_video_track" }
        if message.contains("no length") { return "zero_duration" }
        if message.contains("can't play the kind of video") { return "undecodable_video" }
        if message.contains("could not be brought under") { return "over_limit" }
        if message.contains("new file is incomplete") { return "incomplete_output" }
        if message.contains("could not be read") { return "reader_failed" }
        if message.contains("could not be written") { return "writer_failed" }
        return "tinyclip_error"
    }
}
