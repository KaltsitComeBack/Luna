import AVFoundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import LumaView

final class PanoramaTests: XCTestCase {
    func testReversingDragChangesBothCameraAxes() {
        var photoCamera = PanoramaCamera()
        var videoCamera = PanoramaCamera()
        photoCamera.pan(dx: 120, dy: 30, height: 500, reverseDrag: false)
        videoCamera.pan(dx: 120, dy: 30, height: 500, reverseDrag: true)

        XCTAssertGreaterThan(videoCamera.yaw, 0)
        XCTAssertEqual(videoCamera.yaw, -photoCamera.yaw, accuracy: 0.0001)
        XCTAssertGreaterThan(videoCamera.pitch, 0)
        XCTAssertEqual(videoCamera.pitch, -photoCamera.pitch, accuracy: 0.0001)

        videoCamera.pan(dx: -240, dy: -60, height: 500, reverseDrag: true)
        XCTAssertEqual(videoCamera.yaw, photoCamera.yaw, accuracy: 0.0001)
        XCTAssertEqual(videoCamera.pitch, photoCamera.pitch, accuracy: 0.0001)
    }

    func testImageRequiresEquirectangularMetadata() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let color = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(data: nil, width: 64, height: 32, bitsPerComponent: 8,
                                              bytesPerRow: 0, space: color, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        for flagged in [false, true] {
            let url = directory.appendingPathComponent("\(flagged).jpg")
            let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
            let metadata = CGImageMetadataCreateMutable()
            if flagged {
                XCTAssertTrue(CGImageMetadataRegisterNamespaceForPrefix(metadata,
                    "http://ns.google.com/photos/1.0/panorama/" as CFString, "GPano" as CFString, nil))
                XCTAssertTrue(CGImageMetadataSetValueWithPath(metadata, nil, "GPano:ProjectionType" as CFString,
                                                               "equirectangular" as CFString))
            }
            CGImageDestinationAddImageAndMetadata(destination, image, metadata, nil)
            XCTAssertTrue(CGImageDestinationFinalize(destination))
            XCTAssertEqual(PanoramaMetadata.sphericalImage(url), flagged)
        }
    }

    func testSphericalXMLRequiresCorrectNamespaceAndMonoProjection() {
        func data(_ namespace: String, stereo: String = "mono") -> Data {
            Data("""
            <Sphere xmlns:g="\(namespace)">
                <g:Spherical>true</g:Spherical><g:Stitched>true</g:Stitched>
                <g:ProjectionType>equirectangular</g:ProjectionType><g:StereoMode>\(stereo)</g:StereoMode>
            </Sphere>
            """.utf8)
        }
        let google = "http://ns.google.com/videos/1.0/spherical/"
        XCTAssertTrue(PanoramaMetadata.sphericalXML(data(google)))
        XCTAssertFalse(PanoramaMetadata.sphericalXML(data(google, stereo: "top-bottom")))
        XCTAssertFalse(PanoramaMetadata.sphericalXML(data("urn:unrelated")))
    }

    @MainActor
    func testLocalDJIProjectionAndFullResolutionOutput() async throws {
        guard let path = ProcessInfo.processInfo.environment["LUMAVIEW_COMPATIBILITY_MEDIA_DIR"] else {
            throw XCTSkip("Set LUMAVIEW_COMPATIBILITY_MEDIA_DIR for the DJI fixture.")
        }
        let url = URL(fileURLWithPath: path).appendingPathComponent("25.12.29收菜_全景_injected.mp4")
        XCTAssertTrue(try PanoramaMetadata.sphericalVideo(url))

        let session = VideoSession()
        defer { session.close() }
        session.open(url)
        let clock = ContinuousClock()
        var deadline = clock.now + .seconds(5)
        while session.item == nil && session.failure == nil && clock.now < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let item = try XCTUnwrap(session.item)
        let output = AVPlayerItemVideoOutput(outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
            kCVPixelBufferMetalCompatibilityKey as String: true
        ])
        output.suppressesPlayerRendering = true
        item.add(output)
        defer { item.remove(output) }
        var frame: CVPixelBuffer?
        deadline = clock.now + .seconds(5)
        while frame == nil && clock.now < deadline {
            let time = output.itemTime(forHostTime: CACurrentMediaTime())
            if time.isNumeric, output.hasNewPixelBuffer(forItemTime: time) {
                frame = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil)
            }
            if frame == nil { try await Task.sleep(nanoseconds: 20_000_000) }
        }
        let pixels = try XCTUnwrap(frame)
        XCTAssertEqual(CVPixelBufferGetWidth(pixels), 7680)
        XCTAssertEqual(CVPixelBufferGetHeight(pixels), 3840)
        XCTAssertEqual(CVPixelBufferGetPixelFormatType(pixels), kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange)
        XCTAssertTrue(session.player.currentItem === item)
    }
}
