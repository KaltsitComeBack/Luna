import AppKit
import CoreGraphics
import Foundation
import XCTest
@testable import LumaView

final class ImagingTests: XCTestCase {
    // Two 4 × 2 GIF frames, 12 and 34 centiseconds, without a repetition extension.
    private let gifBytes = "R0lGODlhBAACAIEAAP8AAAAAAAAAAAAAACH5BAAMAAAALAAAAAAEAAIAAAgHAAEIHCgwIAAh+QQBIgABACwAAAAABAACAIEAAP8AAAAAAAAAAAAIBwABCBwoMCAAOw=="

    private func scratchFile() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) } }
        return url
    }

    func testImageIODisplayKeepsSourcePixelSizeAtReducedResolution() throws {
        let url = scratchFile()
        try MediaFixtures.portraitJPEG(at: url)
        let raster = try XCTUnwrap(RasterDecoder.still(url, edge: 8))
        XCTAssertEqual(raster.pixels, CGSize(width: 16, height: 32))
        XCTAssertEqual(raster.image?.width, 4)
        XCTAssertEqual(raster.image?.height, 8)
        XCTAssertFalse(raster.isAnimatedGIF)
    }

    func testDecodeBudgetRespectsAreaAndLongEdge() {
        let box = CGSize(width: 60_000, height: 60_000)
        let edge = RasterDecoder.decodeEdge(for: box, requested: 64_000)
        XCTAssertLessThanOrEqual(edge * edge, 32_000_000)
        XCTAssertGreaterThan((edge + 1) * (edge + 1), 32_000_000)
        let wide = CGSize(width: 80_000, height: 800)
        XCTAssertEqual(RasterDecoder.decodeEdge(for: wide, requested: 80_000), 8192)
        XCTAssertEqual(RasterDecoder.decodeEdge(for: wide, requested: 256), 256)
    }

    func testGIFFrameTimingAndEndOfPlayback() async throws {
        let url = scratchFile()
        try XCTUnwrap(Data(base64Encoded: gifBytes)).write(to: url)
        let poster = try XCTUnwrap(RasterDecoder.still(url, edge: 256))
        XCTAssertTrue(poster.isAnimatedGIF)
        let frames = GIFFrames(url: url, edge: 2)
        let first = await frames.next()
        let second = await frames.next()
        let end = await frames.next()
        XCTAssertEqual(try XCTUnwrap(first).0.width, 2)
        XCTAssertEqual(try XCTUnwrap(first).1, 0.12, accuracy: 0.005)
        XCTAssertEqual(try XCTUnwrap(second).1, 0.34, accuracy: 0.005)
        XCTAssertNil(end)
    }

    @MainActor
    func testHiddenGIFPausesAndResumesWithoutRestarting() async throws {
        let url = scratchFile()
        try XCTUnwrap(Data(base64Encoded: gifBytes)).write(to: url)
        var count = 0
        let playback = GIFPlayback(frames: GIFFrames(url: url, edge: 4)) { _ in count += 1 }
        func waitForFrame(_ expected: Int) async throws {
            let limit = ContinuousClock.now + .seconds(2)
            while count < expected && ContinuousClock.now < limit {
                try await Task.sleep(for: .milliseconds(5))
            }
            XCTAssertEqual(count, expected)
        }
        playback.setVisible(true)
        try await waitForFrame(1)
        playback.setVisible(false)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(count, 1)
        playback.setVisible(true)
        try await waitForFrame(2)
        try await Task.sleep(for: .milliseconds(400))
        playback.setVisible(false)
        playback.setVisible(true)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(count, 2)
    }

    func testThumbnailReflectsReplacementAtSameURLAndHandlesCorruption() async throws {
        let url = scratchFile()
        try MediaFixtures.portraitJPEG(at: url)
        let original = await ImagePipeline.shared.thumbnail(url, video: false)
        XCTAssertEqual(original?.pixels, CGSize(width: 16, height: 32))
        try XCTUnwrap(Data(base64Encoded: gifBytes)).write(to: url, options: .atomic)
        let replaced = await ImagePipeline.shared.thumbnail(url, video: false)
        XCTAssertEqual(replaced?.pixels, CGSize(width: 4, height: 2))
        XCTAssertEqual(replaced?.isAnimatedGIF, true)
        try Data("corrupt".utf8).write(to: url, options: .atomic)
        let unreadable = await ImagePipeline.shared.thumbnail(url, video: false)
        XCTAssertNil(unreadable)
    }

    func testAtomicReplacementWithIdenticalSizeAndTimestampInvalidatesBothCaches() async throws {
        let url = scratchFile()
        let data = try XCTUnwrap(Data(base64Encoded: gifBytes))
        let attributes: [FileAttributeKey: Any] = [.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)]
        try data.write(to: url)
        try FileManager.default.setAttributes(attributes, ofItemAtPath: url.path)
        let display = await ImagePipeline.shared.image(url, edge: 2048)
        let thumbnail = await ImagePipeline.shared.thumbnail(url, video: false)
        XCTAssertNotNil(display?.image)
        XCTAssertNotNil(thumbnail?.image)

        try Data(repeating: 0, count: data.count).write(to: url, options: .atomic)
        try FileManager.default.setAttributes(attributes, ofItemAtPath: url.path)
        let replaced = await ImagePipeline.shared.image(url, edge: 2048)
        let small = await ImagePipeline.shared.thumbnail(url, video: false)
        XCTAssertNil(replaced)
        XCTAssertNil(small)
    }

    @MainActor
    func testZoomReversalCancelsDetailAndCanRequestItAgain() async throws {
        _ = NSApplication.shared
        let url = scratchFile()
        try MediaFixtures.portraitJPEG(at: url, width: 3200, height: 1600)
        let canvas = RasterCanvasView(frame: NSRect(x: 0, y: 0, width: 500, height: 400))
        defer { canvas.close() }
        func waitForHeight(_ height: Int) async throws {
            let end = ContinuousClock.now + .seconds(3)
            while canvas.bitmap?.height != height && ContinuousClock.now < end {
                try await Task.sleep(for: .milliseconds(5))
            }
            XCTAssertEqual(canvas.bitmap?.height, height)
        }
        canvas.open(url)
        try await waitForHeight(2048)
        canvas.zoom(to: 1)
        canvas.fit()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(canvas.bitmap?.height, 2048)
        canvas.zoom(to: 1)
        try await waitForHeight(3200)
        XCTAssertEqual(canvas.bitmap?.width, 1600)
    }

    @MainActor
    func testZoomReusesLargerDetailUntilAtomicReplacement() async throws {
        let url = scratchFile()
        try MediaFixtures.portraitJPEG(at: url, width: 3200, height: 1600)
        let pipeline = ImagePipeline()
        let detail = await pipeline.image(url, edge: 4096)
        let original = try XCTUnwrap(detail?.image)
        let hit = await pipeline.cachedDetail(url, edge: 3072)
        XCTAssertTrue(hit?.image === original)
        let miss = await pipeline.cachedDetail(url, edge: 6144)
        XCTAssertNil(miss)
        try Data(contentsOf: url).write(to: url, options: .atomic)
        let stale = await pipeline.cachedDetail(url, edge: 3072)
        XCTAssertNil(stale)
    }

    @MainActor
    func testMemoryPressureEvictsImagesAndThumbnailsWithoutBreakingDisplay() async throws {
        let url = scratchFile()
        try MediaFixtures.portraitJPEG(at: url)
        let pipeline = ImagePipeline()
        let preview = await pipeline.image(url, edge: 2048)
        let small = await pipeline.thumbnail(url, video: false)
        let old = try XCTUnwrap(preview?.image)
        let oldSmall = try XCTUnwrap(small?.image)
        pipeline.updateMemoryPressure(.warning)
        let refreshed = await pipeline.image(url, edge: 2048)
        let thumbnail = await pipeline.thumbnail(url, video: false)
        let current = try XCTUnwrap(refreshed?.image)
        XCTAssertFalse(current === old)
        XCTAssertFalse(try XCTUnwrap(thumbnail?.image) === oldSmall)
        pipeline.updateMemoryPressure(.normal)
        let cached = await pipeline.image(url, edge: 2048)
        XCTAssertTrue(cached?.image === current)
        pipeline.updateMemoryPressure(.critical)
        let after = await pipeline.image(url, edge: 2048)
        XCTAssertFalse(try XCTUnwrap(after?.image) === current)
    }

    @MainActor
    func testBurstFinishesOnLastPhotoAndReusesWarmPreview() async throws {
        _ = NSApplication.shared
        let first = scratchFile()
        let last = scratchFile()
        try MediaFixtures.portraitJPEG(at: first)
        try MediaFixtures.portraitJPEG(at: last, width: 96, height: 64)
        let cached = await ImagePipeline.shared.image(last, edge: ImagePipeline.previewEdge)
        let expected = try XCTUnwrap(cached?.image)
        let canvas = RasterCanvasView(frame: NSRect(x: 0, y: 0, width: 500, height: 400))
        defer { canvas.close() }
        for _ in 0..<10 {
            canvas.open(first)
            canvas.open(last)
        }
        let end = ContinuousClock.now + .seconds(3)
        while canvas.bitmap == nil && ContinuousClock.now < end {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(canvas.bitmap === expected)
        XCTAssertEqual(canvas.bitmap?.height, 96)
    }

    func testConcurrentDisplayRequestsReuseTheSameBitmap() async throws {
        let url = scratchFile()
        try MediaFixtures.portraitJPEG(at: url)
        async let left = ImagePipeline.shared.image(url, edge: 2048)
        async let right = ImagePipeline.shared.image(url, edge: 2048)
        let (first, second) = await (left, right)
        let a = try XCTUnwrap(first?.image)
        let b = try XCTUnwrap(second?.image)
        XCTAssertTrue(a === b)
    }
}
