import XCTest
@testable import OpenHealthEMR

final class BodyRevisionTests: XCTestCase {
  private func panel(_ version: UInt32) -> OHBodyPanel {
    var p = OHBodyPanel()
    p.patientID = "fixture"
    p.panelID = "m"
    p.version = version
    p.input.source = "manual"
    p.input.measuredAt = "2026-12-28T00:00:00Z"
    p.input.values = [PanelRules.template[0]]
    p.input.values[0].decimalValue = "63"
    return p
  }

  func testCrossPanelAndStaleRevisions() throws {
    var current = panel(3)
    current.voided = true
    var response = OHBodyRevisions()
    response.patientID = current.patientID
    response.panelID = current.panelID
    response.currentVersion = current.version
    response.page.number = 1
    response.page.snapshotID = "snap"
    response.page.nextToken = "older"
    response.prior = [panel(2)]
    let first = try BodyRevisionPage(response, current: current)
    func reject(_ change: (inout OHBodyRevisions) -> Void) {
      var invalid = response
      change(&invalid)
      XCTAssertThrowsError(try BodyRevisionPage(invalid, current: current))
    }
    reject { $0.currentVersion = 4 }
    reject { $0.prior[0].patientID = "other" }
    reject { $0.prior[0].panelID = "other" }
    reject { $0.prior[0].input.deviceID = "other" }
    reject { $0.prior.append(panel(2)) }
    reject { $0.prior[0].version = 4 }
    response.page.nextToken = ""
    response.page.previousToken = "back"
    response.page.number = 2
    XCTAssertThrowsError(try BodyRevisionPage(response, current: current, target: first.links?.next, previous: first))
  }

  func testRevisionLoopback() async throws {
    guard let raw = ProcessInfo.processInfo.environment["OH_FOLLOWUP_PORT"], let port = UInt16(raw)
    else { throw XCTSkip("Opt-in web fixture required") }
    let client = ClinicRPC(origin: URL(string: "http://127.0.0.1:\(port)")!, token: "synthetic")
    let current = panel(3)
    var q = OHBodyRevisionQuery()
    q.patientID = current.patientID
    q.panelID = current.panelID
    q.expectedVersion = current.version
    q.page = ChartPageLinks.request(nil)
    let reply = try await client.listRevisions(q)
    let first = try BodyRevisionPage(reply, current: current)
    let next = try XCTUnwrap(first.links?.next)
    q.page = ChartPageLinks.request(next)
    let second = try await client.listRevisions(q)
    let older = try BodyRevisionPage(second, current: current, target: next, previous: first)
    XCTAssertEqual(older.prior.first?.version, 1)
    XCTAssertEqual(older.prior.first?.input.values.first?.decimalValue, "0")
  }
}
