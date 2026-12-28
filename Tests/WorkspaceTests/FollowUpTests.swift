import ChartKit
import XCTest

@testable import OpenHealthEMR

final class FollowUpTests: XCTestCase {
  private func sample() -> OHFollowUpList {
    var list = OHFollowUpList()
    list.patientID = "p"
    list.clinicDate = "2026-12-28"
    var s = OHFollowUpSource()
    s.patientID = "p"
    s.kind = .screening
    s.recordID = "screening"
    s.version = 2
    list.sources = [s]
    return list
  }
  func testDatesAndOwnership() throws {
    var list = sample()
    try FollowUpRules.validate(list, patient: "p")
    XCTAssertTrue(FollowUpRules.date("2024-02-29"))
    XCTAssertFalse(FollowUpRules.date("2026-02-29"))
    XCTAssertFalse(FollowUpRules.date("2026-13-01"))
    XCTAssertThrowsError(try FollowUpRules.validate(list, patient: "other"))
    list.sources.append(list.sources[0])
    XCTAssertThrowsError(try FollowUpRules.validate(list, patient: "p"))
    list.sources[0].patientID = "other"
    list.sources.removeLast()
    XCTAssertThrowsError(try FollowUpRules.validate(list, patient: "p"))
  }
  func testFollowUpLifecycle() throws {
    var list = sample()
    var draft = FollowUpDraft(
      source: list.sources[0], action: .schedule, assignee: "team", due: "2026-12-28")
    let create = try XCTUnwrap(draft.command(list))
    var r = OHFollowUpTask()
    r.patientID = "p"
    r.source = list.sources[0]
    r.assignee = "team"
    r.dueDate = draft.due
    r.taskID = "t1"
    r.version = 1
    r.state = .open
    list = try FollowUpRules.apply(r, command: create, to: list)
    XCTAssertThrowsError(try FollowUpRules.apply(r, command: create, to: list))
    draft.task = r
    draft.action = .reschedule
    XCTAssertNil(draft.command(list))
    draft.reason = "test"
    draft.due = "2026-12-29"
    let change = try XCTUnwrap(draft.command(list))
    r.version = 2
    r.dueDate = draft.due
    XCTAssertThrowsError(try FollowUpRules.apply(r, command: change, to: list))
    r.reason = change.revision.reason
    r.visitID = "already-closed"
    XCTAssertFalse(FollowUpRules.valid(r, for: "p"))
    r.visitID = ""
    list = try FollowUpRules.apply(r, command: change, to: list)
    XCTAssertNil(draft.command(list))
    draft.task = r
    draft.action = .cancel
    draft.reason = "  "
    XCTAssertNil(draft.command(list))
    draft.action = .complete
    XCTAssertNil(draft.command(list))
    draft.visit = "v1"
    XCTAssertNil(draft.command(list))
    var visit = OHFollowUpVisit()
    visit.patientID = "p"
    visit.visitID = "v1"
    visit.visitDate = "2026-12-28"
    list.tasks[0].eligibleVisits = [visit, visit]
    XCTAssertThrowsError(try FollowUpRules.validate(list, patient: "p"))
    list.tasks[0].eligibleVisits = [visit]
    list.tasks[0].eligibleVisits[0].patientID = "other"
    XCTAssertNil(draft.command(list))
    XCTAssertThrowsError(try FollowUpRules.validate(list, patient: "p"))
    list.tasks[0].eligibleVisits = [visit]
    let complete = try XCTUnwrap(draft.command(list))
    list.tasks[0].eligibleVisits = []
    XCTAssertNil(draft.command(list))
    list.tasks[0].eligibleVisits = [visit]
    r.version = 3
    r.state = .completed
    r.visitID = "other"
    XCTAssertThrowsError(try FollowUpRules.apply(r, command: complete, to: list))
    r.visitID = "v1"
    list = try FollowUpRules.apply(r, command: complete, to: list)
    XCTAssertNil(draft.command(list))
  }
  func testStaleRevisions() {
    var p = OHBodyPanel()
    p.patientID = "p"
    p.panelID = "m"
    p.version = 1
    var changed = p
    changed.version = 2
    XCTAssertFalse(ClinicCollections.current(p, in: [changed]))
    changed = p
    changed.voided = true
    XCTAssertFalse(ClinicCollections.current(p, in: [changed]))
    XCTAssertFalse(ClinicCollections.unique([p, p], \.panelID))
    var r = OHReport()
    r.patientID = "p"
    r.reportID = "r"
    r.version = 1
    var newer = r
    newer.acknowledgedAt = "2026-12-28T00:00:00Z"
    XCTAssertFalse(ClinicCollections.current(r, in: [newer]))
  }
  func testMeasurementMidnightAndTies() throws {
    let zone = try XCTUnwrap(TimeZone(identifier: "Asia/Seoul"))
    let instant = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-28T15:00:00Z"))
    let before = MeasurementTime.string(instant.addingTimeInterval(-60), zone: zone)
    let midnight = MeasurementTime.string(instant, zone: zone)
    XCTAssertEqual(before, "2026-12-28T23:59:00+09:00")
    XCTAssertEqual(midnight, "2026-12-29T00:00:00+09:00")
    func panel(_ id: String, _ time: String) -> OHBodyPanel {
      var p = OHBodyPanel()
      p.panelID = id
      p.input.measuredAt = time
      var v = OHBodyValue()
      v.metric = .weight
      v.decimalValue = "65"
      v.unit = "kg"
      p.input.values = [v]
      return p
    }
    let panels = [panel("b", "2026-12-28T15:00:00Z"), panel("a", midnight), panel("c", before)]
    for input in [panels, Array(panels.reversed())] {
      let rows = BodyTrendPoint.points(input, key: 10)
      XCTAssertEqual(rows.map(\.id), ["c", "a", "b"])
      guard rows.count == 3 else { return }
      XCTAssertEqual(rows[1].measuredAt, midnight)
      XCTAssertNil(rows[2].delta(from: rows[1]))
    }
  }
  func testTrendIndexAndSegments() {
    let points = (0..<500).map { n -> OHBodyPanel in
      var p = OHBodyPanel()
      p.panelID = String(n)
      p.input.measuredAt = String(format: "2026-12-28T%02d:%02d:00Z", n / 60, n % 60)
      p.input.deviceID = n < 250 ? "a" : "b"
      var v = OHBodyValue()
      v.metric = .weight
      v.decimalValue = "65"
      v.unit = "kg"
      p.input.values = [v]
      return p
    }
    let snap = BodyHistorySnapshot(points.reversed())
    let all = snap.series[10] ?? []
    XCTAssertEqual(all.count, 500)
    XCTAssertEqual(all.first?.id, "0")
    XCTAssertEqual(
      BodyTrends.segments(all), Array(repeating: 0, count: 250) + Array(repeating: 1, count: 250))
  }
}

