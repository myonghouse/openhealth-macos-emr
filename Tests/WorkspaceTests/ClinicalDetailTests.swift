import XCTest

@testable import OpenHealthEMR

final class ClinicalDetailTests: XCTestCase {
  func testTrendFiltersAndGoals() {
    var input = OHBodyInput()
    var goal = PanelTargets()
    goal.weightChange = "-2"
    goal.weight = "60"
    XCTAssertTrue(goal.valid)
    goal.apply(to: &input)
    XCTAssertEqual(input.weightChangeKg, "-2")
    XCTAssertFalse(input.hasMuscleChangeKg)
    goal.weight = "-3"
    XCTAssertFalse(goal.valid)
    var value = OHBodyValue()
    value.metric = .fatPercent
    value.unit = "%"
    var p = OHBodyPanel()
    p.input.measuredAt = "2026-12-25T00:00:00+09:00"
    value.decimalValue = "24"
    p.input.values = [value]
    var next = p
    next.input.measuredAt = "2026-12-26T00:00:00.000Z"
    next.input.values[0].decimalValue = "22"
    var invalid = p
    invalid.voided = true
    var points = BodyTrendPoint.points([next, invalid, p], key: 30)
    XCTAssertEqual(points.count, 2)
    guard points.count == 2 else { return }
    XCTAssertEqual(points[1].delta(from: points[0]), -2)
    next.input.deviceID = "b"
    points = BodyTrendPoint.points([next, p], key: 30)
    XCTAssertNil(points[1].delta(from: points[0]))
  }
  func testPDFAcknowledgement() {
    var cmd = OHReportChange()
    cmd.revision.requestID = "r1"
    cmd.newPdf = Data("%PDF-1.7".utf8)
    cmd.input.attachmentRefs = ["prior"]
    var r = OHReport()
    r.input.attachmentRefs = ["prior", "new"]
    XCTAssertFalse(ReportPDF.accepted(r, for: cmd))
    r.pdfRequestID = "r1"
    XCTAssertTrue(ReportPDF.accepted(r, for: cmd))
    r.input.attachmentRefs = ["prior", "prior"]
    XCTAssertFalse(ReportPDF.accepted(r, for: cmd))
    XCTAssertFalse(ReportPDF.valid(Data("bad".utf8)))
  }
  func testStructuredFinding() {
    var f = OHFinding()
    f.text = "test"
    f.size = "4"
    XCTAssertFalse(ReportFindings.valid([f]))
    f.unit = "mm"
    XCTAssertTrue(ReportFindings.valid([f, f]))
    f.size = "-2"
    XCTAssertFalse(ReportFindings.valid([f]))
  }
}
