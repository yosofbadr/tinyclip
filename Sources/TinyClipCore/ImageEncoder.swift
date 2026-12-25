import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Reads, resizes and compresses still images with ImageIO.
/// Opaque images (including opaque PNGs and HEICs) become sRGB JPEGs; images with real transparency stay PNG.
enum ImageEncoder {
    struct Encoded {
        let data: Data
        let width: Int
        let height: Int
        let fileExtension: String
        let attempts: Int
    }

    static func isImageFile(_ url: URL) -> Bool {
        let type = (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType)
            ?? UTType(filenameExtension: url.pathExtension)
        guard let type else { return false }
        return type.conforms(to: .image) && !type.conforms(to: .movie) && !type.conforms(to: .audiovisualContent)
    }

    static func inspect(_ url: URL) throws -> SourceInfo {
        let type = (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType)
            ?? UTType(filenameExtension: url.pathExtension)
        if type?.conforms(to: .svg) == true {
            throw TinyClipError("SVG files are vector graphics and can't be compressed as photos.")
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw TinyClipError("macOS can't open this image.")
        }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else {
            throw TinyClipError("The image is damaged or can't be opened.")
        }
        let containerUTI = CGImageSourceGetType(source) as String?
        if containerUTI == UTType.gif.identifier, count > 1 {
            throw TinyClipError("Animated GIFs aren't supported.")
        }

        let index = CGImageSourceGetPrimaryImageIndex(source)
        guard let image = loadUprightImage(from: source, at: index) else {
            throw TinyClipError("The image is damaged or can't be opened.")
        }
        guard image.width > 0, image.height > 0 else {
            throw TinyClipError("This image has no size.")
        }

        let isCommon = containerUTI == UTType.jpeg.identifier || containerUTI == UTType.png.identifier
        return SourceInfo.image(
            bytes: try TinyClip.fileSize(url),
            width: image.width,
            height: image.height,
            hasAlpha: hasRealAlpha(image),
            isCommonFormat: isCommon
        )
    }

    /// Loads the primary image in display orientation as an upright `CGImage`.
    static func loadImage(of url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0 else {
            throw TinyClipError("The image is damaged or can't be opened.")
        }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        guard let image = loadUprightImage(from: source, at: index) else {
            throw TinyClipError("The image is damaged or can't be opened.")
        }
        return image
    }