extension FollowUpTests {
  func testWebContractLoopback() async throws {
    guard let raw = ProcessInfo.processInfo.environment["OH_FOLLOWUP_PORT"], let port = UInt16(raw)
    else { throw XCTSkip("Opt-in web protocol fixture required") }
    let c = ClinicRPC(origin: URL(string: "http://127.0.0.1:\(port)")!, token: "synthetic")
    var q = OHPatientQuery()
    q.patientID = "fixture"
    let list = try await c.listFollowUps(q)
    try FollowUpRules.validate(list, patient: q.patientID)
    let source = try XCTUnwrap(list.sources.first)
    XCTAssertEqual(source.title, "검진")
    let query = try OHScreeningResult.query(patient: q.patientID, source: source)
    let result = try await c.readScreeningResult(query)
    try result.validate(for: query)
    XCTAssertEqual(result.bodyCitations.first?.cited.input.values.first?.decimalValue, "61")
    XCTAssertEqual(result.bodyCitations.first?.latest.input.values.first?.decimalValue, "62")
    XCTAssertEqual(result.reports.first?.report.input.impression, "CT result")
    XCTAssertEqual(result.reports.first?.report.addenda.first?.text, "Review note")
    XCTAssertTrue(result.linkedTasks(list).isEmpty)
    let draft = FollowUpDraft(source: source, action: .schedule, assignee: "진료실", due: "2027-01-02")
    var cmd = try XCTUnwrap(draft.command(list))
    cmd.revision.requestID = UUID().uuidString
    let r = try await c.changeFollowUp(cmd)
    let updated = try FollowUpRules.apply(r, command: cmd, to: list)
    XCTAssertEqual(updated.tasks.first?.assignee, "진료실")
    var finish = draft
    finish.task = r
    finish.action = .complete
    finish.visit = try XCTUnwrap(r.eligibleVisits.first?.visitID)
    var complete = try XCTUnwrap(finish.command(updated))
    complete.revision.requestID = UUID().uuidString
    let reply = try await c.changeFollowUp(complete)
    let closed = try FollowUpRules.apply(reply, command: complete, to: updated)
    XCTAssertEqual(closed.tasks.first?.visitID, "V1")
    XCTAssertEqual(result.linkedTasks(closed).first?.visitID, "V1")
    XCTAssertEqual(closed.tasks.first?.state, .completed)
    cmd.source.version = 6
    do {
      _ = try await c.changeFollowUp(cmd)
      XCTFail("Old source must conflict")
    } catch ClinicRPC.Failure.conflict {}
  }
}

