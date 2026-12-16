import Foundation
import XCTest
@testable import LumaView

final class LivePhotoArchiveTests: XCTestCase {
    private func fixture() async throws -> (URL, Data, URL) {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let members = directory.appendingPathComponent("export", isDirectory: true)
        try manager.createDirectory(at: members, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }

        let image = members.appendingPathComponent("Photo.JPEG")
        try MediaFixtures.portraitJPEG(at: image)
        // Make this small image strongly compressible so the fixture exercises DEFLATE.
        let photo = try Data(contentsOf: image) + Data(repeating: 0, count: 8192)
        try photo.write(to: image)
        let video = members.appendingPathComponent("Motion.MOV")
        try await MediaFixtures.sdrMovie(at: video)

        let archive = directory.appendingPathComponent("sample.zip")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = directory
        zip.arguments = ["-q", "-9", archive.path, "export/Photo.JPEG", "export/Motion.MOV"]
        try zip.run()
        zip.waitUntilExit()
        XCTAssertEqual(zip.terminationStatus, 0)
        return (archive, photo, video)
    }

    func testReadsDeflatedNestedMembersAndCleansUp() async throws {
        let manager = FileManager.default
        let (archive, photo, video) = try await fixture()
        let bytes = try Data(contentsOf: archive)
        XCTAssertEqual(bytes[8], 8, "Fixture should store the photo as DEFLATE")

        var contents: LivePhotoContents? = try LivePhotoArchive.openStill(archive)
        let still = try XCTUnwrap(contents?.still)
        let motion = try XCTUnwrap(contents?.motion)
        let temporaryDirectory = try XCTUnwrap(contents?.directory)
        XCTAssertEqual(try Data(contentsOf: still), photo)
        XCTAssertFalse(manager.fileExists(atPath: motion.path))
        try contents?.prepareMotion()
        XCTAssertEqual(try Data(contentsOf: motion), try Data(contentsOf: video))
        XCTAssertEqual(try RasterDecoder.still(LivePhotoArchive.thumbnailSource(archive), edge: 8)?.pixels,
                       CGSize(width: 16, height: 32))
        contents = nil
        XCTAssertFalse(manager.fileExists(atPath: temporaryDirectory.path))

        var corrupt = bytes
        let directorySignature = try XCTUnwrap(corrupt.range(of: Data([0x50, 0x4b, 0x01, 0x02])))
        corrupt[directorySignature.lowerBound + 16] ^= 0xff
        try corrupt.write(to: archive)
        XCTAssertThrowsError(try LivePhotoArchive.openStill(archive))
    }

    @MainActor
    func testReleaseDuringPreparationDoesNotStartPlayback() async throws {
        let (archive, _, _) = try await fixture()
        let session = LivePhotoSession()
        session.select(archive)
        let limit = ContinuousClock.now + .seconds(3)
        while session.contents == nil && ContinuousClock.now < limit {
            try await Task.sleep(for: .milliseconds(5))
        }
        let motion = try XCTUnwrap(session.contents?.motion)
        session.beginHold()
        session.endHold()
        while !FileManager.default.fileExists(atPath: motion.path) && ContinuousClock.now < limit {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: motion.path))
        XCTAssertFalse(session.showingMotion)
        XCTAssertNil(session.video.player.currentItem)
        session.select(nil)
    }

    func testDamagedMotionLeavesStillReadable() async throws {
        let (archive, photo, _) = try await fixture()
        var bytes = try Data(contentsOf: archive)
        let signature = Data([0x50, 0x4b, 0x01, 0x02])
        let motionRecord = try XCTUnwrap(bytes.range(of: signature, options: .backwards))
        bytes[motionRecord.lowerBound + 16] ^= 0xff
        try bytes.write(to: archive)
        let contents = try LivePhotoArchive.openStill(archive)
        XCTAssertThrowsError(try contents.prepareMotion())
        XCTAssertEqual(try Data(contentsOf: contents.still), photo)
        XCTAssertFalse(FileManager.default.fileExists(atPath: contents.motion.path))
    }
}
