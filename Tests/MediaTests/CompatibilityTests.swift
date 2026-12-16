import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import LumaView

final class CompatibilityTests: XCTestCase {
    func testMultiPageTIFFOpensPrimaryAndReportsPageCount() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".tiff")
        defer { try? FileManager.default.removeItem(at: url) }
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(
            url as CFURL, UTType.tiff.identifier as CFString, 2, nil
        ))
        for (width, height) in [(20, 12), (9, 15)] {
            let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 16,
                bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(red: 0.7, green: 0.2, blue: 0.4, alpha: 0.5)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let source = try XCTUnwrap(RasterDecoder.source(url))
        XCTAssertEqual(CGImageSourceGetCount(source), 2)
        let original = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(original.bitsPerComponent, 16)
        let raster = try XCTUnwrap(RasterDecoder.still(url, edge: 2048))
        XCTAssertEqual(raster.pixels, CGSize(width: 20, height: 12))
        let preview = try XCTUnwrap(raster.image)
        XCTAssertTrue([.first, .last, .premultipliedFirst, .premultipliedLast].contains(preview.alphaInfo))
        let reader = MetadataReader.shared
        let report = await reader.image(url, file: reader.file(url))
        XCTAssertTrue(report.summary.contains { $0.key == "图像数" && $0.value == "2" })
    }

    func testGIFWithExplicitInfiniteLoopRestartsAfterLastFrame() async throws {
        try await assertGIFLoop(repetitions: 0, expected: [0.12, 0.34, 0.12, 0.34, 0.12])
    }

    func testGIFWithOneExplicitRepeatStopsAfterTwoPasses() async throws {
        try await assertGIFLoop(repetitions: 1, expected: [0.12, 0.34, 0.12, 0.34])
    }

    private func assertGIFLoop(repetitions: UInt8, expected: [Double]) async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
        defer { try? FileManager.default.removeItem(at: url) }
        var data = try XCTUnwrap(Data(base64Encoded:
            "R0lGODlhBAACAIEAAP8AAAAAAAAAAAAAACH5BAAMAAAALAAAAAAEAAIAAAgHAAEIHCgwIAAh+QQBIgABACwAAAAABAACAIEAAP8AAAAAAAAAAAAIBwABCBwoMCAAOw=="))
        let applicationExtension = Data([0x21, 0xff, 0x0b]) + Data("NETSCAPE2.0".utf8) + Data([3, 1, repetitions, 0, 0])
        data.insert(contentsOf: applicationExtension, at: 25)
        try data.write(to: url)
        let frames = GIFFrames(url: url, edge: 4)
        for delay in expected {
            let frame = await frames.next()
            XCTAssertEqual(try XCTUnwrap(frame).1, delay, accuracy: 0.005)
        }
        if repetitions != 0 {
            let end = await frames.next()
            XCTAssertNil(end)
        }
    }

    func testLocalCameraImageMetadata() async throws {
        let directory = try localMediaDirectory()
        let reader = MetadataReader.shared
        let canon = directory.appendingPathComponent("IMG_7188.jpg")
        let report = await reader.image(canon, file: reader.file(canon))
        XCTAssertEqual(report.resolutionText, "6240 × 4160")
        for (key, value) in [("相机型号", "Canon EOS RP"), ("镜头", "EF70-200mm f/4L IS USM"),
                             ("ISO", "800"), ("曝光时间", "1/250 s"), ("光圈", "ƒ/8"), ("焦距", "200 mm")] {
            XCTAssertTrue(report.summary.contains { $0.key == key && $0.value == value }, "Missing \(key) \(value)")
        }
        let huawei = directory.appendingPathComponent("IMG_20261208_085331.heic")
        let preview = try XCTUnwrap(RasterDecoder.still(huawei, edge: 2048))
        XCTAssertNotNil(preview.image)
        XCTAssertEqual(preview.pixels, CGSize(width: 3072, height: 4096))
    }

    func testLocalGIFFramesLoopAndPreserveTransparency() async throws {
        let directory = try localMediaDirectory()
        let fixtures = [
            ("鲸鱼娘DeepSeek砸锅要走你的token.gif", 9, false),
            ("弄一车肥鱼来弄你.gif", 48, true),
            ("砸锅卖铁索要token.gif", 14, false),
            ("若不是你突然闯进我生活.gif", 140, false)
        ]
        for (file, count, transparent) in fixtures {
            let url = directory.appendingPathComponent(file)
            let source = try XCTUnwrap(RasterDecoder.source(url), file)
            XCTAssertEqual(CGImageSourceGetCount(source), count, file)
            let frames = GIFFrames(url: url, edge: 512)
            let initial = await frames.next()
            let first = try XCTUnwrap(initial, file).0
            var hasAlpha = [.first, .last, .premultipliedFirst, .premultipliedLast].contains(first.alphaInfo)
            for _ in 1..<count {
                let next = await frames.next()
                let image = try XCTUnwrap(next, file).0
                hasAlpha = hasAlpha || [.first, .last, .premultipliedFirst, .premultipliedLast].contains(image.alphaInfo)
            }
            let loop = await frames.next()
            let replay = try XCTUnwrap(loop, file).0
            XCTAssertEqual(first.dataProvider?.data as Data?, replay.dataProvider?.data as Data?, file)
            if transparent { XCTAssertTrue(hasAlpha, file) }
        }
    }

    func testLocalLivePhotoArchiveMembersDecode() async throws {
        let directory = try localMediaDirectory()
        for (stem, dimensions) in [("2026-04-11 160452", CGSize(width: 3024, height: 4032)),
                                   ("IMG_20261204_085629", CGSize(width: 3072, height: 4096))] {
            let archive = directory.appendingPathComponent(stem + ".livp")
            let contents = try LivePhotoArchive.openStill(archive)
            XCTAssertTrue(contents.hasGainMap, stem)
            let source = try XCTUnwrap(RasterDecoder.source(contents.still))
            XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.heic.identifier)
            XCTAssertEqual(RasterDecoder.still(contents.still, edge: 512)?.pixels, dimensions)
            let reader = MetadataReader.shared
            let report = await reader.image(contents.still, file: reader.file(archive))
            XCTAssertEqual(report.path, archive.path)
            XCTAssertTrue(report.summary.contains { $0.key == "相机型号" }, stem)
            let thumbnail = await ImagePipeline.shared.thumbnail(archive, video: false)
            XCTAssertEqual(thumbnail?.pixels, dimensions)
            XCTAssertFalse(FileManager.default.fileExists(atPath: contents.motion.path))
            try contents.prepareMotion()
            let poster = await ImagePipeline.shared.thumbnail(contents.motion, video: true)
            XCTAssertNotNil(poster?.image, stem)
        }
    }

    @MainActor
    func testLocalLivePhotoClearsMotionOnEndReleaseAndSelection() async throws {
        let directory = try localMediaDirectory()
        let session = LivePhotoSession()
        defer { session.select(nil) }
        for filename in ["2026-04-11 160452.livp", "IMG_20261204_085629.livp"] {
            session.select(directory.appendingPathComponent(filename))
            try await waitFor { session.contents != nil || session.error != nil }
            let extracted = try XCTUnwrap(session.contents?.directory, session.error ?? filename)
            XCTAssertFalse(session.showingMotion)
            session.playOnce()
            try await waitFor { session.video.isPlaying }
            try await waitFor { !session.showingMotion }
            XCTAssertNil(session.video.player.currentItem)
            session.beginHold()
            try await waitFor { session.video.isPlaying }
            session.endHold()
            XCTAssertFalse(session.showingMotion)
            XCTAssertNil(session.video.player.currentItem)
            session.beginHold()
            session.select(nil)
            XCTAssertFalse(session.showingMotion)
            XCTAssertNil(session.video.player.currentItem)
            XCTAssertFalse(FileManager.default.fileExists(atPath: extracted.path))
        }
    }

    @MainActor
    private func waitFor(_ condition: () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(6)
        while !condition() {
            if clock.now >= deadline { throw CocoaError(.fileReadUnknown, userInfo: [
                NSLocalizedDescriptionKey: "Timed out waiting for the live photo state."
            ]) }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
    }

    @MainActor
    func testLocalHDRVideoPlaybackBasics() async throws {
        let directory = try localMediaDirectory()
        let session = VideoSession()
        defer { session.close() }
        for file in ["VID_20261208_080948.mp4", "2025-10-31 154942.mov", "test_pq.mp4",
                     "iPhone11_4K-recorder_59.940HDR10.mov", "test_hlg.mp4"] {
            let url = directory.appendingPathComponent(file)
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), file)
            session.open(url)
            let clock = ContinuousClock()
            let deadline = clock.now + .seconds(5)
            while session.failure == nil && (!session.isReady || session.duration == 0) && clock.now < deadline {
                try await Task.sleep(nanoseconds: 25_000_000)
            }
            XCTAssertNil(session.failure, file)
            XCTAssertTrue(session.isReady && session.duration > 0, file)
            session.seek(to: session.duration / 2)
            session.close()
            XCTAssertNil(session.player.currentItem, file)
        }
    }

    func testLocalHDRMetadataSignals() async throws {
        let directory = try localMediaDirectory()
        let reader = MetadataReader.shared
        for (file, label) in [("VID_20261208_080948.mp4", "HDR Vivid"), ("2025-10-31 154942.mov", "Dolby Vision"),
                              ("test_pq.mp4", "HDR10"), ("test_hlg.mp4", "HLG"),
                              ("hdr10+test_lake_2021_02_01.mp4", "HDR10+"), ("原来是鲸小子啊.mp4", "SDR")] {
            let url = directory.appendingPathComponent(file)
            let report = await reader.video(url, file: reader.file(url))
            XCTAssertEqual(report.summary.first { $0.key == "HDR 标记" }?.value, label, file)
        }
    }

    private func localMediaDirectory() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["LUMAVIEW_COMPATIBILITY_MEDIA_DIR"], !path.isEmpty else {
            throw XCTSkip("Set LUMAVIEW_COMPATIBILITY_MEDIA_DIR to run with the local compatibility fixtures.")
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }
}
