import ChartKit
import XCTest

@testable import OpenHealthEMR

final class WorklistTests: XCTestCase {
  func testKRW() {
    XCTAssertEqual(parseWon(" 1,234,567 "), 1_234_567)
    for x in ["5,0", "1,000.0", "0", "-34", "5 4"] { XCTAssertNil(parseWon(x)) }
  }
  func testWorklistScoping() {
    let h = Fixtures.make()
    var f = WorkFilter()
    f.all = true
    XCTAssertEqual(f.rows(in: h, desk: .queue, query: "").count, 4)
    f.stage = .waiting
    XCTAssertEqual(f.rows(in: h, desk: .queue, query: "").count, 1)
    XCTAssertEqual(
      f.rows(in: h, desk: .registry, query: "oh-1042").first?.patient.id, h.members.first?.id)
    f.flagged = true
    XCTAssertEqual(f.rows(in: h, desk: .orders, query: "").count, 1)
    XCTAssertEqual(
      f.rows(in: h, desk: .billing, query: "").compactMap { $0.visit?.due }.reduce(0, +), 40000)
    XCTAssertFalse(f.rows(in: h, desk: .recalls, query: "").isEmpty)
  }
  func testVitalsSavedOnceOrNotAtAll() throws {
    var h = Fixtures.make()
    let baseline = h
    let p = h.members[0]
    XCTAssertThrowsError(try h.recordVitals([.pulse: "62", .saturation: "102"], for: p.id))
    XCTAssertEqual(h, baseline)
    let time = Date()
    try h.recordVitals([.pulse: "62", .temperature: "36.4"], for: p.id, at: time)
    XCTAssertEqual(h[p.id]?.readings(.pulse).last?.date, time)
    XCTAssertEqual(h[p.id]?.readings(.temperature).last?.value, 36.4)
    XCTAssertEqual(h.members[1], baseline.members[1])
  }
  func testLargeRegistryFilter() throws {
    var h = Household()
    for i in 0..<400 { try h.register(Member("Sample \(i)", "", birth: "1992-01-01")) }
    let start = Date()
    for _ in 0..<10 {
      XCTAssertEqual(WorkFilter().rows(in: h, desk: .registry, query: "Sample 30").count, 11)
    }
    print("Registry 400 patients 10 searches ms", Int(-start.timeIntervalSinceNow * 1000))
  }

  @MainActor func testFiltersPreservePatientContext() async throws {
    let s = EMRWorkspace(
      storageURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    s.desk = .billing
    s.query = "OH-1042"
    let id = UUID()
    s.workID = id
    s.desk = .billing
    XCTAssertEqual(s.workID, id)
    XCTAssertEqual(s.query, "OH-1042")
    s.desk = .orders
    XCTAssertNil(s.workID)
    XCTAssertTrue(s.query.isEmpty)
  }

  func testPinnedLedgerSelectionDoesNotSubstituteAnotherPatient() {
    let rows = WorkFilter().rows(in: Fixtures.make(), desk: .billing, query: "")
    let selected = WorkItem.selection(in: rows, id: nil, scope: .billing)
    XCTAssertEqual(selected?.visit?.due, 22000)
    let remaining = rows.filter { $0.id != selected?.id }
    XCTAssertFalse(remaining.isEmpty)
    XCTAssertNil(WorkItem.selection(in: remaining, id: selected?.id, scope: .billing))
  }
}
