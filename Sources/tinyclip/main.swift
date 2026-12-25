import AppKit
import TinyClipCore

setvbuf(stdout, nil, _IOLBF, 0)

let presetList = (Destination.presetIDs + Destination.imagePresetIDs.filter { !Destination.presetIDs.contains($0) })

let usage = """
Make a video or photo small enough to send.

  tinyclip <file>... --for \(presetList.joined(separator: "|"))
  tinyclip <file>... --max <megabytes>

  tinyclip <file>... --forecast [--max <megabytes>]

  --forecast         Print what each destination would do, as JSON
  --check            Show what would happen without writing a file
  --force            Convert even if the result will look bad
  --copy             Put the new file on the clipboard, ready to paste
  --output <folder>  Save the new file there instead of beside the original
  --json             Print the results as JSON once everything is done
  --version          Print the version

Exit codes: 0 done, 1 failed, 2 wrong usage, 3 stopped because it would look bad
"""

func fail(_ message: String, code: Int32) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

var files: [URL] = []
var destination: Destination?
var outputFolder: URL?
var checkOnly = false, force = false, copy = false, forecastOnly = false, json = false

var arguments = Array(CommandLine.arguments.dropFirst())
while !arguments.isEmpty {
    let argument = arguments.removeFirst()
    switch argument {
    case "--for":
        guard let name = arguments.first, let preset = Destination.allPresets[name.lowercased()] else {
            fail("--for needs one of: \(presetList.joined(separator: ", "))", code: 2)
        }
        arguments.removeFirst()
        destination = preset
    case "--max":
        guard let text = arguments.first, let size = Double(text), size.isFinite, (0.1...1_000_000).contains(size) else {
            fail("--max needs a size in megabytes, such as --max 25", code: 2)
        }
        arguments.removeFirst()
        destination = Destination(megabytes: size)
    case "--output":
        var isFolder: ObjCBool = false
        guard let path = arguments.first, FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue else {
            fail("--output needs a folder that exists", code: 2)
        }
        arguments.removeFirst()
        outputFolder = URL(fileURLWithPath: path, isDirectory: true)
    case "--check": checkOnly = true
    case "--forecast": forecastOnly = true
    case "--force": force = true
    case "--copy": copy = true
    case "--json": json = true
    case "--version": print(version()); exit(0)
    case "-h", "--help": print(usage); exit(0)
    case _ where argument.hasPrefix("--"): fail("Unknown option \(argument)\n\n\(usage)", code: 2)
    default: files.append(URL(fileURLWithPath: argument))
    }
}
guard !files.isEmpty else { fail(usage, code: 2) }
if forecastOnly { await printForecast(files, custom: destination) }
guard let destination else { fail(usage, code: 2) }

// Ctrl-C must not leave a half-written file behind.
nonisolated(unsafe) var temporaryFolder: URL?
var signalSources: [DispatchSourceSignal] = []
for number in [SIGINT, SIGTERM] {
    signal(number, SIG_IGN)
    let handler = DispatchSource.makeSignalSource(signal: number, queue: .global())
    handler.setEventHandler {
        if let temporaryFolder { try? FileManager.default.removeItem(at: temporaryFolder) }
        fail("\nCancelled. The original is unchanged.", code: 130)
    }
    handler.resume()
    signalSources.append(handler)
}

/// Progress for people. With --json, only the report is printed.
func say(_ text: String) { if !json { print(text) } }
func megabytes(_ bytes: Int64) -> String { formatNumber(Double(bytes) / 1_000_000) + " MB" }
func clock(_ seconds: Double) -> String {
    let total = Int(seconds)
    return total >= 3600
        ? String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
        : String(format: "%d:%02d", total / 60, total % 60)
}

let limit = destination.limitBytes
let interactive = isatty(STDOUT_FILENO) == 1 && !json
var report = ConversionReport()
var outputs: [URL] = []
var exitCode: Int32 = 0

for file in files {
    let name = file.lastPathComponent
    var entry = ConversionReport.Entry(path: file.path)
    defer { report.results.append(entry) }
    do {
        let source = try await TinyClip.inspect(file)
        if source.kind == .image {
            say("\(name): \(megabytes(source.bytes)), \(source.width)x\(source.height)")
        } else {
            say("\(name): \(megabytes(source.bytes)), \(source.width)x\(source.height), \(clock(source.duration))")
        }
        if TinyClip.alreadyFits(source, destination: destination) {
            say("  Already fits \(destination.name). Nothing to do.")
            outputs.append(file)
            entry.status = .alreadyFits
            entry.output = file.path
            entry.bytes = source.bytes
            entry.width = source.width
            entry.height = source.height
            continue
        }

        let plan = TinyClip.plan(source, destination: destination)
        entry.status = .planned
        entry.verdict = plan.verdict
        entry.width = plan.width
        entry.height = plan.height
        if source.kind == .image {
            say("  Plan: \(plan.width)x\(plan.height), up to \(megabytes(limit))")
        } else {
            say("  Plan: \(plan.width)x\(plan.height) at \(formatNumber(plan.fps)) fps, up to \(megabytes(limit))")
        }
        if plan.verdict != .good {
            let description = switch plan.verdict {
            case .soft: "It will look noticeably softer than the original."
            case .poor: "It will look blocky."
            default: "It will look too bad to be worth sending."
            }
            if source.kind == .video {
                let better = Planner.longestDuration(source, limitBytes: limit, atLeast: .good)
                say("  Warning: \(description) \(megabytes(limit)) looks good up to about \(clock(better)) of this video.")
            } else {
                say("  Warning: \(description)")
            }
        }
        if checkOnly { continue }
        if plan.verdict == .unusable, !force {
            say(source.kind == .image ? "  Stopped. Use a larger limit, or add --force."
                                      : "  Stopped. Trim it, use a larger limit, or add --force.")
            exitCode = max(exitCode, 3)
            entry.status = .stopped
            entry.message = "It would look too bad to be worth sending."
            continue
        }

        let start = Date()
        let verb = source.kind == .image ? "Compressing" : "Converting"
        let result = try await TinyClip.convert(file, source: source, destination: destination, in: outputFolder,
                                               workingFolder: { temporaryFolder = $0 }) { attempt, fraction in
            guard interactive else { return }
            let retry = source.kind == .video && attempt > 1 ? " (try \(attempt))" : ""
            print("\r  \(verb)\(retry): \(Int(fraction * 100))%   ", terminator: "")
            fflush(stdout)
        }
        if interactive { print("\r", terminator: "") }
        let seconds = formatNumber(Date().timeIntervalSince(start))
        say("  Done: \(megabytes(result.bytes)), \(result.plan.width)x\(result.plan.height), \(seconds) s, \(result.attempts) \(result.attempts == 1 ? "try" : "tries")")
        say("  \(result.url.path)")
        outputs.append(result.url)
        entry.status = .converted
        entry.output = result.url.path
        entry.bytes = result.bytes
        entry.verdict = result.plan.verdict
        entry.width = result.plan.width
        entry.height = result.plan.height
    } catch {
        FileHandle.standardError.write(Data("  \(name): \(error.localizedDescription)\n".utf8))
        exitCode = 1
        entry = .init(path: file.path, message: error.localizedDescription)
    }
}

if copy, !checkOnly, !outputs.isEmpty {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.writeObjects(outputs as [NSURL])
    say("Copied to the clipboard.")
    report.copied = true
}
if json { printJSON(report) }
exit(exitCode)
