import XCTest
@testable import OpenHealthEMR

final class FollowUpBoardTests: XCTestCase {
  func testScopeAndCounts() throws {
    let filter = FollowUpFilter(facility: "clinic", assignee: "Team A")
    var r = OHAssignedFollowUpPage()
    r.facilityID = filter.facility
    r.assignee = filter.assignee
    r.page.number = 1
    r.page.snapshotID = "day"
    r.clinicDate = "2026-12-28"
    r.openCount = 1
    r.todayCount = 1
    var row = OHAssignedFollowUp()
    row.facilityID = filter.facility
    row.task.patientID = "p"
    row.task.taskID = "t"
    row.task.version = 1
    row.task.state = .open
    row.task.assignee = filter.assignee
    row.task.dueDate = r.clinicDate
    row.task.source.patientID = "p"
    row.task.source.kind = .screening
    row.task.source.recordID = "s"
    row.task.source.version = 2
    r.rows = [row]
    XCTAssertEqual(try AssignedPage(r, filter: filter).due, 1)
    func reject(_ change: (inout OHAssignedFollowUpPage) -> Void) {
      var invalid = r
      change(&invalid)
      XCTAssertThrowsError(try AssignedPage(invalid, filter: filter))
    }
    reject { $0.rows[0].facilityID = "other" }
    reject { $0.rows[0].task.assignee = "Team B" }
    reject { $0.rows[0].task.source.patientID = "other" }
    reject { $0.rows[0].task.state = .cancelled }
    reject { $0.rows[0].task.dueDate = "2026-12-27" }
    reject { $0.todayCount = 0 }
    reject { $0.overdueCount = .max }
    r.openCount = 101
    r.todayCount = 101
    r.rows = (0..<100).map { i in
      var copy = row
      copy.task.taskID = String(i)
      return copy
    }
    r.page.nextToken = "next"
    let target = try XCTUnwrap(AssignedPage(r, filter: filter).links?.next)
    r.rows = [row]
    r.page.number = 2
    r.page.nextToken = ""
    r.page.previousToken = "prev"
    XCTAssertEqual(try AssignedPage(r, filter: filter, target: target).tasks.count, 1)
    r.todayCount = 100
    r.overdueCount = 1
    XCTAssertThrowsError(try AssignedPage(r, filter: filter, target: target))
  }

  func testAssignedLoopback() async throws {
    guard let raw = ProcessInfo.processInfo.environment["OH_FOLLOWUP_PORT"], let port = UInt16(raw)
    else { throw XCTSkip("Opt-in web fixture required") }
    let client = ClinicRPC(origin: URL(string: "http://127.0.0.1:\(port)")!, token: "synthetic")
    let all = try await client.assignedPage(FollowUpFilter(facility: "clinic"))
    XCTAssertEqual(all.late, 1)
    XCTAssertEqual(all.due, 1)
    XCTAssertEqual(all.tasks.map(\.patientID), ["p0", "p1"])
    let team = try await client.assignedPage(FollowUpFilter(facility: "clinic", assignee: "Team B"))
    XCTAssertEqual(team.late, 0)
    XCTAssertEqual(team.tasks.map(\.patientID), ["p1"])
  }
}
