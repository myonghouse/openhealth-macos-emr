import Foundation
import XCTest

@testable import OpenHealthEMR

final class IntegratedEMRTests: XCTestCase {
  func testCustomFields() throws {
    func fields(_ raw: String) throws -> [String:String] {
      try ServerEMRPolicy.fields(kind: .custom, action: .create,
        values: ["title":"Intake", "type":"local", "_extra":raw])
    }
    XCTAssertEqual(try fields(#"{"room":"A1"}"#)["room"], "A1")
    XCTAssertThrowsError(try fields(#"{"title":"override"}"#))
    XCTAssertThrowsError(try fields(#"{"score":1}"#))
  }

  func testServerOriginAllowsOnlyHTTPSOrLiteralLoopback() throws {
    for origin in ["https://emr.example", "https://emr.example:8443/", "http://localhost:8080",
      "http://127.0.0.1:8080", "http://[::1]:8080"] {
      XCTAssertNoThrow(try ServerEMRPolicy.endpoint(origin), origin)
    }
    for origin in ["http://emr.example", "ftp://localhost", "http://127.0.0.1.example",
      "http://192.168.1.2", "https://user:password@emr.example", "https://emr.example/path",
      "https://emr.example?token=secret", "https://emr.example#fragment", "https://emr.example:0"] {
      XCTAssertThrowsError(try ServerEMRPolicy.endpoint(origin), origin)
    }
  }

  func testRequiredCreateFieldsAndPrescriptionReview() throws {
    for kind in ServerRecordKind.allCases {
      var values = ["title": "Synthetic record", "note": "Optional note"]
      XCTAssertThrowsError(try ServerEMRPolicy.fields(kind: kind, action: .create, values: [:]))
      for key in kind.requiredFields { values[key] = key == "start" ? "2026-12-28T09:00:00Z" : (key == "value" ? "0" : "Synthetic") }
      if kind == .prescription {
        XCTAssertThrowsError(try ServerEMRPolicy.fields(kind: kind, action: .create, values: values))
        values["reviewed"] = "true"
      }
      let fields = try ServerEMRPolicy.fields(kind: kind, action: .create, values: values)
      XCTAssertEqual(fields["title"], "Synthetic record")
      for key in kind.requiredFields {
        var missing = values
        missing[key] = " \n"
        XCTAssertThrowsError(try ServerEMRPolicy.fields(kind: kind, action: .create, values: missing))
      }
      if kind == .prescription { XCTAssertEqual(fields["reviewed"], "true") }
    }
    for start in ["2026-12-28", "2026-12-28T09:00:00+09:00", "not-a-date"] {
      XCTAssertThrowsError(try ServerEMRPolicy.fields(kind: .appointment, action: .create,
        values: ["title": "Visit", "clinician": "Synthetic", "start": start]))
    }
  }

  func testReschedulePayload() throws {
    let input = ["start":"2026-12-28T09:00:00Z","clinician":"team"]
    var values = input
    values["note"] = "omit"
    XCTAssertEqual(try ServerEMRPolicy.fields(kind:.appointment, action:.reschedule, values:values), input)
    XCTAssertThrowsError(try ServerEMRPolicy.fields(kind:.appointment, action:.reschedule, values:[:]))
  }

  func testActionPayloadsNeverLeakOtherFields() throws {
    for action in ServerRecordAction.allCases where action != .create && action != .reschedule {
      let fields = try ServerEMRPolicy.fields(kind: .soap, action: action,
        values: ["note": "Synthetic action", "title": "Must not send", "dose": "Must not send"])
      XCTAssertEqual(fields, action.requiresNote ? ["note": "Synthetic action"] : [:])
      if action.requiresNote {
        XCTAssertThrowsError(try ServerEMRPolicy.fields(kind: .soap, action: action, values: ["note": " "]))
      }
    }
  }

  func testTransitionsAndStableRecordProjection() {
    let paths: [(ServerRecordKind, [ServerRecordAction])] = [
      (.appointment, [.create, .checkIn, .start, .complete]),
      (.soap, [.create, .finalize, .addendum, .addendum]),
      (.lab, [.create, .report, .acknowledge, .amend, .acknowledge]),
      (.imaging, [.create, .report, .acknowledge, .amend, .acknowledge]),
      (.referral, [.create, .complete]), (.followUp, [.create, .complete]),
      (.goal, [.create, .complete]), (.admission, [.create, .discharge]),
    ]
    for (kind, actions) in paths {
      let recordID = UUID()
      var events: [ServerEMREvent] = []
      for (index, action) in actions.enumerated() {
        if let record = ServerEMRRecord.chart(events).first {
          XCTAssertTrue(record.transitions.contains(action), "\(kind) → \(action)")
        }
        events.append(.init(version: index + 1, requestId: UUID(), recordId: recordID,
          kind: kind, action: action, fields: action == .create ? ["title": "Synthetic"] : ["note": "Update"],
          actor: "Synthetic clinician", recordedAt: "2026-12-28T09:00:00Z"))
      }
      let chart = ServerEMRRecord.chart(events.reversed())
      XCTAssertEqual(chart.map(\.id), [recordID])
      XCTAssertEqual(chart.first?.fields["title"], "Synthetic")
      XCTAssertEqual(chart.first?.action, actions.last)
    }
    let pending = ServerEMRRecord(id: UUID(), kind: .appointment, fields: [:], action: .create)
    XCTAssertFalse(pending.transitions.contains(.complete))
    let cancelled = ServerEMRRecord(id: UUID(), kind: .appointment, fields: [:], action: .cancel)
    XCTAssertTrue(cancelled.transitions.isEmpty)
    let report = ServerEMRRecord(id: UUID(), kind: .lab, fields: [:], action: .report)
    XCTAssertFalse(report.transitions.contains(.amend))
  }

  func testGatewayJSONContractAndOmittedEvents() throws {
    let empty = try JSONDecoder().decode(ServerEMRChart.self,
      from: Data(#"{"patientId":"verified-server-id","version":0}"#.utf8))
    XCTAssertEqual(empty.patientId, "verified-server-id")
    XCTAssertTrue(empty.events.isEmpty)
    let recordID = UUID()
    let requestID = UUID()
    let request = ServerEMRAppend(patientId: "verified-server-id", expectedVersion: 7,
      requestId: requestID, kind: .soap, action: .addendum, recordId: recordID, fields: ["note": "Synthetic"])
    let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
    XCTAssertEqual(Set(object.keys), ["patientId", "expectedVersion", "requestId", "kind", "action", "recordId", "fields"])
    XCTAssertEqual(object["patientId"] as? String, "verified-server-id")
    XCTAssertEqual(object["expectedVersion"] as? Int, 7)
    XCTAssertEqual(object["recordId"] as? String, recordID.uuidString)
    XCTAssertEqual(object["requestId"] as? String, requestID.uuidString)
    XCTAssertEqual(object["kind"] as? String, "SOAP")
    XCTAssertEqual(object["action"] as? String, "ADDENDUM")
  }

  @MainActor func testExplicitIdentityConfirmationAndDemoRequestGuard() async {
    let session = IntegratedEMRSession()
    let localID = UUID()
    session.server = "https://emr.example"
    session.token = "synthetic.header.signature"
    session.patientID = "server-id"
    session.reenteredID = "different-id"
    session.identityConfirmed = true
    session.confirm(localID: localID, allowed: true)
    XCTAssertNil(session.verifiedPatientID)
    session.reenteredID = "server-id"
    session.confirm(localID: localID, allowed: false)
    XCTAssertNil(session.verifiedLocalID)
    session.confirm(localID: localID, allowed: true)
    XCTAssertEqual(session.verifiedLocalID, localID)
    await session.read(localID: localID, allowed: false)
    await session.read(localID: UUID(), allowed: true)
    XCTAssertNil(session.version)
    XCTAssertNil(session.message)
    let appended = await session.append(localID: localID, allowed: false, recordID: UUID(),
      kind: .patient, action: .create, values: ["title": "Synthetic"])
    XCTAssertFalse(appended)
  }

  @MainActor func testLockClearsSessionEvenInSampleMode() {
    let workspace = EMRWorkspace(storageURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    workspace.integratedEMR.server = "https://emr.example"
    workspace.integratedEMR.token = "synthetic.header.signature"
    workspace.integratedEMR.patientID = "server-id"
    workspace.integratedEMR.reenteredID = "server-id"
    workspace.integratedEMR.identityConfirmed = true
    workspace.integratedEMR.confirm(localID: UUID(), allowed: true)
    workspace.sheet = .integratedEMR(UUID())
    workspace.lock()
    XCTAssertTrue(workspace.integratedEMR.token.isEmpty)
    XCTAssertTrue(workspace.integratedEMR.server.isEmpty)
    XCTAssertTrue(workspace.integratedEMR.patientID.isEmpty)
    XCTAssertNil(workspace.integratedEMR.verifiedPatientID)
    XCTAssertNil(workspace.integratedEMR.verifiedLocalID)
    XCTAssertNil(workspace.integratedEMR.version)
    XCTAssertTrue(workspace.integratedEMR.events.isEmpty)
    XCTAssertNil(workspace.sheet)
  }

  @MainActor func testConflictRequiresManualRefreshAndStableRecordID() async throws {
    let gateway = try StubEMRGateway()
    let session = IntegratedEMRSession(transportFactory: { gateway })
    let localID = UUID()
    session.server = "https://emr.example"
    session.token = "synthetic.header.signature"
    session.patientID = "server-id"
    session.reenteredID = "server-id"
    session.identityConfirmed = true
    session.confirm(localID: localID, allowed: true)
    await session.read(localID: localID, allowed: true)
    XCTAssertEqual(session.version, 0)
    let recordID = UUID()
    gateway.failure = .conflict
    let failed = await session.append(localID: localID, allowed: true, recordID: recordID,
      kind: .appointment, action: .create, values: [
        "title": "Synthetic visit", "start": "2026-12-28T09:00:00Z", "clinician": "Synthetic",
      ])
    XCTAssertFalse(failed)
    XCTAssertTrue(session.needsRefresh)
    XCTAssertEqual(gateway.paths, ["read", "append"])
    let blocked = await session.append(localID: localID, allowed: true, recordID: recordID,
      kind: .patient, action: .create, values: ["title": "Synthetic"])
    XCTAssertFalse(blocked)
    XCTAssertEqual(gateway.paths, ["read", "append"])
    gateway.failure = nil
    await session.read(localID: localID, allowed: true)
    XCTAssertFalse(session.needsRefresh)
    XCTAssertEqual(gateway.paths, ["read", "append", "read"])
    gateway.reply = try JSONDecoder().decode(ServerEMRChart.self, from: Data("""
      {"patientId":"server-id","version":1,"events":[{
        "version":1,"requestId":"\(UUID().uuidString)","recordId":"\(recordID.uuidString)",
        "kind":"APPOINTMENT","action":"CREATE","fields":{"title":"Synthetic visit"},
        "actor":"Synthetic","recordedAt":"2026-12-28T09:00:00Z"}]}
      """.utf8))
    let success = await session.append(localID: localID, allowed: true, recordID: recordID,
      kind: .appointment, action: .create, values: [
        "title": "Synthetic visit", "start": "2026-12-28T09:00:00Z", "clinician": "Synthetic",
      ])
    XCTAssertTrue(success)
    gateway.reply = try JSONDecoder().decode(ServerEMRChart.self, from: Data("""
      {"patientId":"server-id","version":2,"events":[{
        "version":2,"requestId":"\(UUID().uuidString)","recordId":"\(recordID.uuidString)",
        "kind":"APPOINTMENT","action":"CHECK_IN","fields":{},
        "actor":"Synthetic","recordedAt":"2026-12-28T09:01:00Z"}]}
      """.utf8))
    let checkedIn = await session.append(localID: localID, allowed: true, recordID: recordID,
      kind: .appointment, action: .checkIn, values: ["note": "must not send"])
    XCTAssertTrue(checkedIn)
    let payload = try XCTUnwrap(
      JSONSerialization.jsonObject(with: XCTUnwrap(gateway.bodies.last)) as? [String: Any])
    XCTAssertEqual(payload["recordId"] as? String, recordID.uuidString)
    XCTAssertEqual(payload["expectedVersion"] as? Int, 1)
    XCTAssertEqual(payload["fields"] as? [String: String], [:])
    XCTAssertEqual(session.records.first?.fields["title"], "Synthetic visit")
    XCTAssertEqual(session.records.first?.action, .checkIn)
    XCTAssertEqual(session.events.count, 2)
  }

  @MainActor func testGenericFailureAndLateReplyAfterClear() async throws {
    let gateway = try StubEMRGateway()
    let session = IntegratedEMRSession(transportFactory: { gateway })
    let localID = UUID()
    session.server = "https://emr.example"
    session.token = "synthetic.header.signature"
    session.patientID = "server-id"
    session.reenteredID = "server-id"
    session.identityConfirmed = true
    session.confirm(localID: localID, allowed: true)
    gateway.failure = .failed
    await session.read(localID: localID, allowed: true)
    XCTAssertTrue(session.needsRefresh)
    XCTAssertFalse(session.message?.contains("signature") ?? true)
    gateway.failure = nil
    gateway.beforeReply = { session.clear() }
    await session.read(localID: localID, allowed: true)
    XCTAssertTrue(gateway.cancelled)
    XCTAssertNil(session.version)
    XCTAssertTrue(session.events.isEmpty)
    XCTAssertTrue(session.token.isEmpty)
    XCTAssertFalse(session.busy)
  }

  func testRedirectDelegateRefusesRedirect() throws {
    let origin = try XCTUnwrap(URL(string: "https://emr.example"))
    let target = try XCTUnwrap(URL(string: "https://other.example"))
    let response = try XCTUnwrap(HTTPURLResponse(url: origin, statusCode: 302, httpVersion: nil,
      headerFields: ["Location": target.absoluteString]))
    let configuration = URLSessionConfiguration.ephemeral
    let urlSession = URLSession(configuration: configuration)
    defer { urlSession.invalidateAndCancel() }
    let task = urlSession.dataTask(with: origin)
    var called = false
    ServerEMRNoRedirect().urlSession(urlSession, task: task, willPerformHTTPRedirection: response,
      newRequest: URLRequest(url: target)) { request in
      called = true
      XCTAssertNil(request)
    }
    XCTAssertTrue(called)
  }
}

@MainActor private final class StubEMRGateway: ServerEMRGateway {
  var paths: [String] = []
  var bodies: [Data] = []
  var failure: ServerEMRError?
  var beforeReply: (() -> Void)?
  var cancelled = false
  var reply: ServerEMRChart
  init() throws {
    // A known-valid synthetic gateway response; no URLSession or network is used.
    reply = try JSONDecoder().decode(ServerEMRChart.self,
      from: Data(#"{"patientId":"server-id","version":0}"#.utf8))
  }
  func cancel() { cancelled = true }
  func deskPost(_ path: String, body: Data, endpoint: URL, token: String) async throws -> DeskReply {
    throw ServerEMRError.failed
  }
  func post(_ path: String, body: Data, endpoint: URL, token: String) async throws -> ServerEMRChart {
    paths.append(path)
    bodies.append(body)
    if let failure { throw failure }
    let callback = beforeReply
    beforeReply = nil
    callback?()
    return reply
  }
}
