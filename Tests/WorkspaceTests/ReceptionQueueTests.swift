import XCTest
@testable import OpenHealthEMR

final class ReceptionQueueTests: XCTestCase {
  func testQueueScope() throws {
    let scope = ReceptionScope(facility: "clinic", date: "2026-12-28", department: "General")
    var r = OHReceptionPage()
    r.facilityID = scope.facility
    r.department = scope.department
    r.serviceDate = scope.date
    r.page.number = 1
    r.page.snapshotID = "s"
    r.page.nextToken = "next"
    var row = OHReceptionTicket()
    row.facilityID = scope.facility
    row.serviceDate = scope.date
    row.department = scope.department
    row.ticketNumber = 7
    row.stage = .waiting
    row.checkedInAt = "2026-12-28T00:00:00Z"
    r.tickets = [row]
    let first = try ReceptionSnapshot(r, scope: scope)
    func reject(_ change: (inout OHReceptionPage) -> Void) {
      var invalid = r
      change(&invalid)
      XCTAssertThrowsError(try ReceptionSnapshot(invalid, scope: scope))
    }
    reject { $0.tickets.append(row) }
    reject { $0.tickets[0].facilityID = "other" }
    reject { $0.tickets[0].department = "other" }
    reject { $0.tickets[0].serviceDate = "2026-12-27" }
    reject { $0.tickets[0].stage = .unknown }
    reject { $0.tickets[0].checkedInAt = "bad" }
    reject { $0.tickets[0].ticketNumber = 0 }
    var changed = scope
    changed.department = ""
    r.department = ""
    r.page.number = 2
    r.page.previousToken = "prev"
    r.page.nextToken = ""
    XCTAssertThrowsError(try ReceptionSnapshot(r, scope: changed, target: first.links?.next))
  }

  func testReceptionLoopback() async throws {
    guard let raw = ProcessInfo.processInfo.environment["OH_FOLLOWUP_PORT"], let port = UInt16(raw)
    else { throw XCTSkip("Opt-in web fixture required") }
    let client = ClinicRPC(origin: URL(string: "http://127.0.0.1:\(port)")!, token: "synthetic")
    let scope = ReceptionScope(facility: "clinic", date: "2026-12-28")
    let first = try await client.receptionPage(scope)
    XCTAssertEqual(first.rows.first?.ticketNumber, 7)
    let second = try await client.receptionPage(scope, target: XCTUnwrap(first.links?.next))
    XCTAssertEqual(second.rows.first?.ticketNumber, 8)
    XCTAssertEqual(second.rows.first?.stage, .inVisit)
  }
}