extension FollowUpTests {
  func testReleasedRecordsUseEmptySelfQuery() async throws {
    guard let raw = ProcessInfo.processInfo.environment["OH_FOLLOWUP_PORT"], let port = UInt16(raw)
    else { throw XCTSkip("Opt-in web protocol fixture required") }
    let client = ClinicRPC(origin: URL(string: "http://127.0.0.1:\(port)")!, token: "synthetic")
    var reply = try await client.readMyRecords(OHMyRecordsQuery())
    let result = try ReleasedRecords(reply)
    XCTAssertEqual(result.history.series[10]?.first?.value, 62.5)
    XCTAssertEqual(result.reports.first?.summary, "공개 요약")
    reply.reports[0].patientID = "staff-selected"
    XCTAssertThrowsError(try ReleasedRecords(reply))
    reply.reports = []
    reply.measurements.append(reply.measurements[0])
    XCTAssertThrowsError(try ReleasedRecords(reply))
  }
}

extension FollowUpTests {
  func testReadingsSplitAtMissingValuesAndEqualInstants() {
    let readings = [Entry(.measurement, "a", date: Date(timeIntervalSince1970: 10), value: 1),
      Entry(.measurement, "b", date: Date(timeIntervalSince1970: 10), value: 2),
      Entry(.measurement, "missing", date: Date(timeIntervalSince1970: 11)),
      Entry(.measurement, "c", date: Date(timeIntervalSince1970: 12), value: 0)]
    let points = TrendChart.points(readings)
    XCTAssertEqual(points.map(\.value), [1, 2, 0])
    XCTAssertEqual(points.map(\.segment), [0, 1, 2])
  }
}

extension FollowUpTests {
  func testScreeningScopeAndReportVersion() throws {
    var list = sample()
    let source = list.sources[0]
    let q = try OHScreeningResult.query(patient: "p", source: source)
    XCTAssertThrowsError(try OHScreeningResult.query(patient: "other", source: source))
    var row = OHScreeningResult()
    row.identity = q
    row.summary = "summary"
    row.screeningDate = "2026-12-27"
    var link = OHScreeningReport()
    link.study.patientID = "p"
    link.study.studyUid = "1.2.3"
    link.report.patientID = "p"
    link.report.reportID = "r1"
    link.report.version = 5
    link.report.contentVersion = 3
    link.report.input.studyUid = "1.2.3"
    link.report.input.impression = "result"
    link.report.status = .final
    link.report.signedBy = "reader"
    link.report.signedAt = "2026-12-27T09:00:00Z"
    row.reports = [link]
    try row.validate(for: q)
    var task = OHFollowUpTask()
    task.patientID = "p"
    task.source = source
    list.tasks = [task]
    task.source.version = 1
    list.tasks.append(task)
    task.source.kind = .imagingReport
    task.source.recordID = "r1"
    task.source.version = 3
    list.tasks.append(task)
    task.source.version = 5
    list.tasks.append(task)
    XCTAssertEqual(row.linkedTasks(list).map { $0.source.version }, [2, 3])
    row.identity.version = 3
    XCTAssertThrowsError(try row.validate(for: q))
    row.identity = q
    row.reports.append(link)
    XCTAssertThrowsError(try row.validate(for: q))
    row.reports = [link]
    row.reports[0].report.status = .draft
    XCTAssertThrowsError(try row.validate(for: q))
    row.reports = [link]
    row.reports[0].report.patientID = "other"
    XCTAssertThrowsError(try row.validate(for: q))
    row.reports = [link]
    row.reports[0].study.studyUid = "wrong"
    XCTAssertThrowsError(try row.validate(for: q))
  }
}

extension FollowUpTests {
  func testCitedVersionIsolation() throws {
    let q = try OHScreeningResult.query(patient: "p", source: sample().sources[0])
    var result = OHScreeningResult()
    result.identity = q
    result.summary = "review"
    result.screeningDate = "2026-12-27"
    var panel = OHBodyPanel()
    panel.patientID = q.patientID
    panel.panelID = "body"
    panel.version = 2
    panel.input.screeningID = q.screeningID
    panel.input.deviceID = "scale"
    panel.input.measuredAt = "2026-12-27T07:00:00Z"
    panel.input.values = [PanelRules.template[0]]
    panel.input.values[0].decimalValue = "61"
    var citation = OHBodyCitation()
    citation.cited = panel
    citation.latest = panel
    citation.latest.version = 3
    citation.latest.input.values[0].decimalValue = "62"
    result.bodyCitations = [citation]
    try result.validate(for: q)
    func reject(_ change: (inout OHBodyCitation) -> Void) {
      var invalid = result
      change(&invalid.bodyCitations[0])
      XCTAssertThrowsError(try invalid.validate(for: q))
    }
    reject { $0.latest.patientID = "other" }
    reject { $0.latest.panelID = "other" }
    reject { $0.latest.version = 1 }
    reject { $0.latest.version = 2 }
    reject { $0.latest.input.deviceID = "other" }
    reject { $0.cited.input.screeningID = "other" }
    reject { $0.cited.voided = true }
    result.bodyCitations[0].latest.voided = true
    try result.validate(for: q)
    XCTAssertEqual(result.bodyCitations[0].cited.input.values[0].decimalValue, "61")
    result.bodyCitations.append(citation)
    XCTAssertThrowsError(try result.validate(for: q))
  }
}
