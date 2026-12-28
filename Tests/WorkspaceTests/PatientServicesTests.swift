import XCTest
@testable import OpenHealthEMR

final class PatientServicesTests: XCTestCase {
  func testInboxScope() throws {
    var reply = OHMyMessages()
    reply.patientID = "self"
    reply.page.number = 1
    reply.page.snapshotID = "messages"
    var m = OHMyMessage()
    m.patientID = reply.patientID
    m.messageID = "m"
    m.subject = "Visit"
    m.sender = "Clinic"
    m.text = "Reception"
    m.releasedAt = "2026-12-29T00:00:00Z"
    reply.messages = [m]
    XCTAssertEqual(try InboxPage(reply).messages.count, 1)
    func reject(_ change: (inout OHMyMessages) -> Void) {
      var invalid = reply
      change(&invalid)
      XCTAssertThrowsError(try InboxPage(invalid))
    }
    reject { $0.messages[0].patientID = "other" }
    reject { $0.messages.append(m) }
    reject { $0.messages[0].text = " " }
    reject { $0.messages[0].releasedAt = "bad" }
    XCTAssertThrowsError(try InboxPage(reply, target: ChartPageTarget(patientID: "other",
      number: 1, token: "x", snapshotID: "messages")))
  }

  func testInboxLoopback() async throws {
    guard let raw = ProcessInfo.processInfo.environment["OH_FOLLOWUP_PORT"], let port = UInt16(raw)
    else { throw XCTSkip("Opt-in web fixture required") }
    let client = ClinicRPC(origin: URL(string: "http://127.0.0.1:\(port)")!, token: "synthetic")
    let page = try await client.inboxPage(nil)
    XCTAssertEqual(page.messages.first?.text, "<b>Reception</b> & desk")
  }
}

extension PatientServicesTests {
  func testVisitRequestScope() throws {
    var row = OHMyAppointment()
    row.appointmentID = "a"
    row.patientID = "self"
    row.version = 1
    row.state = .completed
    XCTAssertThrowsError(try row.visitRequest())
    row.canRequestConfirmation = true
    let q = try row.visitRequest()
    var reply = OHVisitConfirmationReceipt()
    reply.request = q
    reply.patientID = "other"
    reply.reference = "r"
    reply.receivedAt = "2026-12-29T00:00:00Z"
    XCTAssertThrowsError(try row.visitReference(reply, for: q))
    reply.patientID = "self"
    XCTAssertThrowsError(try row.visitReference(reply, for: row.visitRequest()))
    row.version = 2
    XCTAssertThrowsError(try row.visitReference(reply, for: q))
    row.confirmationReference = "r"
    XCTAssertThrowsError(try row.visitRequest())
  }

  func testVisitConfirmationLoopback() async throws {
    guard let raw = ProcessInfo.processInfo.environment["OH_FOLLOWUP_PORT"], let port = UInt16(raw)
    else { throw XCTSkip("Opt-in web fixture required") }
    let client = ClinicRPC(origin: URL(string: "http://127.0.0.1:\(port)")!, token: "synthetic")
    let page = try await client.appointmentPage(nil)
    let row = try XCTUnwrap(page.rows.first(where: { $0.canRequestVisit }))
    let q = try row.visitRequest()
    let reply = try await client.requestVisitConfirmation(q)
    XCTAssertEqual(try row.visitReference(reply, for: q), "VC-100")
  }
}

extension PatientServicesTests {
  func testReleaseHistoryScope() throws {
    var reply = OHMyReleases()
    reply.patientID = "self"
    reply.page.number = 1
    reply.page.snapshotID = "releases"
    var e = OHMyRelease()
    e.patientID = reply.patientID
    e.eventID = "e"
    e.version = 1
    e.kind = .report
    e.action = .withdrawn
    e.occurredAt = "2026-12-29T00:00:00Z"
    reply.events = [e]
    XCTAssertEqual(try ReleaseHistoryPage(reply).events.count, 1)
    func reject(_ change: (inout OHMyReleases) -> Void) {
      var invalid = reply
      change(&invalid)
      XCTAssertThrowsError(try ReleaseHistoryPage(invalid))
    }
    reject { $0.events[0].patientID = "other" }
    reject { $0.events.append(e) }
    reject { $0.events[0].version = 0 }
    reject { $0.events[0].occurredAt = "bad" }
    reject { $0.events[0].action = .UNRECOGNIZED(5) }
    reject { $0.events[0].kind = .UNRECOGNIZED(5) }
    XCTAssertThrowsError(try ReleaseHistoryPage(reply, target: ChartPageTarget(patientID: "other",
      number: 1, token: "x", snapshotID: "releases")))
  }

