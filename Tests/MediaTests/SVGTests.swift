import AppKit
import XCTest
@testable import LumaView

final class SVGTests: XCTestCase {
    @MainActor
    func testZoomRendersBeyondDeclaredSize() async throws {
        _ = NSApplication.shared
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".svg")
        defer { try? FileManager.default.removeItem(at: url) }
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" width="600" height="300" viewBox="0 0 24 12">
          <circle cx="12" cy="6" r="5"/>
        </svg>
        """
        try Data(svg.utf8).write(to: url)
        let canvas = RasterCanvasView(frame: NSRect(x: 0, y: 0, width: 500, height: 400))
        defer { canvas.close() }
        func waitForWidth(_ width: Int) async throws {
            let end = ContinuousClock.now + .seconds(3)
            while canvas.bitmap?.width != width && ContinuousClock.now < end {
                try await Task.sleep(for: .milliseconds(5))
            }
            XCTAssertEqual(canvas.bitmap?.width, width)
        }
        canvas.open(url)
        try await waitForWidth(2048)
        canvas.zoom(to: 5)
        try await waitForWidth(3072)
    }

    func testVectorPreviewThumbnailDetailAndMetadata() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".SVG")
        defer { try? FileManager.default.removeItem(at: url) }
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 12">
          <rect width="12" height="12" fill="red"/>
        </svg>
        """
        try Data(svg.utf8).write(to: url)
        let small = await ImagePipeline.shared.thumbnail(url, video: false)
        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(small?.image))
        XCTAssertEqual(bitmap.pixelsWide, 256)
        XCTAssertEqual(bitmap.pixelsHigh, 128)
        XCTAssertEqual(bitmap.colorAt(x: 32, y: 32)?.redComponent, 1)
        XCTAssertEqual(bitmap.colorAt(x: 192, y: 32)?.alphaComponent, 0)
        let preview = await ImagePipeline.shared.image(url, edge: 2048)
        XCTAssertEqual(preview?.scalable, true)
        XCTAssertEqual(preview?.image?.width, 2048)
        let detail = await ImagePipeline.shared.image(url, edge: 3072)
        XCTAssertEqual(detail?.image?.width, 3072)
        XCTAssertEqual(preview?.pixels, detail?.pixels)
        let report = await MetadataReader.shared.image(url, file: MediaReport(url: url))
        XCTAssertTrue(report.summary.contains { $0.value == "0 0 24 12" })
        try Data("broken".utf8).write(to: url, options: .atomic)
        let broken = await ImagePipeline.shared.image(url, edge: 2048)
        XCTAssertNil(broken)
    }
}
