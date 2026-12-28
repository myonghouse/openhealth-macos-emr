import XCTest
@testable import OpenHealthEMR

final class ReportAddendaTests: XCTestCase {
  private func signed(_ v: UInt32, _ entries: [UInt32] = []) -> OHReport {
    var r = OHReport()
    r.patientID = "fixture"
    r.reportID = "r1"
    r.status = entries.isEmpty ? .final : .amended
    r.version = v
    r.contentVersion = v
    r.input.studyUid = "1.2.3"
    r.input.impression = "summary"
    r.input.findings = [.with { $0.text = "finding" }]
    r.signedBy = "reader"
    r.signedAt = "2026-12-28T00:00:00Z"
    r.addenda = entries.map { version in
      OHReportAddendum.with {
        $0.version = version
        $0.text = "extra"
        $0.signedBy = r.signedBy
        $0.signedAt = r.signedAt
      }
    }
    return r
  }

  func testPreservesPrefixAndReopensReceipt() {
    var original = signed(1)
    var correction = signed(2)
    correction.status = .amended
    XCTAssertTrue(ReportOperation.amend.acceptsChange(correction, for: original))
    original.acknowledgedBy = "referrer"
    original.acknowledgedAt = "now"
    original.acknowledgedVersion = 1
    XCTAssertTrue(ReportOperation.amend.acceptsChange(correction, for: original))
    let first = signed(3, [3])
    var second = signed(4, [3, 4])
    XCTAssertTrue(ReportOperation.append.acceptsChange(first, for: correction, text: "extra"))
    XCTAssertTrue(ReportOperation.append.acceptsChange(second, for: first, text: "extra"))
    var late = second
    late.version = 5
    late.acknowledgedBy = "referrer"
    late.acknowledgedAt = "now"
    late.acknowledgedVersion = 3
    XCTAssertFalse(late.currentReceipt)
    XCTAssertFalse(ReportOperation.acknowledge.acceptsChange(late, for: second))
    second.addenda[0].text = "different"
    XCTAssertFalse(ReportOperation.append.acceptsChange(second, for: first, text: "extra"))
  }

  func testAddendumRoundTrip() async throws {
    guard let raw = ProcessInfo.processInfo.environment["OH_FOLLOWUP_PORT"], let port = UInt16(raw)
    else { throw XCTSkip("Opt-in gRPC-Web fixture required") }
    let client = ClinicRPC(origin: URL(string: "http://127.0.0.1:\(port)")!, token: "synthetic")
    let saved = signed(3)
    var cmd = OHReportChange()
    cmd.revision.patientID = saved.patientID
    cmd.revision.requestID = UUID().uuidString
    cmd.revision.expectedVersion = saved.version
    cmd.reportID = saved.reportID
    cmd.addendumText = "extra"
    let added = try await client.appendAddendum(cmd)
    XCTAssertTrue(ReportOperation.append.acceptsChange(added, for: saved, text: cmd.addendumText))
    cmd.addendumText = ""
    cmd.revision.expectedVersion = added.version
    cmd.revision.requestID = UUID().uuidString
    cmd.acknowledgeVersion = saved.version
    do {
      _ = try await client.acknowledge(cmd)
      XCTFail("Old receipt must conflict")
    } catch ClinicRPC.Failure.conflict {}
    cmd.revision.requestID = UUID().uuidString
    cmd.acknowledgeVersion = added.contentVersion
    let accepted = try await client.acknowledge(cmd)
    XCTAssertTrue(ReportOperation.acknowledge.acceptsChange(accepted, for: added))
    cmd.revision.requestID = UUID().uuidString
    cmd.revision.expectedVersion = accepted.version
    cmd.acknowledgeVersion = 0
    cmd.notification.contentVersion = accepted.contentVersion
    cmd.notification.requestID = cmd.revision.requestID
    cmd.notification.recipient = "referrer"
    cmd.notification.channel = "phone"
    cmd.notification.sentAt = "2026-12-28T02:00:00Z"
    let logged = try await client.recordNotification(cmd)
    XCTAssertTrue(ReportOperation.notify.acceptsChange(logged, for: accepted, sent: cmd.notification))
    XCTAssertTrue(logged.hasCurrentNotification)
    XCTAssertTrue(logged.currentReceipt)
  }

  func testContactDoesNotTransferToNewContent() {
    let old = OHNotification.with {
      $0.requestID = "old"
      $0.contentVersion = 2
      $0.recipient = "reader"
      $0.channel = "phone"
      $0.sentAt = "2026-12-28T02:00:00Z"
    }
    var saved = signed(3, [3])
    saved.notifications = [old]
    XCTAssertFalse(saved.hasCurrentNotification)
    var sent = old
    sent.requestID = "new"
    sent.contentVersion = 3
    var reply = saved
    reply.version = 4
    reply.notifications.append(sent)
    func accepts(_ r: OHReport) -> Bool {
      ReportOperation.notify.acceptsChange(r, for: saved, sent: sent)
    }
    XCTAssertTrue(accepts(reply))
    reply.acknowledgedBy = "unexpected"
    XCTAssertFalse(accepts(reply))
    reply.acknowledgedBy = ""
    reply.notifications = [sent]
    XCTAssertFalse(accepts(reply))
    reply.notifications = [old, sent, sent]
    XCTAssertFalse(accepts(reply))
    reply.notifications = [old, sent]
    reply.notifications[1].recipient = "other"
    XCTAssertFalse(accepts(reply))
  }
}

extension ReportAddendaTests {
  func testReviewCannotAcknowledgeDraftOrUnsignedReport() {
    var r = signed(4)
    r.acknowledgedVersion = 4
    r.acknowledgedBy = "recipient"
    r.acknowledgedAt = "time"
    XCTAssertTrue(r.currentReceipt)
    for state: OHReport.Status in [.draft, .preliminary, .enteredInError] {
      r.status = state
      XCTAssertFalse(r.currentReceipt)
    }
    r.status = .final
    r.signedBy = ""
    XCTAssertFalse(r.currentReceipt)
  }

  func testROIReviewLoopback() async throws {
    guard let raw = ProcessInfo.processInfo.environment["OH_FOLLOWUP_PORT"], let port = UInt16(raw)
    else { throw XCTSkip("Opt-in web fixture required") }
    let client = ClinicRPC(origin: URL(string: "http://127.0.0.1:\(port)")!, token: "synthetic")
    let (detail, page) = try await client.readImaging("fixture", study: "1.2.3")
    XCTAssertEqual(detail.annotations.first?.roiReview, .complete)
    let row = try XCTUnwrap(page.rows.first)
    XCTAssertEqual(row.status, .draft)
    XCTAssertTrue(row.signedBy.isEmpty)
    XCTAssertFalse(row.currentReceipt)
    XCTAssertFalse(ReportPublication.final.allowed(row, in: page.rows, dirty: false))
  }
}
