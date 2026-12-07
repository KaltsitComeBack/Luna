import CoreMedia
import Foundation
import XCTest
@testable import LumaView

final class ReportTests: XCTestCase {
    func testHDRLabelsRequireSignalsFromTheFormat() {
        let hlg = kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String
        let pq = kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String
        XCTAssertNil(MetadataReader.hdrLabel(fourCC: "hvc1", atoms: [:], transfer: nil))
        XCTAssertEqual(MetadataReader.hdrLabel(fourCC: "hvc1", atoms: [:], transfer: hlg), "HLG")
        XCTAssertEqual(MetadataReader.hdrLabel(fourCC: "hvc1", atoms: [:], transfer: pq), "PQ (ST 2084)")
        XCTAssertEqual(MetadataReader.hdrLabel(fourCC: "hvc1", atoms: ["dvvC": Data([1])], transfer: hlg), "Dolby Vision")
        XCTAssertEqual(MetadataReader.hdrLabel(fourCC: "dvh1", atoms: [:], transfer: nil), "Dolby Vision")
    }

    func testReportPreservesNumericValuesAndMarksPartialExports() throws {
        var report = MediaReport(url: URL(fileURLWithPath: "/test/partial.heic"))
        report.flatten(["exposure": [1, 0], "enabled": true] as [String: Any], group: "XMP")
        XCTAssertTrue(report.metadata.contains { $0.key == "exposure[0]" && $0.value == "1" })
        XCTAssertTrue(report.metadata.contains { $0.key == "enabled" && $0.value == "true" })
        for index in 0..<5000 { report.raw("XMP", "tag", String(index)) }
        XCTAssertEqual(report.metadata.count, 4096)
        let result = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(report)) as? [String: Any])
        XCTAssertEqual(result["truncated"] as? Bool, true)
    }
}
