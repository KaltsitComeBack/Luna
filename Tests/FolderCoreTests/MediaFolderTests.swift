import Foundation
import XCTest
@testable import FolderCore

final class MediaFolderTests: XCTestCase {
    func testFlatFolderFiltersAndSortsMixedMedia() throws {
        let fs = FileManager.default
        let root = fs.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fs.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fs.removeItem(at: root) }
        let sub = root.appendingPathComponent("nested.jpg", isDirectory: true)
        try fs.createDirectory(at: sub, withIntermediateDirectories: true)
        for path in ["shot10.JPG", "shot2.MOV", ".hidden.png", "readme.txt", "nested.jpg/inside.png"] {
            try Data().write(to: root.appendingPathComponent(path))
        }
        let result = try MediaFolder.contents(of: root)
        XCTAssertEqual(result.map(\.url.lastPathComponent), ["shot2.MOV", "shot10.JPG"])
        XCTAssertEqual(result.map(\.isVideo), [true, false])
    }

    func testRenameKeepsExtensionAndDirectory() throws {
        let url = URL(fileURLWithPath: "/test/slide.01.heic")
        XCTAssertEqual(try MediaFolder.renamedURL(for: url, stem: "海边 02").path, "/test/海边 02.heic")
        for invalid in ["", " ", ".", "..", "../outside", "a\nb"] {
            XCTAssertThrowsError(try MediaFolder.renamedURL(for: url, stem: invalid))
        }
    }

    func testLivePhotoArchiveIsOneBrowsableItem() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let archive = folder.appendingPathComponent("Motion.LIVP")
        try Data().write(to: archive)
        try Data().write(to: folder.appendingPathComponent("Unrelated.zip"))
        let files = try MediaFolder.contents(of: folder)
        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(files.first?.kind, .livePhoto)
        XCTAssertEqual(MediaFile(url: archive)?.isLivePhoto, true)
    }
}
