import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct MediaRaster {
    let image: CGImage?
    var pixels: CGSize = .zero
    var scalable = false
    var isAnimatedGIF = false
    var duration: Double?
}

enum RasterDecoder {
    static let largestDisplayEdge = 8192
    static let pixelBudget: CGFloat = 32_000_000

    /// Bounds a decode by the long edge and by area, including square panoramas/scans.
    static func decodeEdge(for size: CGSize, requested: Int, scalable: Bool = false) -> Int {
        guard size.width > 0, size.height > 0 else { return max(1, min(4096, requested)) }
        let longest = max(size.width, size.height)
        let areaLimit = sqrt(pixelBudget / (min(size.width, size.height) / longest))
        let target = scalable ? areaLimit : min(longest, areaLimit)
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
        if url.pathExtension.lowercased() == "svg" { return SVGDecoder.render(url, edge: edge) }
        guard let source = source(url) else { return nil }
        return still(source, edge: edge)
    }

    static func still(_ source: CGImageSource, edge: Int) -> MediaRaster? {
        guard CGImageSourceGetCount(source) > 0 else { return nil }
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
            if source != nil {
                // ImageIO may report 1 even when the file has no loop extension.
                repetitions = GIFLoopExtension.repetitions(in: url) ?? -1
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

private enum GIFLoopExtension {
    static func repetitions(in url: URL) -> Int? {
        guard let bytes = try? Data(contentsOf: url, options: .mappedIfSafe),
              bytes.count >= 13, bytes.starts(with: "GIF".utf8) else { return nil }
        func colorTableSize(_ flags: UInt8) -> Int {
            flags & 0x80 == 0 ? 0 : 3 * (2 << Int(flags & 7))
        }
        var offset = 13 + colorTableSize(bytes[10])
        func skipSubBlocks() -> Bool {
            while offset < bytes.count {
                let size = Int(bytes[offset])
                offset += 1
                if size == 0 { return true }
                guard size <= bytes.count - offset else { return false }
                offset += size
            }
            return false
        }
        while offset < bytes.count, !Task.isCancelled {
            let marker = bytes[offset]
            offset += 1
            switch marker {
            case 0x21:
                guard offset < bytes.count else { return nil }
                let label = bytes[offset]
                offset += 1
                if label == 0xff, bytes.count - offset >= 17, bytes[offset] == 11 {
                    let id = bytes[(offset + 1)...(offset + 11)]
                    if (id.elementsEqual("NETSCAPE2.0".utf8) || id.elementsEqual("ANIMEXTS1.0".utf8)),
                       bytes[offset + 12] == 3, bytes[offset + 13] == 1, bytes[offset + 16] == 0 {
                        return Int(bytes[offset + 14]) | Int(bytes[offset + 15]) << 8
                    }
                }
            case 0x2c:
                guard bytes.count - offset >= 10 else { return nil }
                offset += 10 + colorTableSize(bytes[offset + 8])
            default:
                return nil
            }
            guard skipSubBlocks() else { return nil }
        }
        return nil
    }
}
