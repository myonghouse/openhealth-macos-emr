import Foundation
import SwiftProtobuf

// Binary gRPC-Web unary messages, one uncompressed payload followed by status trailers.
struct ClinicRPC {
  let origin: URL
  let token: String
  enum Failure: Error { case invalid, denied, conflict, unavailable }

  static func frame(_ payload: Data) throws -> Data {
    guard let length = UInt32(exactly: payload.count) else { throw Failure.invalid }
    return Data([0]) + withUnsafeBytes(of: length.bigEndian) { Data($0) } + payload
  }

  static func decode(_ data: Data, status: String? = nil) throws -> Data {
    var cursor = data.startIndex
    var payload: Data?
    var code = status
    while cursor < data.endIndex {
      guard data.endIndex - cursor >= 5, code == nil else { throw Failure.invalid }
      let flag = data[cursor]
      let count = data[(cursor + 1)..<(cursor + 5)].reduce(0) { $0 * 256 + Int($1) }
      cursor += 5
      guard count <= data.endIndex - cursor else { throw Failure.invalid }
      let bytes = data.subdata(in: cursor..<(cursor + count))
      cursor += count
      switch flag {
      case 0 where payload == nil: payload = bytes
      case 128 where cursor == data.endIndex:
        guard let raw = String(data: bytes, encoding: .utf8) else { throw Failure.invalid }
        let values = raw.components(separatedBy: "\r\n").compactMap { line -> String? in
          let parts = line.split(separator: ":", maxSplits: 1)
          guard parts.count == 2, parts[0].lowercased() == "grpc-status" else { return nil }
          return parts[1].trimmingCharacters(in: .whitespaces)
        }
        guard values.count == 1 else { throw Failure.invalid }
        code = values[0]
      default: throw Failure.invalid
      }
    }
    switch code {
    case "0":
      guard let payload else { throw Failure.invalid }
      return payload
    case "7", "16": throw Failure.denied
    case "6", "10": throw Failure.conflict
    case nil: throw Failure.invalid
    default: throw Failure.unavailable
    }
  }

  // Per-request authorization, no shared cookies or stored credentials.
  static let transport: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.httpShouldSetCookies = false
    config.urlCredentialStorage = nil
    config.urlCache = nil
    return URLSession(
      configuration: config, delegate: ServerEMRNoRedirect(), delegateQueue: nil)
  }()

  func call<Q: SwiftProtobuf.Message, R: SwiftProtobuf.Message>(_ path: String, _ message: Q)
    async throws -> R
  {
    var req = URLRequest(
      url: origin.appendingPathComponent("api/emr/v1/" + path), timeoutInterval: 30)
    req.httpMethod = "POST"
    req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
    req.setValue("application/grpc-web+proto", forHTTPHeaderField: "Content-Type")
    req.setValue("1", forHTTPHeaderField: "X-Grpc-Web")
    req.httpBody = try Self.frame(message.serializedData())
    let (data, response) = try await Self.transport.data(for: req)
    try Task.checkCancellation()
    guard let http = response as? HTTPURLResponse else { throw Failure.invalid }
    if [401, 403].contains(http.statusCode) { throw Failure.denied }
    guard http.statusCode == 200,
      ["application/grpc-web+proto", "application/grpc-web"].contains(http.mimeType)
    else { throw Failure.unavailable }
    return try R(
      serializedBytes: Self.decode(data, status: http.value(forHTTPHeaderField: "grpc-status")))
  }
}
