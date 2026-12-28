import Foundation
import XCTest

@testable import OpenHealthEMR

final class ClinicDeskTests: XCTestCase {
  private let visitID = UUID()
  private func visit(stage: String, balance: Int32 = 0, benefit: Int32 = 0,
    claim: String = "NONE") -> DeskVisit {
    DeskVisit(visitId: visitID, serviceDate: "2026-12-28", stage: stage,
      insurance: "UNSET", claim: claim, gross: 100, patientDue: 100,
      benefit: benefit, nonCovered: 0, paid: 100 - balance, balance: balance, receiptId: nil)
  }
  func testReceiptExcludesClinicalNotesVoidsAndLaterChanges() {
    func entry(_ n: Int, _ kind: String, _ fields: [String:String]) -> DeskEvent {
      DeskEvent(requestId: UUID(), visitId: visitID, version: n, operation: kind,
        fields: fields, actor: "staff", recordedAt: "2026-12-28T00:00:00Z")
    }
    let first = entry(1, "CHARGE", ["label":"voided"])
    let receipt = entry(5, "RECEIPT", [:])
    let events = [first,entry(2,"VOID",["targetId":first.id.uuidString.lowercased()]),
      entry(3,"CHARGE",["label":"retained"]),entry(4,"REVIEW",["diagnosis":"private"]),
      receipt,entry(6,"CHARGE",["label":"later"])]
    let lines = DeskPolicy.receiptLines(events, visitID: visitID, receipt: receipt.id)
    XCTAssertEqual(lines.count, 1)
    XCTAssertTrue(lines.first?.contains("retained") == true)
    XCTAssertTrue(DeskPolicy.receiptLines(events, visitID: UUID(), receipt: receipt.id).isEmpty)
  }

