import XCTest
@testable import OpenHealthEMR

final class ReportPublicationTests: XCTestCase {
  private func draft() -> OHReport {
    var r = OHReport()
    r.patientID = "fixture"
    r.reportID = "r1"
    r.version = 1
    r.status = .draft
    r.input.studyUid = "1.2.3"
    r.input.impression = "summary"
    var finding = OHFinding()
    finding.text = "finding"
    r.input.findings = [finding]
    r.canPublishPreliminary = true
    return r
  }

  func testCurrentRevisionAndAuthority() {
    let r = draft()
    let issue = ReportPublication.final
    XCTAssertFalse(issue.allowed(r, in: [r], dirty: false))
    var current = r
    current.canIssue = true
    XCTAssertTrue(issue.allowed(r, in: [current], dirty: false))
    XCTAssertFalse(issue.allowed(r, in: [current], dirty: true))
    current.version = 2
    XCTAssertFalse(issue.allowed(r, in: [current], dirty: false))
    current.input.impression = " "
    XCTAssertFalse(issue.allowed(current, in: [current], dirty: false))
    current.input.impression = "ok"
    current.input.findings = []
    XCTAssertFalse(issue.allowed(current, in: [current], dirty: false))
  }

  func testPublicationRoundTripAndConflict() async throws {
    guard let raw = ProcessInfo.processInfo.environment["OH_FOLLOWUP_PORT"], let port = UInt16(raw)
    else { throw XCTSkip("Opt-in gRPC-Web fixture required") }
    let client = ClinicRPC(origin: URL(string: "http://127.0.0.1:\(port)")!, token: "synthetic")
    let saved = draft()
    XCTAssertTrue(ReportPublication.preliminary.allowed(saved, in: [saved], dirty: false))
    var cmd = OHReportChange()
    cmd.revision.patientID = saved.patientID
    cmd.revision.requestID = UUID().uuidString
    cmd.revision.expectedVersion = saved.version
    cmd.reportID = saved.reportID
    let preliminary = try await client.publishPreliminary(cmd)
    XCTAssertTrue(ReportPublication.preliminary.accepts(preliminary, for: saved))
    let issue = ReportPublication.final
    XCTAssertTrue(issue.allowed(preliminary, in: [preliminary], dirty: false))
    cmd.revision.requestID = UUID().uuidString
    do {
      _ = try await client.issue(cmd)
      XCTFail("Stale draft must conflict")
    } catch ClinicRPC.Failure.conflict {}
    cmd.revision.expectedVersion = preliminary.version
    cmd.revision.requestID = UUID().uuidString
    var signed = try await client.issue(cmd)
    XCTAssertTrue(issue.accepts(signed, for: preliminary))
    signed.signedBy = ""
    XCTAssertFalse(issue.accepts(signed, for: preliminary))
    signed.signedBy = "reader"
    signed.input.impression = "changed"
    XCTAssertFalse(issue.accepts(signed, for: preliminary))
  }
}
