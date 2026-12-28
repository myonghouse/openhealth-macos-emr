import XCTest
@testable import OpenHealthEMR

final class FramePreviewTests: XCTestCase {
  private func query(_ number: UInt32) throws -> OHFramePreviewQuery {
    var frame = OHFrame()
    frame.seriesUid = "1.2.3.4"
    frame.sopUid = "1.2.3.4.2"
    frame.frameNumber = number
    return try EvidencePreview.query(patient: "fixture", study: "1.2.3", frame: frame)
  }

  func testFrameAndPointScope() throws {
    XCTAssertThrowsError(try query(0))
    let q = try query(1)
    var row = OHFramePreview()
    row.identity = q
    row.width = 2
    row.height = 1
    row.frameCount = 2
    row.gridFingerprint = "grid"
    row.gray8 = Data([0, 255])
    var point = OHPreviewPoint()
    point.x = 0
    point.y = 0
    point.annotation.patientID = q.patientID
    point.annotation.annotationID = "note"
    point.annotation.version = 1
    point.annotation.input.studyUid = q.studyUid
    point.annotation.input.frame = q.frame
    point.annotation.input.gridFingerprint = "grid"
    point.annotation.input.label = "label"
    row.points = [point]
    XCTAssertEqual(try EvidencePreview(row, for: q).image.width, 2)
    XCTAssertThrowsError(try EvidencePreview(row, for: query(2)))
    func reject(_ change: (inout OHFramePreview) -> Void) {
      var other = row
      change(&other)
      XCTAssertThrowsError(try EvidencePreview(other, for: q))
    }
    reject { $0.identity.patientID = "other" }
    reject { $0.width = UInt32.max }
    reject { $0.gray8 = Data() }
    reject { $0.frameCount = 0 }
    reject { $0.points[0].clearX() }
    reject { $0.points[0].y = 1 }
    reject { $0.points[0].annotation.patientID = "other" }
    reject { $0.points[0].annotation.input.studyUid = "1.9" }
    reject { $0.points[0].annotation.input.frame.frameNumber = 2 }
    reject { $0.points[0].annotation.input.frame.sopUid = "1.9" }
    reject { $0.points[0].annotation.input.gridFingerprint = "other" }
    reject { $0.points.append(point) }
  }

  func testFramePreviewLoopback() async throws {
    guard let raw = ProcessInfo.processInfo.environment["OH_FOLLOWUP_PORT"], let port = UInt16(raw)
    else { throw XCTSkip("Opt-in web fixture required") }
    let client = ClinicRPC(origin: URL(string: "http://127.0.0.1:\(port)")!, token: "synthetic")
    for number: UInt32 in [1, 2] {
      let q = try query(number)
      let reply = try await client.readFramePreview(q)
      let preview = try EvidencePreview(reply, for: q)
      XCTAssertEqual(preview.row.points.count, number == 1 ? 1 : 0)
      XCTAssertEqual(preview.row.gray8.first, number == 1 ? 70 : 190)
    }
  }
}
