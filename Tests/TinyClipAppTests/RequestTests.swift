import Foundation
import Testing
@testable import TinyClipApp
@testable import TinyClipCore

struct RequestTests {
    static let good: [(String, Request)] = [
        ("tinyclip://convert?file=/a.mov&for=email", .convert([file("/a.mov")], Destination.presets["email"]!)),
        ("tinyclip://convert?file=%2Fmy%20clips%2F100%25%20%26%20%2B%3F%23.mov&for=discord",
         .convert([file("/my clips/100% & +?#.mov")], Destination.presets["discord"]!)),
        ("tinyclip://convert?file=/a+b.mov&for=whatsapp", .convert([file("/a+b.mov")], Destination.presets["whatsapp"]!)),
        ("tinyclip://convert?file=/%C3%A9t%C3%A9.mov&file=/b.mov&max=12.5",
         .convert([file("/été.mov"), file("/b.mov")], Destination(megabytes: 12.5))),
        ("tinyclip://convert?max=0.1&file=/a.mov", .convert([file("/a.mov")], Destination(megabytes: 0.1))),
        ("tinyclip://convert?file=/a.mov&max=1000000", .convert([file("/a.mov")], Destination(megabytes: 1_000_000))),
        ("TINYCLIP://Convert/?file=/a.mov&for=email", .convert([file("/a.mov")], Destination.presets["email"]!)),
        ("tinyclip://convert?file=/a.png&for=github-profile",
         .convert([file("/a.png")], Destination.imagePresets["github-profile"]!)),
        ("tinyclip://convert?file=/a.mov&for=discord&keep=true",
         .convert([file("/a.mov")], Destination.presets["discord"]!, keep: true)),
        ("tinyclip://convert?file=/a.mov&max=5&keep=false",
         .convert([file("/a.mov")], Destination(megabytes: 5), keep: false)),
        ("tinyclip://open?file=/a.mov&file=/b.mov", .open([file("/a.mov"), file("/b.mov")])),
        ("tinyclip://quick?file=/a.png&file=/b.mov", .quick([file("/a.png"), file("/b.mov")])),
        ("tinyclip://quick?file=/a.png&keep=true", .quick([file("/a.png")], keep: true)),
    ]

    static let bad = [
        "tinyclip://", "tinyclip:convert?file=/a.mov&for=email", "tinyclip://delete?file=/a.mov",
        "other://convert?file=/a.mov&for=email", "tinyclip://convert/more?file=/a.mov&for=email",
        // Files
        "tinyclip://open", "tinyclip://convert?for=email", "tinyclip://convert?file=&for=email", "tinyclip://convert?file&for=email",
        "tinyclip://convert?file=a.mov&for=email", "tinyclip://convert?file=~/a.mov&for=email",
        "tinyclip://convert?file=file:///a.mov&for=email", "tinyclip://convert?file=/a.mov&file=b.mov&for=email",
        "tinyclip://convert?file=%FF&for=email", "tinyclip://convert?file=/a%00.mov&for=email",
        // Destinations
        "tinyclip://convert?file=/a.mov", "tinyclip://convert?file=/a.mov&for=", "tinyclip://convert?file=/a.mov&for=custom",
        "tinyclip://convert?file=/a.mov&for=Email", "tinyclip://convert?file=/a.mov&for=email&for=discord",
        "tinyclip://convert?file=/a.mov&for=email&max=5", "tinyclip://open?file=/a.mov&for=email",
        // Sizes
        "tinyclip://convert?file=/a.mov&max=", "tinyclip://convert?file=/a.mov&max=0", "tinyclip://convert?file=/a.mov&max=0.09",
        "tinyclip://convert?file=/a.mov&max=1000001", "tinyclip://convert?file=/a.mov&max=-5", "tinyclip://convert?file=/a.mov&max=1,5",
        "tinyclip://convert?file=/a.mov&max=1e3", "tinyclip://convert?file=/a.mov&max=nan", "tinyclip://convert?file=/a.mov&max=inf",
        "tinyclip://convert?file=/a.mov&max=5MB", "tinyclip://convert?file=/a.mov&max=1.2.3",
        // Keep flag & anything else
        "tinyclip://convert?file=/a.mov&for=email&keep=yes",
        "tinyclip://convert?file=/a.mov&for=email&keep=true&keep=false",
        "tinyclip://open?file=/a.mov&keep=true",
        "tinyclip://quick",
        "tinyclip://quick?file=/a.png&for=github-profile",
        "tinyclip://convert?file=/a.mov&for=email&quality=high",
    ]

    static func file(_ path: String) -> URL { URL(fileURLWithPath: path) }

    @Test(arguments: good) func reads(_ link: String, _ expected: Request) throws {
        #expect(try Request(try #require(URL(string: link))) == expected)
    }

    @Test(arguments: bad) func rejects(_ link: String) throws {
        let url = try #require(URL(string: link))
        #expect(throws: TinyClipError.self) { try Request(url) }
    }

    @Test func readsSizesTheWayTheyAreWritten() {
        #expect(megabytes(from: " 1,5 ", decimalSeparator: ",") == 1.5)
        #expect(megabytes(from: "1.5", decimalSeparator: ",") == 1.5)
        #expect(megabytes(from: "1,5") == nil)
        #expect(megabytes(from: "") == nil)
    }
}
