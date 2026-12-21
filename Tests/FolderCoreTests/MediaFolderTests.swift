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
        for path in ["shot10.JPG", "shot3.SVG", "shot2.MOV", ".hidden.png", "readme.txt", "nested.jpg/inside.png"] {
            try Data().write(to: root.appendingPathComponent(path))
        }
        let result = try MediaFolder.contents(of: root)
        XCTAssertEqual(result.map(\.url.lastPathComponent), ["shot2.MOV", "shot3.SVG", "shot10.JPG"])
        XCTAssertEqual(result.map(\.isVideo), [true, false, false])
    }

    func testNaturalSortMatchesURLComparatorForMixedNames() throws {
        let fs = FileManager.default
        let folder = fs.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fs.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fs.removeItem(at: folder) }
        let names = ["照片 10.jpg", "照片 2.jpg", "a 20%.mov", "A 2%.MOV",
                     "a 02%.mov", "A 001%.mov", "花#9.jpg", "花#20.jpg", "100%25.jpg"]
        let urls = names.map { folder.appendingPathComponent($0, isDirectory: false) }
        for url in urls { try Data().write(to: url) }
        let expected = urls.map(\.standardizedFileURL).sorted {
            let a = $0.lastPathComponent, b = $1.lastPathComponent
            let order = a.localizedStandardCompare(b)
            return order == .orderedSame ? a < b : order == .orderedAscending
        }
        XCTAssertEqual(try MediaFolder.contents(of: folder).map(\.url), expected)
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