    static func thumbnail(of url: URL, maxPixelSize: Int = 240) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0 else {
            return nil
        }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
    }

    /// Compresses `url` to stay strictly under `limitBytes` (and at or under `maxDimension`, if set).
    static func encode(_ url: URL, source: SourceInfo, limitBytes: Int64, maxDimension: Int?,
                       progress: @escaping (_ attempt: Int, _ fraction: Double) -> Void = { _, _ in }) throws -> Encoded {
        let upright = try loadImage(of: url)
        try Task.checkCancellation()

        // Strictly under limitBytes so services that check `< 1 MB` (decimal or binary) always accept the file.
        let ceiling = max(1, limitBytes - 1)
        var width = upright.width, height = upright.height
        if let maxDimension, max(width, height) > maxDimension {
            let scale = Double(maxDimension) / Double(max(width, height))
            width = max(1, Int((Double(width) * scale).rounded()))
            height = max(1, Int((Double(height) * scale).rounded()))
        }

        if source.hasAlpha {
            return try encodeTransparentPNG(upright, startWidth: width, startHeight: height,
                                            limitBytes: ceiling, progress: progress)
        }
        return try encodeOpaqueJPEG(upright, startWidth: width, startHeight: height,
                                    limitBytes: ceiling, progress: progress)
    }

    /// Encodes a preview image for the chooser's before/after comparison.
    static func preview(_ url: URL, source: SourceInfo, limitBytes: Int64, maxDimension: Int?) throws -> CGImage {
        let encoded = try encode(url, source: source, limitBytes: limitBytes, maxDimension: maxDimension)
        guard let imageSource = CGImageSourceCreateWithData(encoded.data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(imageSource, 0, nil) else {
            throw TinyClipError("The preview could not be drawn.")
        }
        return image
    }

    private static func encodeOpaqueJPEG(_ upright: CGImage, startWidth: Int, startHeight: Int,
                                         limitBytes: Int64,
                                         progress: (_ attempt: Int, _ fraction: Double) -> Void) throws -> Encoded {
        let maxSteps = 12
        var width = startWidth, height = startHeight
        let topQuality = 0.90

        for step in 1...maxSteps {
            try Task.checkCancellation()
            progress(step, Double(step - 1) / Double(maxSteps))
            let rendered = try render(upright, width: width, height: height, preserveAlpha: false)

            // Try high quality first; most photos fit on the first pass.
            let highData = try jpegData(rendered, quality: topQuality)
            if Int64(highData.count) <= limitBytes {
                progress(step, 1)
                return Encoded(data: highData, width: width, height: height, fileExtension: "jpg", attempts: step)
            }

            let longSide = max(width, height)
            let floorQuality: Double = longSide > 1200 ? 0.68 : longSide > 600 ? 0.58 : longSide > 128 ? 0.40 : 0.20
            let lowData = try jpegData(rendered, quality: floorQuality)
            if Int64(lowData.count) <= limitBytes {
                var lo = floorQuality, hi = topQuality
                var best = lowData
                for iteration in 1...6 {
                    try Task.checkCancellation()
                    let mid = (lo + hi) / 2
                    let candidate = try jpegData(rendered, quality: mid)
                    if Int64(candidate.count) <= limitBytes {
                        best = candidate
                        lo = mid
                    } else {
                        hi = mid
                    }
                    progress(step, min(0.99, (Double(step - 1) + Double(iteration) / 6) / Double(maxSteps)))
                }
                progress(step, 1)
                return Encoded(data: best, width: width, height: height, fileExtension: "jpg", attempts: step)
            }

            guard longSide > 32 else { break }
            let ratio = min(0.82, max(0.35, (Double(limitBytes) / Double(max(1, lowData.count))).squareRoot() * 0.92))
            let nextW = max(1, Int((Double(width) * ratio).rounded()))
            let nextH = max(1, Int((Double(height) * ratio).rounded()))
            if nextW == width && nextH == height {
                width = max(1, width - 1)
                height = max(1, height - 1)
            } else {
                width = nextW
                height = nextH
            }
        }
        throw TinyClipError("This image could not be brought under \(formatNumber(Double(limitBytes) / 1e6)) MB. No file was written.")
    }

    private static func encodeTransparentPNG(_ upright: CGImage, startWidth: Int, startHeight: Int,
                                             limitBytes: Int64,
                                             progress: (_ attempt: Int, _ fraction: Double) -> Void) throws -> Encoded {
        let maxSteps = 12
        var width = startWidth, height = startHeight
        var lastTooBig: (width: Int, height: Int)?

        for step in 1...maxSteps {
            try Task.checkCancellation()
            progress(step, Double(step - 1) / Double(maxSteps))
            let rendered = try render(upright, width: width, height: height, preserveAlpha: true)
            let data = try pngData(rendered)
            if Int64(data.count) <= limitBytes {
                // If we jumped down in size, check one midpoint so we don't leave resolution on the table.
                if let bigger = lastTooBig, bigger.width - width > 16 || bigger.height - height > 16 {
                    let midW = (width + bigger.width) / 2
                    let midH = (height + bigger.height) / 2
                    if let midImage = try? render(upright, width: midW, height: midH, preserveAlpha: true),
                       let midData = try? pngData(midImage), Int64(midData.count) <= limitBytes {
                        progress(step, 1)
                        return Encoded(data: midData, width: midW, height: midH, fileExtension: "png", attempts: step)
                    }
                }
                progress(step, 1)
                return Encoded(data: data, width: width, height: height, fileExtension: "png", attempts: step)
            }

            lastTooBig = (width, height)
            guard max(width, height) > 32 else { break }
            let ratio = min(0.82, max(0.35, (Double(limitBytes) / Double(max(1, data.count))).squareRoot() * 0.92))
            let nextW = max(1, Int((Double(width) * ratio).rounded()))
            let nextH = max(1, Int((Double(height) * ratio).rounded()))
            if nextW == width && nextH == height {
                width = max(1, width - 1)
                height = max(1, height - 1)
            } else {
                width = nextW
                height = nextH
            }
        }
        throw TinyClipError("This image could not be brought under \(formatNumber(Double(limitBytes) / 1e6)) MB. No file was written.")
    }

    private static func loadUprightImage(from source: CGImageSource, at index: Int) -> CGImage? {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let rawW = properties?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let rawH = properties?[kCGImagePropertyPixelHeight] as? Int ?? 0
        let orientation = properties?[kCGImagePropertyOrientation] as? UInt32 ?? 1

        // Fast path when upright: decode directly without thumbnail machinery.
        if orientation == 1 {
            return CGImageSourceCreateImageAtIndex(source, index, nil)
        }
        // Apply EXIF orientation at full resolution using ImageIO.
        let maxSide = max(rawW, rawH)
        guard maxSide > 0 else { return CGImageSourceCreateImageAtIndex(source, index, nil) }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
    }

    /// Draws the image in 8-bit sRGB so Display P3 / CMYK / 16-bit images look right everywhere on the web.
    private static func render(_ image: CGImage, width: Int, height: Int, preserveAlpha: Bool) throws -> CGImage {
        let bitmapInfo = preserveAlpha
            ? CGImageAlphaInfo.premultipliedLast.rawValue
            : CGImageAlphaInfo.noneSkipLast.rawValue
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: bitmapInfo) else {
            throw TinyClipError("The image could not be drawn.")
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let output = context.makeImage() else {
            throw TinyClipError("The image could not be drawn.")
        }
        return output
    }

    /// Many PNGs (screenshots, AI exports) carry an alpha channel where every pixel is 100% opaque.
    /// Checking the actual pixels lets us turn opaque PNGs into crisp JPEGs while preserving real transparency.
    private static func hasRealAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            return false
        default:
            break
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return false }
        let width = image.width, height = image.height
        let stripHeight = min(height, max(1, 2_000_000 / max(1, width)))
        var pixels = [UInt8](repeating: 0, count: width * stripHeight * 4)
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        var y = 0
        while y < height {
            let rows = min(stripHeight, height - y)
            guard let context = CGContext(data: &pixels, width: width, height: rows, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: space, bitmapInfo: bitmapInfo) else {
                return false
            }
            context.setBlendMode(.copy)
            context.draw(image, in: CGRect(x: 0, y: -y, width: width, height: height))
            let count = width * rows * 4
            for offset in stride(from: 3, to: count, by: 4) where pixels[offset] < 255 {
                return true
            }
            y += rows
        }
        return false
    }

    private static func jpegData(_ image: CGImage, quality: Double) throws -> Data {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw TinyClipError("The image could not be encoded.")
        }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw TinyClipError("The image could not be encoded.")
        }
        return data as Data
    }

    private static func pngData(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw TinyClipError("The image could not be encoded.")
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw TinyClipError("The image could not be encoded.")
        }
        return data as Data
    }
}
