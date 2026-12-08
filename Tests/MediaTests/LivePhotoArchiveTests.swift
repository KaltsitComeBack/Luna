import Foundation
import XCTest
@testable import LumaView

final class LivePhotoArchiveTests: XCTestCase {
    func testReadsDeflatedNestedMembersAndCleansUp() async throws {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let members = directory.appendingPathComponent("export", isDirectory: true)
        try manager.createDirectory(at: members, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: directory) }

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
        let bytes = try Data(contentsOf: archive)
        XCTAssertEqual(bytes[8], 8, "Fixture should store the photo as DEFLATE")

        var contents: LivePhotoContents? = try LivePhotoArchive.open(archive)
        let still = try XCTUnwrap(contents?.still)
        let motion = try XCTUnwrap(contents?.motion)
        let temporaryDirectory = try XCTUnwrap(contents?.directory)
        XCTAssertEqual(try Data(contentsOf: still), photo)
        XCTAssertEqual(try Data(contentsOf: motion), try Data(contentsOf: video))
        XCTAssertEqual(try RasterDecoder.still(LivePhotoArchive.thumbnailSource(archive), edge: 8)?.pixels,
                       CGSize(width: 16, height: 32))
        contents = nil
        XCTAssertFalse(manager.fileExists(atPath: temporaryDirectory.path))

        var corrupt = bytes
        let directorySignature = try XCTUnwrap(corrupt.range(of: Data([0x50, 0x4b, 0x01, 0x02])))
        corrupt[directorySignature.lowerBound + 16] ^= 0xff
        try corrupt.write(to: archive)
        XCTAssertThrowsError(try LivePhotoArchive.open(archive))
    }
}
