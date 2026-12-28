import XCTest
@testable import OpenHealthEMR

final class BodyIdentityTests: XCTestCase {
  private func command(_ key: String) -> OHBodyChange {
    var c = OHBodyChange()
    c.revision.patientID = "fixture"
    c.revision.requestID = UUID().uuidString
    c.input.source = "InBody"
    c.input.deviceID = "scale"
    c.input.testID = key
    c.input.measuredAt = "2026-12-28T00:00:00Z"
    var value = PanelRules.template[0]
    value.decimalValue = "61"
    c.input.values = [value]
    return c
  }

  func testIdentityAndReplyValidation() throws {
    let c = command("test")
    var reply = OHBodyRecordResult()
    reply.requestID = c.revision.requestID
    reply.outcome = .created
    reply.panel.patientID = "fixture"
    reply.panel.panelID = "m"
    reply.panel.version = 1
    reply.panel.input = c.input
    XCTAssertEqual(try BodyIdentity.resolve(reply, for: c), reply.panel)
    func reject(_ change: (inout OHBodyRecordResult) -> Void) {
      var bad = reply
      change(&bad)
      XCTAssertThrowsError(try BodyIdentity.resolve(bad, for: c))
    }
    reject { $0.panel.input.values[0].decimalValue = "60" }
    reject { $0.panel.voided = true }
    reject { $0.outcome = .unknown }
    reply.outcome = .existing
    reject { $0.requestID = "old" }
    reject { $0.panel.patientID = "other" }
    reject { $0.panel.input.deviceID = "other" }
    reject { $0.panel.input.source = "other" }
    reject { $0.panel.input.testID = "other" }
    reply.panel.voided = true
    XCTAssertTrue(try BodyIdentity.resolve(reply, for: c).voided)
  }

  func testRecordOrMatchLoopback() async throws {
    guard let raw = ProcessInfo.processInfo.environment["OH_FOLLOWUP_PORT"], let port = UInt16(raw)
    else { throw XCTSkip("Opt-in web fixture required") }
    let client = ClinicRPC(origin: URL(string: "http://127.0.0.1:\(port)")!, token: "synthetic")
    for key in ["new", "match"] {
      let c = command(key)
      let result = try await client.recordOrMatch(c)
      let panel = try BodyIdentity.resolve(result, for: c)
      XCTAssertEqual(result.outcome, key == "match" ? .existing : .created)
      XCTAssertEqual(panel.version, key == "match" ? 7 : 1)
      XCTAssertEqual(panel.input.values.first?.decimalValue, key == "match" ? "62" : "61")
    }
  }
}
