import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct MediaRaster {
    let image: CGImage?
    var pixels: CGSize = .zero
    var isAnimatedGIF = false
    var duration: Double?
}

enum RasterDecoder {
    static let largestDisplayEdge = 8192
    static let pixelBudget: CGFloat = 32_000_000

    /// Bounds a decode by the long edge and by area, including square panoramas/scans.
    static func decodeEdge(for size: CGSize, requested: Int) -> Int {
        guard size.width > 0, size.height > 0 else { return max(1, min(4096, requested)) }
        let ratio = min(1, sqrt(pixelBudget / (size.width * size.height)))
        let target = max(size.width, size.height) * ratio
        return max(1, Int(min(CGFloat(min(largestDisplayEdge, requested)), target)))
    }

    static func source(_ url: URL) -> CGImageSource? {
        CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
    }

    static func frame(_ source: CGImageSource, index: Int, edge: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceShouldAllowFloat: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, edge)
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
    }

    static func still(_ url: URL, edge: Int) -> MediaRaster? {
        guard let source = source(url), CGImageSourceGetCount(source) > 0 else { return nil }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        var width = CGFloat((props?[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 0)
        var height = CGFloat((props?[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 0)
        let orientation = props?[kCGImagePropertyOrientation] as? Int ?? 1
        if (5...8).contains(orientation) { swap(&width, &height) }
        let cap = decodeEdge(for: CGSize(width: width, height: height), requested: edge)
        guard let image = frame(source, index: index, edge: cap) else { return nil }
        let size = width > 0 && height > 0 ? CGSize(width: width, height: height)
            : CGSize(width: image.width, height: image.height)
        let animated = (CGImageSourceGetType(source) as String?) == UTType.gif.identifier
            && CGImageSourceGetCount(source) > 1
        return MediaRaster(image: image, pixels: size, isAnimatedGIF: animated)
    }
}

/// Only the current frame escapes this actor. ImageIO owns the composition of GIF subframes.
actor GIFFrames {
    private let url: URL
    private let edge: Int
    private var source: CGImageSource?
    private var nextIndex = 0
    private var passes = 0
    private var repetitions = 0

    init(url: URL, edge: Int) {
        self.url = url
        self.edge = min(2048, edge)
    }

    func next() -> (CGImage, TimeInterval)? {
        guard !Task.isCancelled else { return nil }
        if source == nil {
            source = RasterDecoder.source(url)
            if let source {
                let props = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
                let gif = props?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
                // No loop extension means a single pass, zero repetitions in the extension means forever.
                repetitions = gif?[kCGImagePropertyGIFLoopCount] as? Int ?? -1
            }
        }
        guard let source, nextIndex < CGImageSourceGetCount(source) else { return nil }
        let i = nextIndex
        guard let image = RasterDecoder.frame(source, index: i, edge: edge) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any]
        let gif = props?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        let delay = gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double
            ?? gif?[kCGImagePropertyGIFDelayTime] as? Double ?? 0.1
        nextIndex += 1
        if nextIndex == CGImageSourceGetCount(source) {
            passes += 1
            if repetitions == 0 || passes <= repetitions { nextIndex = 0 }
        }
        return (image, min(655.35, delay >= 0.015 ? delay : 0.1))
    }
}
