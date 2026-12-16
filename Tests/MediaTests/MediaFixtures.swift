import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest

enum MediaFixtures {
    enum FixtureError: Error {
        case cannotWriteImage, cannotWriteMovie, encoderTimedOut, cannotFillBuffer
    }

    /// A landscape raster with EXIF orientation 6 has portrait display dimensions.
    static func portraitJPEG(at url: URL, width: Int = 32, height: Int = 16) throws {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(red: 0.25, green: 0.5, blue: 0.75, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try XCTUnwrap(context.makeImage())
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(
            url as CFURL, UTType.jpeg.identifier as CFString, 1, nil
        ))
        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyTIFFDictionary: [
                kCGImagePropertyTIFFMake: "Luma Fixture",
                kCGImagePropertyTIFFModel: "Test Camera"
            ],
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifISOSpeedRatings: [200],
                kCGImagePropertyExifExposureTime: 0.008
            ]
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw FixtureError.cannotWriteImage }
    }

    /// H.264 / BT.709 at 12 fps, with no audio track.
    static func sdrMovie(at url: URL, frameCount: Int = 12) async throws {
        let width = 128, height = 96
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let color: [String: String] = [
            AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
            AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width,
            AVVideoHeightKey: height, AVVideoColorPropertiesKey: color
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height
        ])
        guard writer.canAdd(input) else { throw FixtureError.cannotWriteMovie }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? FixtureError.cannotWriteMovie }
        defer { if writer.status == .writing { writer.cancelWriting() } }
        writer.startSession(atSourceTime: .zero)
        let pool = try XCTUnwrap(adaptor.pixelBufferPool)
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(15))
        for i in 0..<frameCount {
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { throw writer.error ?? FixtureError.cannotWriteMovie }
                guard clock.now < deadline else { throw FixtureError.encoderTimedOut }
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            var pixelBuffer: CVPixelBuffer?
            let status = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer)
            guard status == kCVReturnSuccess, let pixelBuffer else { throw FixtureError.cannotFillBuffer }
            try fill(pixelBuffer, shade: UInt8(50 + 10 * (i % 12)))
            let presentation = CMTime(value: Int64(i), timescale: 12)
            guard adaptor.append(pixelBuffer, withPresentationTime: presentation) else {
                throw writer.error ?? FixtureError.cannotWriteMovie
            }
        }
        writer.endSession(atSourceTime: CMTime(value: Int64(frameCount), timescale: 12))
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? FixtureError.cannotWriteMovie }
    }

    private static func fill(_ buffer: CVPixelBuffer, shade: UInt8) throws {
        guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else {
            throw FixtureError.cannotFillBuffer
        }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let address = CVPixelBufferGetBaseAddress(buffer) else { throw FixtureError.cannotFillBuffer }
        let bytes = address.assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<CVPixelBufferGetHeight(buffer) {
            for x in 0..<CVPixelBufferGetWidth(buffer) {
                let offset = y * stride + x * 4
                bytes[offset] = shade
                bytes[offset + 1] = shade
                bytes[offset + 2] = shade
                bytes[offset + 3] = 255
            }
        }
    }
}
