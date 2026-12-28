import XCTest

@testable import FHIRKit

private let base = "https://example.org/fhir"
private func fixture(_ text: String, _ status: Int = 200) throws -> FHIRClient {
  try FHIRClient(endpoint: base) { _ in (Data(text.utf8), status) }
}
private func rejection(_ expected: FHIRFailure, _ action: () async throws -> Void) async throws {
  do {
    try await action()
    XCTFail("Expected rejection")
  } catch let e as FHIRFailure { XCTAssertEqual(e, expected) }
}

final class ClientTests: XCTestCase {
  func testOfflineSearchAndRead() async throws {
    let c = FHIRClient.demo
    let first = try await c.search()
    XCTAssertEqual(first.total, 15)
    XCTAssertEqual(first.items.count, 10)
    let second = try await c.search(next: XCTUnwrap(first.next))
    XCTAssertEqual(second.items.count, 5)
    XCTAssertNil(second.next)
    for (text, field) in [
      ("OH-1042", SearchField.identifier), ("Mina", .name), ("박민아", .name), ("demo-1042", .id),
    ] {
      let page = try await c.search(text, by: field)
      XCTAssertEqual(page.items.map(\.id), ["demo-1042"])
    }
    let p = try await c.patient("demo-1042")
    XCTAssertEqual(p.identifiers, ["OH-1042"])
    XCTAssertNotNil(p.email)
  }
  func testAllRecordKinds() async throws {
    let kinds = try await FHIRClient.demo.capabilities()
    XCTAssertEqual(kinds, RecordKind.allCases)
    XCTAssertEqual(kinds.first, .observation)
    XCTAssertEqual(kinds.count, 8)
    for kind in kinds {
      let page = try await FHIRClient.demo.records(kind, for: "demo-1042")
      XCTAssertFalse(page.items.isEmpty)
      XCTAssertTrue(page.items.allSatisfy { $0.kind == kind })
      if kind == .observation { XCTAssertEqual(page.items.first?.quantity, 72) }
    }
  }
  func testRequestAndLinkHandling() async throws {
    let c = try FHIRClient(endpoint: base + "/", bearer: " example ") { r in
      XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Bearer example")
      XCTAssertEqual(r.value(forHTTPHeaderField: "Accept"), "application/fhir+json")
      XCTAssertEqual(r.url?.absoluteString, base + "/Patient?identifier=A%2BB%26C")
      return (
        Data(
          #"{"resourceType":"Bundle","type":"searchset","link":[{"relation":"next","url":"?cursor=2"}],"entry":[{"search":{"mode":"include"},"resource":{"resourceType":"Encounter"}}]}"#
            .utf8), 200
      )
    }
    let result = try await c.search("A+B&C", by: .identifier)
    XCTAssertEqual(result.next?.absoluteString, base + "/Patient?cursor=2")
    XCTAssertTrue(result.items.isEmpty)
    for link in [
      "https://other.example/Patient", base + "/Observation", base + "/Patient#fragment",
    ] {
      try await rejection(.endpoint) { _ = try await c.search(next: URL(string: link)) }
    }
  }
  func testConnectionAndIDs() async throws {
    for url in [
      "https://u@example.org", "http://example.org", "https://example.org/?query=1", "file:///tmp",
    ] {
      XCTAssertThrowsError(try FHIRClient(endpoint: url))
    }
    XCTAssertNoThrow(try FHIRClient(endpoint: "http://127.0.0.1:8123/fhir"))
    XCTAssertThrowsError(try FHIRClient(endpoint: base, bearer: "a\nb"))
    for id in ["..", ".", "a/b", "", String(repeating: "a", count: 65)] {
      try await rejection(.invalidID) { _ = try await FHIRClient.demo.patient(id) }
    }
  }
  func testWrongPatientRejected() async throws {
    let c = try fixture(#"{"resourceType":"Patient","id":"p2"}"#)
    try await rejection(.mismatch) { _ = try await c.patient("p1") }
    let other = try fixture(
      #"{"resourceType":"Bundle","type":"searchset","entry":[{"resource":{"resourceType":"Observation","id":"x","subject":{"reference":"Patient/p2"}}}]}"#
    )
    try await rejection(.mismatch) { _ = try await other.records(.observation, for: "p1") }
  }
  func testResponseErrors() async throws {
    for (status, error) in [
      (401, FHIRFailure.denied), (403, .denied), (404, .missing), (405, .unsupported),
      (503, .server(503)),
    ] {
      try await rejection(error) { _ = try await fixture("{}", status).search() }
    }
    for body in [
      "[]", #"{"resourceType":"OperationOutcome"}"#, #"{"resourceType":"Bundle","type":"history"}"#,
    ] {
      try await rejection(.invalidData) { _ = try await fixture(body).search() }
    }
    let c = try FHIRClient(endpoint: base) { _ in (Data(count: FHIRClient.maximumBytes + 1), 200) }
    try await rejection(.tooLarge) { _ = try await c.search() }
  }
  func testServerCapabilities() async throws {
    let c = try fixture(
      #"{"resourceType":"CapabilityStatement","rest":[{"mode":"server","resource":[{"type":"Condition","interaction":[{"code":"search-type"}],"searchParam":[{"name":"patient"}]},{"type":"Observation","interaction":[{"code":"read"}],"searchParam":[{"name":"patient"}]}]}]}"#
    )
    let kinds = try await c.capabilities()
    XCTAssertEqual(kinds, [.condition])
  }
}

@MainActor final class WorkspaceTests: XCTestCase {
  func ready(_ predicate: @escaping () -> Bool) async throws {
    for _ in 0..<200 {
      if predicate() { return }
      try await Task.sleep(for: .milliseconds(10))
    }
    XCTFail("State transition timed out")
  }
  func testPageCycle() async throws {
    let c = try FHIRClient(endpoint: base) { r in
      if r.url?.lastPathComponent == "p1" {
        return (Data(#"{"resourceType":"Patient","id":"p1"}"#.utf8), 200)
      }
      let second = r.url?.query != nil
      let id = second ? "p2" : "p1"
      let link = second ? base + "/Patient" : "?cursor=2"
      return (
        Data(
          #"{"resourceType":"Bundle","type":"searchset","entry":[{"resource":{"resourceType":"Patient","id":"\#(id)"}}],"link":[{"relation":"next","url":"\#(link)"}]}"#
            .utf8), 200
      )
    }
    let m = Workspace(client: c)
    m.search()
    try await ready { !m.finding && !m.reading }
    XCTAssertNotNil(m.nextPage)
    m.search(more: true)
    try await ready { !m.finding }
    m.search(more: true)
    XCTAssertFalse(m.finding)
    XCTAssertNil(m.nextPage)
    XCTAssertEqual(m.patients.map(\.id), ["p1", "p2"])
  }
  func testSwitchConnectionAndDenial() async throws {
    let m = Workspace()
    m.connect(.demo)
    try await ready { !m.records.isEmpty }
    m.select("demo-1043")
    m.connect(try fixture("{}", 403))
    try await ready { m.failure == .denied }
    XCTAssertNil(m.current)
    XCTAssertTrue(m.patients.isEmpty)
    XCTAssertTrue(m.records.isEmpty)
    XCTAssertNil(m.nextPage)
  }
}

extension ClientTests {
  func testR4MediaAndCapabilities() async throws {
    for type in ["application/json", "application/fhir+json; fhirVersion=4.0",
      "application/fhir+json; FHIRVERSION=\"4.0.1\""] {
      XCTAssertTrue(FHIRClient.supportsR4Media(type))
    }
    for type in ["text/html", "application/fhir+json; fhirVersion=4.3",
      "application/json; fhirVersion=4.0;fhirVersion=5.0"] {
      XCTAssertFalse(FHIRClient.supportsR4Media(type))
    }
    let r5 = try fixture(#"{"resourceType":"CapabilityStatement","fhirVersion":"5.0.0"}"#)
    try await rejection(.unsupported) { _ = try await r5.capabilities() }
  }

  func testReferencePathsAndUnknownExtension() throws {
    let endpoint = try XCTUnwrap(URL(string: base))
    for kind in RecordKind.allCases {
      let field = kind == .allergy ? "patient" : "subject"
      var r: Object = ["resourceType":kind.rawValue,"id":"r",
        field:["reference":"Patient/a"],"extension":[["url":"https://example.org/flag","valueBoolean":true]]]
      let item = try Decoder.record(r, kind: kind, patientID: "a", base: endpoint)
      XCTAssertTrue(item.json.contains("valueBoolean"))
      r[field] = ["reference":"Patient/b"]
      r[field == "patient" ? "subject" : "patient"] = ["reference":"Patient/a"]
      XCTAssertThrowsError(try Decoder.record(r, kind: kind, patientID: "a", base: endpoint))
    }
  }
}
