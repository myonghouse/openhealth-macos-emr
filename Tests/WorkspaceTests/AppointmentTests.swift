import XCTest
@testable import OpenHealthEMR

final class AppointmentTests: XCTestCase {
  func testChoicesWithoutAppointmentsCanContinue() throws {
    var reply = OHMyAppointments()
    reply.patientID = "self"
    reply.page.number = 1
    reply.page.snapshotID = "choices"
    reply.page.nextToken = "more"
    XCTAssertThrowsError(try AppointmentPage(reply))
    var offer = OHMyBookingOffer()
    offer.patientID = reply.patientID
    offer.offerID = "choice"
    offer.clinic = "clinic"
    offer.service = "visit"
    offer.action = .book
    offer.slotID = "slot"
    offer.slotVersion = 1
    offer.startsAt = "2026-01-01T00:00:00Z"
    offer.endsAt = "2026-01-01T00:10:00Z"
    reply.offers = [offer]
    XCTAssertEqual(try AppointmentPage(reply).links?.next?.number, 2)
  }

  func testSelfScopeAndTime() throws {
    var reply = OHMyAppointments()
    reply.patientID = "self"
    reply.page.number = 1
    reply.page.snapshotID = "appointments"
    var row = OHMyAppointment()
    row.patientID = reply.patientID
    row.appointmentID = "a1"
    row.version = 1
    row.clinic = "clinic"
    row.service = "visit"
    row.state = .confirmed
    row.startsAt = "2026-12-29T09:00:00+09:00"
    row.endsAt = "2026-12-29T09:30:00+09:00"
    reply.appointments = [row]
    XCTAssertEqual(try AppointmentPage(reply).rows.count, 1)
    func reject(_ change: (inout OHMyAppointments) -> Void) {
      var r = reply
      change(&r)
      XCTAssertThrowsError(try AppointmentPage(r))
    }
    reject { $0.appointments[0].patientID = "staff" }
    reject { $0.appointments.append(row) }
    reject { $0.appointments[0].state = .unknown }
    reject { $0.appointments[0].startsAt = "2026-02-30T09:00:00Z" }
    reject { $0.appointments[0].startsAt = "2026-12-28T09:00:00" }
    reject { $0.appointments[0].endsAt = row.startsAt }
  }
  func testAppointmentLoopback() async throws {
    guard let raw = ProcessInfo.processInfo.environment["OH_FOLLOWUP_PORT"], let port = UInt16(raw)
    else { throw XCTSkip("Opt-in web fixture required") }
    let client = ClinicRPC(origin: URL(string: "http://127.0.0.1:\(port)")!, token: "synthetic")
    let page = try await client.appointmentPage(nil)
    XCTAssertEqual(page.rows.first?.state, .confirmed)
    XCTAssertEqual(page.rows.first?.location, "Room 2")
  }
}
