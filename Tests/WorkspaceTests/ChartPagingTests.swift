import ChartKit
import XCTest
@testable import OpenHealthEMR

final class ChartPagingTests: XCTestCase {
  func testInvalidCursorAndMixedPages() throws {
    var page = OHChartPageInfo()
    page.snapshotID = "a"
    page.number = 1
    page.nextToken = "t"
    func validate(_ count: Int, _ patient: String, _ target: ChartPageTarget?) throws -> ChartPageLinks? {
      try ChartPageLinks.validate(page, patient: patient, count: count, target: target)
    }
    let next = try XCTUnwrap(validate(100, "p", nil)?.next)
    XCTAssertThrowsError(try validate(101, "p", nil))
    XCTAssertThrowsError(try validate(0, "p", nil))
    XCTAssertThrowsError(try validate(1, "p", next))
    page.number = 2
    page.previousToken = "back"
    XCTAssertThrowsError(try validate(1, "p", next))
    page.nextToken = ""
    XCTAssertEqual(try validate(1, "p", next)?.previous?.number, 1)
    XCTAssertThrowsError(try validate(1, "other", next))
    page.snapshotID = "changed"
    XCTAssertThrowsError(try validate(1, "p", next))
    XCTAssertThrowsError(try ChartPageLinks.validate(nil, patient: "p", count: 1, target: next))
  }

  func testBothChartsAdvanceAndReturn() async throws {
    guard let raw = ProcessInfo.processInfo.environment["OH_FOLLOWUP_PORT"], let port = UInt16(raw)
    else { throw XCTSkip("Opt-in gRPC-Web fixture required") }
    let client = ClinicRPC(origin: URL(string: "http://127.0.0.1:\(port)")!, token: "synthetic")
    let first = try await client.releasedPage(nil)
    let second = try await client.releasedPage(XCTUnwrap(first.links?.next))
    XCTAssertEqual(second.history.panels.map(\.panelID), ["self2"])
    let back = try await client.releasedPage(XCTUnwrap(second.links?.previous))
    XCTAssertEqual(back.history.panels.map(\.panelID), ["self1"])
    var q = OHPatientQuery()
    q.patientID = "fixture"
    let (_, links) = try await client.readPanels(q, target: nil)
    let (older, page) = try await client.readPanels(q, target: XCTUnwrap(links?.next))
    XCTAssertEqual(older.panels.map(\.panelID), ["two"])
    let (returned, _) = try await client.readPanels(q, target: XCTUnwrap(page?.previous))
    XCTAssertEqual(returned.panels.map(\.panelID), ["one"])
  }

  @MainActor func testClearingStoreRejectsLateCompletion() async throws {
    let store = MyRecordsStore()
    var reply = OHMyRecords()
    reply.patientID = "p"
    let result = try ReleasedRecords(reply)
    var resume: CheckedContinuation<Void, Never>?
    let started = expectation(description: "in flight")
    let done = expectation(description: "late response")
    store.fetch {
      await withCheckedContinuation { resume = $0; started.fulfill() }
      done.fulfill()
      return result
    }
    await fulfillment(of: [started], timeout: 3)
    store.clear()
    resume?.resume()
    await fulfillment(of: [done], timeout: 3)
    await Task.yield()
    guard case .idle = store.state else { return XCTFail("Cancelled result restored") }
  }
}

extension ChartPagingTests {
  func testLargeTimelinePreservesPageBoundariesAndFullSearch() async throws {
    let now = Date(timeIntervalSince1970: 50000)
    let entries = (0..<50000).reversed().map { i in
      Entry(.visit, "visit-\(i)", date: Date(timeIntervalSince1970: Double(i + 51)))
    }
    let index = TimelineIndex(entries: entries)
    let results = try await index.search("", kind: nil, now: now)
    let first = results.window(at: 0)
    XCTAssertEqual(first.count, 50000)
    XCTAssertEqual(first.upcoming.count, 50)
    XCTAssertEqual(first.past.count, 50)
    XCTAssertEqual(first.upcoming.first?.title, "visit-49950")
    XCTAssertEqual(first.past.first?.title, "visit-49949")
    XCTAssertEqual(results.window(at: 100).past.first?.title, "visit-49899")
    XCTAssertEqual(results.window(at: 49900).past.last?.title, "visit-0")
    let match = try await index.search("VISIT-0", kind: .visit, now: now)
    XCTAssertEqual(match.window(at: 49900).count, 1)
    XCTAssertEqual(match.window(at: 49900).offset, 0)
  }
}

extension ChartPagingTests {
  func testIndependentImagingPages() async throws {
    guard let raw = ProcessInfo.processInfo.environment["OH_FOLLOWUP_PORT"], let port = UInt16(raw)
    else { throw XCTSkip("Opt-in gRPC-Web fixture required") }
    let client = ClinicRPC(origin: URL(string: "http://127.0.0.1:\(port)")!, token: "synthetic")
    let studies = try await client.studyPage("fixture")
    let uid = try XCTUnwrap(studies.rows.first?.studyUid)
    let (detail, reports) = try await client.readImaging("fixture", study: uid)
    XCTAssertEqual(detail.study.studyUid, uid)
    let olderStudies = try await client.studyPage("fixture", target: XCTUnwrap(studies.links?.next))
    XCTAssertEqual(olderStudies.rows.first?.studyUid, "1.2.4")
    let olderReports = try await client.reportPage("fixture", study: uid, target: XCTUnwrap(reports.links?.next))
    XCTAssertEqual(olderReports.rows.first?.reportID, "old")
    let returned = try await client.reportPage("fixture", study: uid, target: XCTUnwrap(olderReports.links?.previous))
    XCTAssertEqual(returned.rows.first?.reportID, "latest")
    XCTAssertEqual(returned.rows.first?.input.studyUid, uid)
  }

  func testWorklistScopeAndLegacyFiltering() throws {
    var list = OHReportList()
    list.patientID = "p"
    var row = OHReport()
    row.patientID = "p"
    row.reportID = "r"
    row.version = 1
    row.input.studyUid = "other"
    list.reports = [row]
    XCTAssertTrue(try ClinicRPC.validateWorklist(list, patient: "p", study: "ct").rows.isEmpty)
    list.page.snapshotID = "snapshot"
    list.page.number = 1
    list.studyUid = "ct"
    XCTAssertThrowsError(try ClinicRPC.validateWorklist(list, patient: "p", study: "ct"))
    list.reports = []
    list.studyUid = "other"
    XCTAssertThrowsError(try ClinicRPC.validateWorklist(list, patient: "p", study: "ct"))
  }
}
