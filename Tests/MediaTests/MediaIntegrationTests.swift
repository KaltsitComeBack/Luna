import AVFoundation
import Foundation
import XCTest
@testable import LumaView

final class MediaIntegrationTests: XCTestCase {
    private func temporaryFile(_ name: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LumaViewTests-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent(name)
    }

    func testOrientedJPEGMetadataAndThumbnail() async throws {
        let url = try temporaryFile("portrait.jpg")
        try MediaFixtures.portraitJPEG(at: url)
        let reader = MetadataReader.shared
        let file = await reader.file(url)
        let report = await reader.image(url, file: file)
        XCTAssertEqual(report.resolutionText, "16 × 32")
        XCTAssertEqual(report.summary.first { $0.key == "相机型号" }?.value, "Test Camera")
        XCTAssertEqual(report.summary.first { $0.key == "ISO" }?.value, "200")
        XCTAssertEqual(report.summary.first { $0.key == "曝光时间" }?.value, "1/125 s")
        XCTAssertFalse(report.summary.contains { $0.key == "GPS" })
        let data = try JSONEncoder().encode(report)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["path"] as? String, url.path)
        let fields = try XCTUnwrap(object["metadata"] as? [[String: Any]])
        XCTAssertTrue(fields.contains { $0["value"] as? String == "Test Camera" })

        let thumbnail = await ImagePipeline.shared.thumbnail(url, video: false)
        let raster = try XCTUnwrap(thumbnail?.image)
        XCTAssertLessThan(raster.width, raster.height)
        XCTAssertLessThanOrEqual(raster.height, 256)
    }

    @MainActor
    func testSDRMovieMetadataPosterAndPlayerLifecycle() async throws {
        let url = try temporaryFile("fixture.mov")
        try await MediaFixtures.sdrMovie(at: url)
        let reader = MetadataReader.shared
        let file = await reader.file(url)
        let report = await reader.video(url, file: file)
        XCTAssertEqual(report.resolutionText, "128 × 96")
        XCTAssertTrue(report.summary.contains { $0.key == "编码" && $0.value.contains("avc1") })
        XCTAssertTrue(report.summary.contains { $0.key == "色彩原色" && $0.value.contains("709") })
        XCTAssertTrue(report.summary.contains { $0.key == "传递函数" && $0.value.contains("709") })
        XCTAssertTrue(report.summary.contains { $0.key == "HDR 标记" && $0.value == "SDR" })
        let poster = await ImagePipeline.shared.thumbnail(url, video: true)
        XCTAssertNotNil(poster?.image)
        XCTAssertEqual(try XCTUnwrap(poster?.duration), 1, accuracy: 0.1)

        let session = VideoSession()
        defer { session.close() }
        session.open(url.deletingLastPathComponent().appendingPathComponent("missing.mov"))
        session.open(url)
        try await waitForPlayer(session)
        XCTAssertNil(session.failure)
        XCTAssertTrue(session.isReady)
        session.player.pause()
        session.seek(to: 0.5)
        XCTAssertEqual(session.elapsed, 0.5, accuracy: 0.01)
        session.setSpeed(1.5)
        XCTAssertEqual(session.player.defaultRate, 1.5)
        session.setVolume(0.25)
        XCTAssertEqual(session.player.volume, 0.25, accuracy: 0.01)
        session.toggleMute()
        XCTAssertTrue(session.player.isMuted)
        session.close()
        XCTAssertNil(session.player.currentItem)
        XCTAssertFalse(session.isReady)
    }

    @MainActor
    func testThreeSecondSeeksWhilePausedAndPlaying() async throws {
        let url = try temporaryFile("seek.mov")
        try await MediaFixtures.sdrMovie(at: url, frameCount: 144)
        let session = VideoSession()
        defer { session.close() }
        session.open(url)
        try await waitForPlayer(session)
        XCTAssertTrue(session.isReady)
        session.player.pause()

        func waitForSeek(after revision: UInt64) async throws {
            let deadline = ContinuousClock.now + .seconds(3)
            while session.frameRevision == revision && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertGreaterThan(session.frameRevision, revision)
        }

        var revision = session.frameRevision
        session.seek(to: 1.5)
        session.seek(by: 3)
        session.seek(by: 3)
        session.seek(by: -3)
        try await waitForSeek(after: revision)
        XCTAssertEqual(session.player.currentTime().seconds, 4.5, accuracy: 0.02)
        XCTAssertEqual(session.player.timeControlStatus, .paused)

        revision = session.frameRevision
        session.seek(by: -3)
        session.seek(by: -3)
        try await waitForSeek(after: revision)
        XCTAssertEqual(session.player.currentTime().seconds, 0, accuracy: 0.02)
        revision = session.frameRevision
        session.seek(to: session.duration - 1)
        session.seek(by: 3)
        try await waitForSeek(after: revision)
        XCTAssertEqual(session.player.currentTime().seconds, session.duration, accuracy: 0.02)

        session.togglePlayback()
        revision = session.frameRevision
        session.seek(by: 3)
        try await waitForSeek(after: revision)
        XCTAssertEqual(session.player.currentTime().seconds, 3, accuracy: 0.3)
        XCTAssertNotEqual(session.player.timeControlStatus, .paused)
    }

    @MainActor
    func testCorruptMovieReportsFailureAndCloses() async throws {
        let url = try temporaryFile("invalid.mov")
        try Data("invalid movie".utf8).write(to: url)
        let session = VideoSession()
        defer { session.close() }
        session.open(url)
        try await waitForPlayer(session)
        XCTAssertNotNil(session.failure)
        XCTAssertFalse(session.isReady)
    }

    @MainActor
    private func waitForPlayer(_ session: VideoSession) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(15))
        while session.failure == nil && (!session.isReady || session.duration == 0) {
            guard clock.now < deadline else {
                XCTFail("AVPlayer 在 15 秒内未返回就绪状态、时长或错误。")
                return
            }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
    }
}
