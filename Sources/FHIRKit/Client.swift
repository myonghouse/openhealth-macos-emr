import Foundation

public struct FHIRClient: Sendable {
  public let base: URL
  public let isDemo: Bool
  private let token: String
  typealias Transport = @Sendable (URLRequest) async throws -> (Data, Int)
  private let send: Transport
  static let maximumBytes = 16 * 1024 * 1024

  static func supportsR4Media(_ value: String?) -> Bool {
    guard let value else { return false }
    let parts = value.components(separatedBy: ";").map { $0.trimmingCharacters(in: .whitespaces) }
    guard let mime = parts.first, ["application/json", "application/fhir+json"].contains(mime.lowercased())
    else { return false }
    var declared = false
    for parameter in parts.dropFirst() {
      let pair = parameter.components(separatedBy: "=").map { $0.trimmingCharacters(in: .whitespaces) }
      guard pair.first?.lowercased() == "fhirversion" else { continue }
      guard !declared, pair.count == 2 else { return false }
      declared = true
      let raw = pair[1]
      let version = raw.hasPrefix("\"") && raw.hasSuffix("\"") ? String(raw.dropFirst().dropLast()) : raw
      guard ["4.0", "4.0.0", FHIRR4.version].contains(version) else { return false }
    }
    return true
  }

  public static let demo = FHIRClient(
    base: URL(string: "https://demo.invalid/fhir")!, token: "", isDemo: true,
    send: { try Demo.respond($0) })