  func testStagesAndCheckoutGates() {
    XCTAssertTrue(DeskPolicy.allows("OPEN", visit: nil))
    XCTAssertTrue(DeskPolicy.allows("CANCEL", visit: visit(stage: "WAITING")))
    XCTAssertFalse(DeskPolicy.allows("CANCEL", visit: visit(stage: "IN_VISIT")))
    XCTAssertTrue(DeskPolicy.allows("CHARGE", visit: visit(stage: "IN_VISIT")))
    XCTAssertFalse(DeskPolicy.allows("PAYMENT", visit: visit(stage: "IN_VISIT")))
    XCTAssertFalse(DeskPolicy.allows("CLOSE", visit: visit(stage: "CHECKOUT", balance: 1)))
    XCTAssertFalse(DeskPolicy.allows("RECEIPT", visit: visit(stage: "CHECKOUT", balance: 1)))
    XCTAssertFalse(DeskPolicy.allows("CLOSE", visit: visit(stage: "CHECKOUT", benefit: 10)))
    XCTAssertTrue(DeskPolicy.allows("CLOSE", visit: visit(stage: "CHECKOUT", benefit: 10, claim: "PREPARED_LOCAL")))
    XCTAssertTrue(DeskPolicy.allows("REOPEN", visit: visit(stage: "CLOSED")))
    XCTAssertFalse(DeskPolicy.allows("CHARGE", visit: visit(stage: "CLOSED")))
  }
  func testIntegerLineTotalsAndOverflow() throws {
    var fields = ["code": "synthetic", "label": "Synthetic", "quantity": "2",
      "unitPrice": "100", "benefit": "100", "nonCovered": "50"]
    XCTAssertEqual(try DeskPolicy.fields("CHARGE", values: fields, events: [], visitID: visitID), fields)
    for (key, value) in [("quantity", "0"), ("quantity", "2147483647"),
      ("unitPrice", "1.5"), ("benefit", "201"), ("nonCovered", "-1")] {
      var invalid = fields; invalid[key] = value
      XCTAssertThrowsError(try DeskPolicy.fields("CHARGE", values: invalid, events: [], visitID: visitID))
    }
    fields["unitPrice"] = "2147483648"
    XCTAssertThrowsError(try DeskPolicy.fields("CHARGE", values: fields, events: [], visitID: visitID))
  }
  func testOpenDateAndRequiredReasons() throws {
    let fields = ["serviceDate": "2026-12-28", "department": "Synthetic", "clinician": "Synthetic"]
    XCTAssertEqual(try DeskPolicy.fields("OPEN", values: fields, events: [], visitID: visitID), fields)
    for date in ["2026-02-30", "2026-1-1", "not-a-date"] {
      var invalid = fields; invalid["serviceDate"] = date
      XCTAssertThrowsError(try DeskPolicy.fields("OPEN", values: invalid, events: [], visitID: visitID))
    }
    for operation in ["CANCEL", "REOPEN", "RETURN"] {
      XCTAssertThrowsError(try DeskPolicy.fields(operation, values: [:], events: [], visitID: visitID))
    }
    XCTAssertEqual(try DeskPolicy.fields("RECEIPT", values: ["ignored": "value"], events: [], visitID: visitID), [:])
  }
  func testCorrectionTargetsMustBelongToSameVisitAndOperation() throws {
    let target = UUID()
    let event = DeskEvent(requestId: target, visitId: visitID, version: 1,
      operation: "CHARGE", fields: [:], actor: "Synthetic", recordedAt: "2026-12-28T00:00:00Z")
    let fields = ["targetId": target.uuidString, "reason": "Correction"]
    XCTAssertNoThrow(try DeskPolicy.fields("VOID", values: fields, events: [event], visitID: visitID))
    XCTAssertThrowsError(try DeskPolicy.fields("VOID", values: fields, events: [event], visitID: UUID()))
    XCTAssertThrowsError(try DeskPolicy.fields("REFUND", values: fields.merging(["amount": "1"]) { _, new in new },
      events: [event], visitID: visitID))
  }
  @MainActor func testDeskExplicitReadConflictRefreshAndClear() async throws {
    let gateway = DeskTestGateway()
    let session = IntegratedEMRSession(transportFactory: { gateway })
    let localID = UUID()
    session.server = "http://localhost:8080"
    session.token = "synthetic-token"
    session.patientID = "synthetic-patient"
    session.reenteredID = session.patientID
    session.identityConfirmed = true
    session.confirm(localID: localID, allowed: true)
    XCTAssertTrue(gateway.paths.isEmpty)
    await session.readDesk(payerID: "", localID: localID, allowed: true)
    XCTAssertTrue(gateway.paths.isEmpty)
    await session.readDesk(payerID: "synthetic-payer", localID: localID, allowed: false)
    XCTAssertTrue(gateway.paths.isEmpty)
    await session.readDesk(payerID: "synthetic-payer", localID: localID, allowed: true)
    XCTAssertEqual(session.desk?.payerId, "synthetic-payer")
    gateway.failure = .conflict
    let fields = ["serviceDate": "2026-12-28", "department": "Synthetic", "clinician": "Synthetic"]
    let appended = await session.appendDesk(payerID: "synthetic-payer", localID: localID,
      allowed: true, visitID: UUID(), operation: "OPEN", values: fields)
    XCTAssertFalse(appended)
    XCTAssertTrue(session.deskNeedsRefresh)
    let count = gateway.paths.count
    _ = await session.appendDesk(payerID: "synthetic-payer", localID: localID,
      allowed: true, visitID: UUID(), operation: "OPEN", values: fields)
    XCTAssertEqual(gateway.paths.count, count)
    gateway.failure = nil
    await session.readDesk(payerID: "synthetic-payer", localID: localID, allowed: true)
    XCTAssertFalse(session.deskNeedsRefresh)
    session.clear()
    XCTAssertNil(session.desk)
    XCTAssertTrue(session.token.isEmpty)
    XCTAssertTrue(gateway.cancelled)
  }
  func testAppendWireContractKeepsPayerSeparateAndFieldsStrings() throws {
    let request = DeskAppend(patientId: "synthetic-patient", payerId: "synthetic-payer", visitId: visitID,
      expectedVersion: 7, requestId: UUID(), operation: "PAYMENT", fields: ["amount": "100", "method": "CASH"])
    let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
    XCTAssertEqual(object["patientId"] as? String, "synthetic-patient")
    XCTAssertEqual(object["payerId"] as? String, "synthetic-payer")
    XCTAssertEqual(object["expectedVersion"] as? Int, 7)
    XCTAssertEqual(object["fields"] as? [String: String], ["amount": "100", "method": "CASH"])
  }
}

@MainActor private final class DeskTestGateway: ServerEMRGateway {
  var paths: [String] = []
  var failure: ServerEMRError?
  var cancelled = false
  func cancel() { cancelled = true }
  func post(_ path: String, body: Data, endpoint: URL, token: String) async throws -> ServerEMRChart {
    throw ServerEMRError.failed
  }
  func deskPost(_ path: String, body: Data, endpoint: URL, token: String) async throws -> DeskReply {
    paths.append(path)
    if let failure { throw failure }
    return DeskReply(patientId: "synthetic-patient", payerId: "synthetic-payer",
      version: 0, visits: [], events: [])
  }
}

