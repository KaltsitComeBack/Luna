import AppKit

enum SVGDecoder {
    // Each worker owns its representation and graphics state. Only the bitmap leaves it.
    static func render(_ url: URL, edge: Int) -> MediaRaster? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let representation = NSImage(data: data)?.representations.first else { return nil }
        let size = representation.size
        guard size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0 else { return nil }
        let limit = CGFloat(RasterDecoder.decodeEdge(for: size, requested: edge, scalable: true))
        let longest = max(size.width, size.height)
        let width = max(1, Int((size.width / longest * limit).rounded()))
        let roundedHeight = max(1, Int((size.height / longest * limit).rounded()))
        let height = min(roundedHeight, Int(RasterDecoder.pixelBudget) / width)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        guard representation.draw(in: CGRect(x: 0, y: 0, width: width, height: height)),
              let image = context.makeImage() else { return nil }
        return MediaRaster(image: image, pixels: size, scalable: true)
    }
}