  func testReleaseHistoryLoopback() async throws {
    guard let raw = ProcessInfo.processInfo.environment["OH_FOLLOWUP_PORT"], let port = UInt16(raw)
    else { throw XCTSkip("Opt-in web fixture required") }
    let client = ClinicRPC(origin: URL(string: "http://127.0.0.1:\(port)")!, token: "synthetic")
    let page = try await client.releaseHistoryPage(nil)
    XCTAssertEqual(page.events.map(\.action), [.withdrawn, .released])
  }
}

extension PatientServicesTests {
  func testAppointmentOfferScope() throws {
    var reply = OHMyAppointments()
    reply.patientID = "self"
    reply.page.number = 1
    reply.page.snapshotID = "appointments"
    var o = OHMyBookingOffer()
    o.offerID = "offer"
    o.action = .book
    o.patientID = reply.patientID
    o.clinic = "Clinic"
    o.service = "Visit"
    o.startsAt = "2026-12-29T00:00:00Z"
    o.endsAt = "2026-12-29T00:30:00Z"
    o.slotID = "slot"
    o.slotVersion = 2
    reply.offers = [o]
    XCTAssertEqual(try AppointmentPage(reply).offers.count, 1)
    func reject(_ change: (inout OHMyBookingOffer) -> Void) {
      var invalid = reply
      change(&invalid.offers[0])
      XCTAssertThrowsError(try AppointmentPage(invalid))
    }
    reject { $0.action = .move }
    reject { $0.action = .cancel }
    reject { $0.patientID = "other" }
    reject { $0.slotVersion = 0 }
    reject { $0.appointmentID = "a" }
    reply.offers.append(o)
    XCTAssertThrowsError(try AppointmentPage(reply))
  }

  func testBookingLoopback() async throws {
    guard let raw = ProcessInfo.processInfo.environment["OH_FOLLOWUP_PORT"], let port = UInt16(raw)
    else { throw XCTSkip("Opt-in web fixture required") }
    let client = ClinicRPC(origin: URL(string: "http://127.0.0.1:\(port)")!, token: "synthetic")
    let page = try await client.appointmentPage(nil)
    XCTAssertEqual(page.offers.map(\.action), [.book, .move, .cancel])
    for o in page.offers {
      let q = o.command()
      var r = try await client.changeMyAppointment(q)
      XCTAssertEqual(try o.result(r, for: q).state, o.action == .cancel ? .cancelled : .requested)
      XCTAssertThrowsError(try o.result(r, for: o.command()))
      r.request.slotID = "other"
      XCTAssertThrowsError(try o.result(r, for: q))
      r.request = q
      r.appointment.version = o.appointmentVersion
      XCTAssertThrowsError(try o.result(r, for: q))
    }
  }
}

extension PatientServicesTests {
  func testConfirmationMetadataRequiresCompletedVisit() throws {
    var reply = OHMyAppointments()
    reply.patientID = "self"
    reply.page.number = 1
    reply.page.snapshotID = "appointments"
    var row = OHMyAppointment()
    row.patientID = reply.patientID
    row.appointmentID = "a"
    row.version = 1
    row.clinic = "Clinic"
    row.service = "Visit"
    row.startsAt = "2026-12-29T00:00:00Z"
    row.endsAt = "2026-12-29T00:30:00Z"
    row.state = .confirmed
    row.confirmationReference = "VC"
    reply.appointments = [row]
    XCTAssertThrowsError(try AppointmentPage(reply))
    reply.appointments[0].state = .completed
    XCTAssertNoThrow(try AppointmentPage(reply))
    reply.appointments[0].confirmationReference = " "
    XCTAssertThrowsError(try AppointmentPage(reply))
  }
}