extension ClinicDeskTests {
  private func history(_ ops: [String], _ stage: String) -> DeskReply {
    let events = ops.enumerated().map { i, op in
      DeskEvent(requestId: UUID(), visitId: visitID, version: i + 1, operation: op,
        fields: op == "OPEN" ? ["serviceDate": "2026-12-28", "department": "General", "clinician": "A"]
          : op == "CANCEL" ? ["reason": "withdrawn"] : [:], actor: "staff", recordedAt: "2026-12-28T09:00:00Z")
    }
    return DeskReply(patientId: "p", payerId: "q", version: events.count, visits: [
      DeskVisit(visitId: visitID, serviceDate: "2026-12-28", stage: stage, insurance: "UNSET",
        claim: "NONE", gross: 0, patientDue: 0, benefit: 0, nonCovered: 0, paid: 0, balance: 0, receiptId: nil)
    ], events: events)
  }

  func test01ReceptionAcknowledgement() throws {
    let chart = history(["OPEN"], "WAITING")
    let e = try XCTUnwrap(chart.events.first)
    func request(_ id: UUID, _ fields: [String:String]) -> DeskAppend {
      DeskAppend(patientId: "p", payerId: "q", visitId: visitID, expectedVersion: 0,
        requestId: id, operation: "OPEN", fields: fields)
    }
    XCTAssertTrue(chart.validHistory(command: request(e.requestId, e.fields)))
    XCTAssertFalse(chart.validHistory(command: request(UUID(), e.fields)))
    XCTAssertFalse(chart.validHistory(command: request(e.requestId, [:])))
    XCTAssertFalse(history(["OPEN", "OPEN"], "WAITING").validHistory())
    XCTAssertFalse(history([], "WAITING").validHistory())
  }

  func test02VisitTransitions() {
    XCTAssertTrue(history(["OPEN", "START", "FINISH"], "CHECKOUT").validHistory())
    XCTAssertTrue(history(["OPEN", "CANCEL"], "CANCELLED").validHistory())
    XCTAssertFalse(history(["OPEN", "CANCEL", "START"], "IN_VISIT").validHistory())
    XCTAssertFalse(history(["OPEN", "FINISH"], "CHECKOUT").validHistory())
    XCTAssertFalse(history(["OPEN", "START"], "WAITING").validHistory())
    XCTAssertFalse(history(["OPEN", "START", "CANCEL"], "CANCELLED").validHistory())
  }
}

extension ClinicDeskTests {
  private func ledger(fault: Int = 0) -> DeskReply {
    let payment = UUID(), receipt = UUID(), charge = UUID()
    var events = history(["OPEN", "START"], "IN_VISIT").events
    func add(_ operation: String, _ fields: [String: String] = [:], id: UUID = UUID()) {
      events.append(DeskEvent(requestId: id, visitId: visitID, version: events.count + 1,
        operation: operation, fields: fields, actor: "staff",
        recordedAt: operation == "REFUND" ? "2026-12-28T15:00:00Z" : "2026-12-28T09:00:00Z"))
    }
    add("COVERAGE", ["plan": fault == 3 ? "SELF" : "NHIS", "reference": "ref"])
    add("CHARGE", ["quantity":"2", "unitPrice":"100", "benefit":"80", "nonCovered":"20",
      "code":"x", "label":"fee"], id: charge)
    add("FINISH")
    add("PAYMENT", ["method":"CARD", "amount":fault == 6 ? "121" : "120"], id: payment)
    add("RECEIPT", id: receipt)
    if fault == 10 { add("PREPARE") } else { add("REVIEW", ["diagnosis":"d", "documentRef":"doc"]) }
    add("PREPARE")
    add("CLOSE")
    if fault != 11 { add("REOPEN", ["reason":"correction"]) }
    if fault == 5 { add("VOID", ["targetId":charge.uuidString, "reason":"x"]) }
    add("REFUND", ["targetId":payment.uuidString, "amount":fault == 7 ? "121" : "40", "reason":"return"])
    let v = DeskVisit(visitId: visitID, serviceDate: "2026-12-28", stage: "CHECKOUT", insurance: "NHIS",
      claim: fault == 9 ? "REVIEWED" : "NONE", gross: fault == 4 ? 201 : 200, patientDue: 120,
      benefit: 80, nonCovered: 20, paid: 80, balance: 40, receiptId: fault == 8 ? receipt : nil)
    let days = [
      DeskDay(date:"2026-12-28", gross:"200", patientDue:"120", benefit:"80", balance:"40", netByMethod:["CARD":"120"]),
      DeskDay(date:"2026-12-29", gross:"0", patientDue:"0", benefit:"0", balance:"0", netByMethod:["CARD":fault == 12 ? "40" : "-40"])
    ]
    return DeskReply(days: days, patientId:"p", payerId:"q", version:events.count, visits:[v], events:events)
  }

  func test03Through12DeskProjection() {
    XCTAssertTrue(ledger().validHistory())
    for fault in 3...12 { XCTAssertFalse(ledger(fault: fault).validHistory(), "Feature \(fault)") }
  }
}
