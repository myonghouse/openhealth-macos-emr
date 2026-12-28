import Network
import XCTest

@testable import FHIRKit

final class TransportTests: XCTestCase {
  func testLoopbackFHIRAndRedirect() async throws {
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
    let listener = try NWListener(using: parameters)
    let ready = expectation(description: "Local fixture")
    let queue = DispatchQueue(label: "org.example.fhir.fixture")
    listener.stateUpdateHandler = { state in
      if case .ready = state { ready.fulfill() }
    }
    listener.newConnectionHandler = { connection in
      connection.start(queue: queue)
      connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, _, _ in
        let request = String(decoding: data ?? Data(), as: UTF8.self)
        let body =
          #"{"resourceType":"Patient","id":"sample","name":[{"given":["Demo"],"family":"Patient"}]}"#
        let response: String
        if request.hasPrefix("GET /api/fhir/Patient/redirect ") {
          response =
            "HTTP/1.1 302 Found\r\nLocation: /api/fhir/Patient/sample\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        } else {
          XCTAssertTrue(request.hasPrefix("GET /api/fhir/Patient/sample "))
          response =
            "HTTP/1.1 200 OK\r\nContent-Type: application/fhir+json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n"
            + body
        }
        connection.send(
          content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
      }
    }
    listener.start(queue: queue)
    defer { listener.cancel() }
    await fulfillment(of: [ready], timeout: 5)
    let port = try XCTUnwrap(listener.port)
    let client = try FHIRClient(endpoint: "http://127.0.0.1:\(port.rawValue)/api/fhir")
    let patient = try await client.patient("sample")
    XCTAssertEqual(patient.name, "Demo Patient")
    do {
      _ = try await client.patient("redirect")
      XCTFail("Unexpected redirect")
    } catch let error as FHIRFailure { XCTAssertEqual(error, .server(302)) }
  }
}