  public init(endpoint: String, bearer: String = "") throws {
    try self.init(endpoint: endpoint, bearer: bearer, transport: { try await Network.fetch($0) })
  }
  init(endpoint: String, bearer: String = "", transport: @escaping Transport) throws {
    let trimmed = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
    guard var u = URLComponents(string: trimmed), let host = u.host, !host.isEmpty,
      u.scheme == "https"
        || (u.scheme == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host)),
      u.user == nil, u.password == nil, u.query == nil, u.fragment == nil,
      !bearer.contains(where: { $0.isNewline })
    else { throw FHIRFailure.endpoint }
    while u.percentEncodedPath.last == "/" { u.percentEncodedPath.removeLast() }
    guard let base = u.url else { throw FHIRFailure.endpoint }
    self.init(
      base: base, token: bearer.trimmingCharacters(in: .whitespaces), isDemo: false, send: transport
    )
  }
  private init(base: URL, token: String, isDemo: Bool, send: @escaping Transport) {
    self.base = base
    self.token = token
    self.isDemo = isDemo
    self.send = send
  }

  public func capabilities() async throws -> [RecordKind] {
    let result = try await get(base.appendingPathComponent("metadata"))
    guard result.text("resourceType") == "CapabilityStatement" else {
      throw FHIRFailure.invalidData
    }
    if let version = result["fhirVersion"] {
      guard let version = version as? String, ["4.0.0", FHIRR4.version].contains(version)
      else { throw FHIRFailure.unsupported }
    }
    let resources = result.rows("rest").filter { $0.text("mode") == "server" }.flatMap {
      $0.rows("resource")
    }
    return RecordKind.allCases.filter { kind in
      resources.contains { resource in
        resource.text("type") == kind.rawValue
          && resource.rows("interaction").contains { $0.text("code") == "search-type" }
          && resource.rows("searchParam").contains { $0.text("name") == RecordKind.patientSearch }
      }
    }
  }
  public func search(_ query: String = "", by field: SearchField = .name, next: URL? = nil)
    async throws -> Page<Patient>
  {
    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
    if field == .id && !term.isEmpty {
      return Page(items: [try await patient(term)], total: 1)
    }
    let params = term.isEmpty ? [] : [URLQueryItem(name: field.rawValue, value: term)]
    return try await page("Patient", params, next: next) { try Decoder.patient($0) }
  }
  public func patient(_ id: String) async throws -> Patient {
    guard Decoder.validID(id) else { throw FHIRFailure.invalidID }
    return try Decoder.patient(
      await get(base.appendingPathComponent("Patient").appendingPathComponent(id)), expected: id)
  }
  public func records(_ kind: RecordKind, for patientID: String, next: URL? = nil) async throws
    -> Page<ClinicalRecord>
  {
    guard Decoder.validID(patientID) else { throw FHIRFailure.invalidID }
    return try await page(
      kind.rawValue, [URLQueryItem(name: RecordKind.patientSearch, value: patientID)], next: next
    ) {
      try Decoder.record($0, kind: kind, patientID: patientID, base: base)
    }
  }

  private func sameEndpoint(_ url: URL, _ target: URL) -> Bool {
    guard let a = URLComponents(url: url, resolvingAgainstBaseURL: true),
      let b = URLComponents(url: target, resolvingAgainstBaseURL: true)
    else { return false }
    return a.scheme == b.scheme && a.host?.lowercased() == b.host?.lowercased() && a.port == b.port
      && a.user == nil && a.password == nil && a.fragment == nil
      && a.percentEncodedPath == b.percentEncodedPath
  }
  private func page<T: Sendable>(
    _ type: String, _ params: [URLQueryItem], next: URL?, decode: (Object) throws -> T
  ) async throws -> Page<T> {
    let target = base.appendingPathComponent(type)
    var components = URLComponents(url: target, resolvingAgainstBaseURL: false)!
    if !params.isEmpty {
      components.queryItems = params
      components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(
        of: "+", with: "%2B")
    }
    guard let url = next ?? components.url, sameEndpoint(url, target) else {
      throw FHIRFailure.endpoint
    }
    let body = try await get(url)
    guard body.text("resourceType") == "Bundle", body.text("type") == "searchset",
      body["entry"] == nil || body["entry"] is [Object]
    else { throw FHIRFailure.invalidData }
    var items = [T]()
    for entry in body.rows("entry") {
      try Task.checkCancellation()
      if let mode = entry.object("search").text("mode"), ["include", "outcome"].contains(mode) {
        continue
      }
      items.append(try decode(entry.object("resource")))
    }
    var cursor: URL?
    if let link = body.rows("link").first(where: { $0.text("relation") == "next" })?.text("url"),
      let candidate = URL(string: link, relativeTo: url)?.absoluteURL,
      candidate != url, sameEndpoint(candidate, target)
    {
      cursor = candidate
    }
    return Page(items: items, total: body["total"] as? Int, next: cursor, requestURL: url)
  }
  private func get(_ url: URL) async throws -> Object {
    var request = URLRequest(
      url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)
    request.setValue("application/fhir+json", forHTTPHeaderField: "Accept")
    if !token.isEmpty { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
    let (data, status) = try await send(request)
    try Task.checkCancellation()
    guard data.count <= Self.maximumBytes else { throw FHIRFailure.tooLarge }
    switch status {
    case 200: break
    case 401, 403: throw FHIRFailure.denied
    case 404: throw FHIRFailure.missing
    case 405, 501: throw FHIRFailure.unsupported
    default: throw FHIRFailure.server(status)
    }
    guard let result = (try? JSONSerialization.jsonObject(with: data)) as? Object,
      result.text("resourceType") != "OperationOutcome"
    else { throw FHIRFailure.invalidData }
    return result
  }
}

private final class Network: NSObject, URLSessionTaskDelegate {
  private static let session: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.urlCache = nil
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.timeoutIntervalForResource = 45
    return URLSession(configuration: config, delegate: Network(), delegateQueue: nil)
  }()
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
  static func fetch(_ request: URLRequest) async throws -> (Data, Int) {
    let (bytes, response) = try await session.bytes(for: request)
    guard let http = response as? HTTPURLResponse else { throw FHIRFailure.transport }
    guard http.statusCode == 200 else {
      bytes.task.cancel()
      return (Data(), http.statusCode)
    }
    guard FHIRClient.supportsR4Media(http.value(forHTTPHeaderField: "Content-Type")) else {
      bytes.task.cancel()
      throw FHIRFailure.unsupported
    }
    guard response.expectedContentLength <= FHIRClient.maximumBytes else {
      bytes.task.cancel()
      throw FHIRFailure.tooLarge
    }
    var data = Data()
    for try await byte in bytes {
      if data.count >= FHIRClient.maximumBytes {
        bytes.task.cancel()
        throw FHIRFailure.tooLarge
      }
      data.append(byte)
    }
    return (data, http.statusCode)
  }
}
