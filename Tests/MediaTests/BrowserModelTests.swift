import Foundation
import XCTest
@testable import LumaView

final class BrowserModelTests: XCTestCase {
    @MainActor
    private func waitForScan(_ model: BrowserModel) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while model.loading && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(model.loading)
        XCTAssertNil(model.errorMessage)
    }

    @MainActor
    func testDirectOpenAndRefreshKeepOnlyTheRequestedHiddenFile() async throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        var flagged = folder.appendingPathComponent("11-hidden.jpg")
        let dot = folder.appendingPathComponent(".hidden.jpg")
        let normal = folder.appendingPathComponent("2-visible.jpg")
        for file in [normal, flagged, dot] { try MediaFixtures.portraitJPEG(at: file) }
        var flags = URLResourceValues()
        flags.isHidden = true
        try flagged.setResourceValues(flags)

        let model = BrowserModel()
        model.open(folder)
        try await waitForScan(model)
        XCTAssertEqual(model.files.map(\.url), [normal.standardizedFileURL])
        for hidden in [dot, flagged] {
            model.open(hidden)
            try await waitForScan(model)
            XCTAssertEqual(model.selected?.url, hidden.standardizedFileURL)
            model.refresh()
            try await waitForScan(model)
            XCTAssertEqual(model.selected?.url, hidden.standardizedFileURL)
            XCTAssertEqual(model.files.count, 2)
            XCTAssertTrue(model.files.contains { $0.url == normal.standardizedFileURL })
        }
        try fm.removeItem(at: flagged)
        model.refresh()
        try await waitForScan(model)
        XCTAssertEqual(model.files.map(\.url), [normal.standardizedFileURL])
        XCTAssertEqual(model.selected?.url, normal.standardizedFileURL)
    }

    @MainActor
    func testRefreshReloadsDisplayAndThumbnailEvenIfAttributesAreUnchanged() async throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: folder) }
        let file = folder.appendingPathComponent("photo.jpg")
        try MediaFixtures.portraitJPEG(at: file)
        let model = BrowserModel()
        model.open(file)
        try await waitForScan(model)
        let pipeline = ImagePipeline.shared
        let first = await pipeline.image(file, edge: 2048)
        let thumbnail = await pipeline.thumbnail(file, video: false)
        let before = try XCTUnwrap(first?.image)
        let small = try XCTUnwrap(thumbnail?.image)
        model.refresh()
        try await waitForScan(model)
        let refreshed = await pipeline.image(file, edge: 2048)
        let newThumbnail = await pipeline.thumbnail(file, video: false)
        XCTAssertFalse(try XCTUnwrap(refreshed?.image) === before)
        XCTAssertFalse(try XCTUnwrap(newThumbnail?.image) === small)
    }
}
