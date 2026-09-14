// Draws the app icon. Usage: swift make-icon.swift <output.iconset>
//
// An elephant in a box that should be far too small for it.
import SwiftUI

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
let black = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1), white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)

// The logo, on a 100 by 100 grid with y pointing down.

func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

extension Path {
    /// Half a circle from the current point to the other side. `up` goes over the top.
    mutating func halfCircle(_ x: CGFloat, _ y: CGFloat, radius: CGFloat, up: Bool, leftToRight: Bool) {
        addArc(center: point(x, y), radius: radius, startAngle: .degrees(leftToRight ? 180 : 0),
               endAngle: .degrees(leftToRight ? 0 : 180), clockwise: up != leftToRight)
    }
}

let head = Path { path in
    path.move(to: point(30, 23))
    path.halfCircle(50, 23, radius: 20, up: true, leftToRight: true)
    path.addLine(to: point(70, 36))
    path.addCurve(to: point(60.5, 57), control1: point(70, 45.5), control2: point(60.5, 47.5))
    path.addLine(to: point(60.5, 66))
    path.halfCircle(64.5, 66, radius: 4, up: false, leftToRight: true)
    path.addLine(to: point(68.5, 64))
    path.halfCircle(74, 64, radius: 5.5, up: true, leftToRight: true)
    path.addLine(to: point(79.5, 66))
    path.halfCircle(59.5, 66, radius: 20, up: false, leftToRight: false)
    path.addLine(to: point(39.5, 57))
    path.addCurve(to: point(30, 36), control1: point(39.5, 47.5), control2: point(30, 45.5))
    path.closeSubpath()
}

let ears = Path(roundedRect: CGRect(x: 0, y: 7, width: 100, height: 40.5),
                cornerRadii: .init(topLeading: 23, bottomLeading: 17.5, bottomTrailing: 17.5, topTrailing: 23),
                style: .circular)

func box(top: CGFloat) -> Path {
    Path(roundedRect: CGRect(x: 8, y: top, width: 84, height: 100 - top),
         cornerRadii: .init(bottomLeading: 11, bottomTrailing: 11), style: .circular)
}

func draw(_ pixels: Int) -> Data {
    let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                            space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let unit = CGFloat(pixels) / 1024  // Measurements are on Apple's 1024 grid.
    let isSmall = pixels <= 64         // Also shown at 16 and 32: a larger logo with wider gaps.

    // The tile: 824 wide, with the corner macOS uses. macOS adds the lit rim itself.
    // Straight edges sit on whole pixels so they stay sharp.
    let margin = (100 * unit).rounded(.down)
    let tileBox = CGRect(x: 0, y: 0, width: pixels, height: pixels).insetBy(dx: margin, dy: margin)
    let tile = Path(roundedRect: tileBox, cornerRadius: 215 * unit, style: .continuous).cgPath
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10 * unit), blur: 28 * unit, color: black.copy(alpha: 0.3))
    context.addPath(tile)
    context.setFillColor(white)
    context.fillPath()
    context.restoreGState()

    // The ears and the box go on their own layer, so the gap around the head can be cut out of it.
    let size = (isSmall ? 620 : 540) * unit, gap: CGFloat = isSmall ? 7.5 : 5.5
    let boxTop = 47.5 + gap
    context.translateBy(x: (CGFloat(pixels) - size) / 2, y: (CGFloat(pixels) + size) / 2)
    context.scaleBy(x: size / 100, y: -size / 100)
    context.beginTransparencyLayer(auxiliaryInfo: nil)
    context.setFillColor(black)
    context.addPath(ears.cgPath)
    context.addPath(box(top: boxTop).cgPath)
    context.fillPath()
    context.setBlendMode(.clear)
    context.addPath(head.cgPath)
    context.setLineWidth(gap * 2)
    context.setLineJoin(.round)
    context.strokePath()
    context.fill([CGRect(x: 60, y: boxTop - 1, width: 14, height: 65 - boxTop)])  // No scrap of box inside the trunk's curl.
    context.endTransparencyLayer()
    context.addPath(head.cgPath)
    context.setFillColor(black)
    context.fillPath()

    return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
}

// No 16 or 32 pixel files: macOS 27 puts those on a grey plate, but scales the 64 pixel one down cleanly.
for (name, pixels) in [("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256), ("256x256", 256),
                       ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try draw(pixels).write(to: folder.appendingPathComponent("icon_\(name).png"))
}
