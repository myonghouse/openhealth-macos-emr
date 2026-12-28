import XCTest
@testable import OpenHealthEMR

final class ReportHistoryTests: XCTestCase {
  private func report(_ version: UInt32) -> OHReport {
    var r = OHReport()
    r.reportID = "pdf"
    r.patientID = "fixture"
    r.version = version
    r.status = .draft
    r.input.studyUid = "1.2.3"
    r.input.impression = "summary\(version)"
    r.input.attachmentRefs = ["att\(version)"]
    return r
  }

  func testHistoryScopeAndReplacement() throws {
    let saved = report(3)
    var list = OHReportList()
    list.patientID = saved.patientID
    list.studyUid = saved.input.studyUid
    list.reports = [report(1), saved, report(2)]
    XCTAssertEqual(try ReportPDF.priorReports(list, current: saved).map(\.version), [2, 1])
    func reject(_ change: (inout OHReportList) -> Void) {
      var other = list
      change(&other)
      XCTAssertThrowsError(try ReportPDF.priorReports(other, current: saved))
    }
    reject { $0.reports[0].patientID = "another" }
    reject { $0.reports[0].input.studyUid = "1.2.4" }
    reject { $0.reports[0].reportID = "another" }
    reject { $0.reports[0].version = 2 }
    reject { $0.reports[0].version = 4 }
    reject { $0.reports[0].input.attachmentRefs = ["ref", "ref"] }
    reject { $0.reports[1].input.impression = "changed" }
    reject { $0.reports.remove(at: 1) }
    var change = OHReportChange()
    change.newPdf = Data("%PDF-1.7".utf8)
    change.revision.requestID = "request"
    var reply = report(4)
    reply.pdfRequestID = change.revision.requestID
    XCTAssertTrue(ReportPDF.accepted(reply, for: change, previous: ["att3"]))
    reply.input.attachmentRefs = ["att3"]
    XCTAssertFalse(ReportPDF.accepted(reply, for: change, previous: ["att3"]))
  }

  func testHistoryLoopback() async throws {
    guard let raw = ProcessInfo.processInfo.environment["OH_FOLLOWUP_PORT"], let port = UInt16(raw)
    else { throw XCTSkip("Opt-in web fixture required") }
    let client = ClinicRPC(origin: URL(string: "http://127.0.0.1:\(port)")!, token: "synthetic")
    let saved = report(2)
    var q = OHReportQuery()
    q.patientID = saved.patientID
    q.reportID = saved.reportID
    q.studyUid = saved.input.studyUid
    q.expectedVersion = saved.version
    let list = try await client.readHistory(q)
    let prior = try XCTUnwrap(ReportPDF.priorReports(list, current: saved).first)
    let delta = ReportPDF.changes(from: prior, to: saved)
    XCTAssertEqual([delta.kept, delta.added, delta.removed], [0, 1, 1])
    for row in [prior, saved] {
      let data = try await ReportPDF.read(client, patient: q.patientID, study: q.studyUid,
        report: row, ref: try XCTUnwrap(row.input.attachmentRefs.first))
      XCTAssertEqual(data, Data("%PDF-1.7\n\(row.version)\n%%EOF".utf8))
    }
  }
}
