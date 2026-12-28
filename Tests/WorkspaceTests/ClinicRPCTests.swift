import Foundation
import XCTest

@testable import OpenHealthEMR

final class ClinicRPCTests: XCTestCase {
  func trailer(_ code: Int) throws -> Data {
    var d = try ClinicRPC.frame(Data("grpc-status: \(code)\r\n".utf8))
    d[0] = 128
    return d
  }
  func testUnaryBinary() throws {
    var patient = OHPatientQuery()
    patient.patientID = "p6"
    let request = try ClinicRPC.frame(patient.serializedData())
    XCTAssertEqual(Array(request), [0, 0, 0, 0, 4, 10, 2, 112, 54])
    let decoded = try ClinicRPC.decode(request + trailer(0))
    XCTAssertEqual(try OHPatientQuery(serializedBytes: decoded), patient)
  }
  func testRejectIncompleteOrAmbiguousResponse() throws {
    let message = try ClinicRPC.frame(Data())
    for d in [
      Data(), message, message + message, try message + message + trailer(0), try trailer(0),
      try message + trailer(10), try message + trailer(0) + message, Data([0, 255, 255, 255, 255]),
    ] {
      XCTAssertThrowsError(try ClinicRPC.decode(d))
    }
    XCTAssertThrowsError(try ClinicRPC.decode(Data(), status: "16"))
  }
  func testMetricsAndOwnership() throws {
    var v = try XCTUnwrap(PanelRules.template.first { $0.metric == .fatPercent })
    v.decimalValue = "22.7"
    XCTAssertTrue(PanelRules.valid([v]))
    XCTAssertFalse(PanelRules.valid([v, v]))
    var panel = OHBodyPanel()
    panel.patientID = "p6"
    panel.version = 4
    panel.panelID = "m1"
    panel.input.values = [v]
    XCTAssertTrue(PanelRules.valid(panel, patient: "p6"))
    XCTAssertFalse(PanelRules.valid(panel, patient: "p7"))
    for value in ["", "-1", "NaN", "101", "1,5"] {
      v.decimalValue = value
      XCTAssertFalse(PanelRules.valid([v]))
    }
    v.decimalValue = "0"
    v.region = .rightArm
    XCTAssertFalse(PanelRules.valid([v]))
    v.region = .whole
    v.unit = "kg"
    XCTAssertFalse(PanelRules.valid([v]))
    XCTAssertEqual(PanelRules.template.count, 26)
  }
}
