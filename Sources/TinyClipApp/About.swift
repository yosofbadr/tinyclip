import AppKit

/// The standard About panel, with the licence and where to find the source.
@MainActor
func showAboutPanel() {
    let centered = NSMutableParagraphStyle()
    centered.alignment = .center
    let plain: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize), .foregroundColor: NSColor.labelColor, .paragraphStyle: centered,
    ]
    let credits = NSMutableAttributedString(string: "Free and open source, under the MIT licence.\n", attributes: plain)
    credits.append(NSAttributedString(string: "github.com/yosofbadr/tinyclip", attributes: plain.merging([
        .link: URL(string: "https://github.com/yosofbadr/tinyclip")!,
    ]) { $1 }))
    credits.append(NSAttributedString(string: "\n\nLogos are trademarks of their owners.", attributes: plain))
    NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    NSApp.activate(ignoringOtherApps: true)
}
