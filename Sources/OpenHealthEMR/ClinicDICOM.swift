import AppKit
import Security

/// One clinical selection. No chart context or bearer credentials are put in the viewer's arguments.
struct ClinicDICOM {
  enum Problem: Error { case invalid, tooLarge, unavailable, viewer }
  let rpc: ClinicRPC
  let study: String

  static func validUID(_ id: String) -> Bool {
    id.utf8.count <= 64 && id.contains(".")
      && id.split(separator: ".", omittingEmptySubsequences: false).allSatisfy {
        !$0.isEmpty && ($0.count == 1 || $0.first != "0")
          && $0.utf8.allSatisfy { (48...57).contains($0) }
      }
  }

  private func fetch(_ suffix: String, binary: Bool) async throws -> Data {
    guard Self.validUID(study) else { throw Problem.invalid }
    let url = rpc.origin.appendingPathComponent("dicom-web/studies/\(study)/series" + suffix)
    var request = URLRequest(url: url, timeoutInterval: 60)
    request.setValue("Bearer " + rpc.token, forHTTPHeaderField: "Authorization")
    request.setValue(
      binary
        ? "multipart/related; type=\"application/dicom\"; transfer-syntax=*, application/dicom"
        : "application/dicom+json", forHTTPHeaderField: "Accept")
    let (temp, response) = try await ClinicRPC.transport.download(for: request)
    defer { try? FileManager.default.removeItem(at: temp) }
    try Task.checkCancellation()
    guard let http = response as? HTTPURLResponse else { throw Problem.invalid }
    if [401, 403].contains(http.statusCode) { throw ClinicRPC.Failure.denied }
    guard http.statusCode == 200 else { throw Problem.unavailable }
    let size = try temp.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max
    guard size <= (binary ? 129 : 8) * 1024 * 1024 else { throw Problem.tooLarge }
    let data = try Data(contentsOf: temp, options: .mappedIfSafe)
    return binary
      ? try Self.unwrap(data, http.value(forHTTPHeaderField: "Content-Type") ?? "") : data
  }

  static func unwrap(_ data: Data, _ mime: String) throws -> Data {
    if mime.lowercased().split(separator: ";").first == "application/dicom" { return data }
    guard mime.lowercased().hasPrefix("multipart/related"),
      let part = mime.components(separatedBy: ";").map({ $0.trimmingCharacters(in: .whitespaces) })
        .first(where: { $0.lowercased().hasPrefix("boundary=") })
    else { throw Problem.invalid }
    let boundary = String(part.dropFirst(9)).trimmingCharacters(
      in: CharacterSet(charactersIn: "\""))
    let delimiter = Data("\r\n--\(boundary)".utf8)
    guard !boundary.isEmpty, data.starts(with: Data("--\(boundary)\r\n".utf8)),
      let header = data.prefix(8192).range(of: Data("\r\n\r\n".utf8)),
      let end = data.range(of: delimiter, in: header.upperBound..<data.endIndex),
      data[end.upperBound...].starts(with: [45, 45])
    else { throw Problem.invalid }
    return data.subdata(in: header.upperBound..<end.lowerBound)
  }

  static func ids(_ data: Data, tag: String) throws -> [String] {
    guard let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]],
      rows.count <= 4096
    else { throw Problem.invalid }
    var seen = Set<String>()
    return try rows.map { row in
      guard let item = row[tag] as? [String: Any], let values = item["Value"] as? [String],
        values.count == 1,
        let uid = values.first, validUID(uid), seen.insert(uid).inserted
      else { throw Problem.invalid }
      return uid
    }
  }

  func series() async throws -> [String] {
    try Self.ids(await fetch("", binary: false), tag: "0020000E")
  }

  // Fail closed for non-Part-10, big-endian, deflated, or undefined-length headers
  // before the required identifiers. Never search arbitrary pixel bytes for UIDs.
  static func verify(_ data: Data, study: String, series: String, sop: String) throws {
    guard data.count >= 132, data[128..<132] == Data("DICM".utf8) else { throw Problem.invalid }
    var offset = 132
    var syntax = ""
    var found = Set<Int>()
    let expected = [0x0002_0003: sop, 0x0008_0018: sop, 0x0020_000D: study, 0x0020_000E: series]
    func word(_ p: Int) -> Int { Int(data[p]) + Int(data[p + 1]) * 256 }
    while offset <= data.count - 8 {
      let group = word(offset)
      let tag = group * 65536 + word(offset + 2)
      if group != 2
        && !(syntax == "1.2.840.10008.1.2" || syntax == "1.2.840.10008.1.2.1"
          || syntax.hasPrefix("1.2.840.10008.1.2.4.") || syntax == "1.2.840.10008.1.2.5")
      {
        throw Problem.invalid
      }
      if group > 0x20 { break }
      let explicit = group == 2 || syntax != "1.2.840.10008.1.2"
      let vr = String(decoding: data[offset + 4..<offset + 6], as: UTF8.self)
      let wide =
        explicit
        && ["OB", "OD", "OF", "OL", "OV", "OW", "SQ", "SV", "UC", "UN", "UR", "UT", "UV"].contains(
          vr)
      let pos = offset + (wide ? 8 : 4)
      guard pos <= data.count - 4 else { throw Problem.invalid }
      let count = explicit && !wide ? word(pos + 2) : word(pos) + word(pos + 2) * 65536
      offset = pos + 4
      guard count <= data.count - offset else { throw Problem.invalid }
      if expected[tag] != nil || tag == 0x0002_0010 {
        guard !explicit || vr == "UI", count <= 64, found.insert(tag).inserted else {
          throw Problem.invalid
        }
        var bytes = data[offset..<offset + count]
        if bytes.last == 0 { bytes = bytes.dropLast() }
        let uid = String(decoding: bytes, as: UTF8.self)
        if tag == 0x0002_0010 {
          syntax = uid
        } else if expected[tag] != uid {
          throw Problem.invalid
        }
      }
      offset += count
      if found.count == 5 { return }
    }
    throw Problem.invalid
  }

  func instanceIDs(_ series: String) async throws -> [String] {
    guard Self.validUID(series) else { throw Problem.invalid }
    return try Self.ids(await fetch("/\(series)/instances", binary: false), tag: "00080018")
  }

  func verifiedInstance(_ series: String, sop: String) async throws -> Data {
    guard Self.validUID(series), Self.validUID(sop) else { throw Problem.invalid }
    let bytes = try await fetch("/\(series)/instances/\(sop)", binary: true)
    guard bytes.count <= 128 * 1024 * 1024 else { throw Problem.tooLarge }
    try Self.verify(bytes, study: study, series: series, sop: sop)
    return bytes
  }

  func download(_ series: String, instance: String? = nil) async throws -> URL {
    guard Self.validUID(series) else { throw Problem.invalid }
    let path = "/\(series)/instances"
    let refs: [String]
    if let instance {
      guard Self.validUID(instance) else { throw Problem.invalid }
      refs = [instance]
    } else {
      refs = try Self.ids(await fetch(path, binary: false), tag: "00080018")
    }
    guard !refs.isEmpty else { throw Problem.invalid }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
      "OpenHealth-" + UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(
      at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    do {
      var total = 0
      for (i, sop) in refs.enumerated() {
        try Task.checkCancellation()
        let data = try await fetch(path + "/" + sop, binary: true)
        total += data.count
        guard data.count <= 128 * 1024 * 1024, total <= 512 * 1024 * 1024 else {
          throw Problem.tooLarge
        }
        try Self.verify(data, study: study, series: series, sop: sop)
        try data.write(
          to: folder.appendingPathComponent(String(format: "%04d.dcm", i)),
          options: .withoutOverwriting)
      }
      return folder
    } catch {
      try? FileManager.default.removeItem(at: folder)
      throw error
    }
  }
}

@MainActor final class ViewerHandoff {
  static let shared = ViewerHandoff()
  private(set) var folders: [pid_t: URL] = [:]
  private init() {
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(ended), name: NSWorkspace.didTerminateApplicationNotification,
      object: nil)
    NotificationCenter.default.addObserver(
      self, selector: #selector(clean), name: NSApplication.willTerminateNotification, object: nil)
  }
  @objc private func ended(_ n: Notification) {
    guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
      let folder = folders.removeValue(forKey: app.processIdentifier)
    else { return }
    try? FileManager.default.removeItem(at: folder)
  }
  @objc private func clean(_ n: Notification) {
    for url in folders.values { try? FileManager.default.removeItem(at: url) }
    folders.removeAll()
  }
  static func installed() throws -> URL {
    let id = "us.myong.openhealth.imaging-viewer"
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else {
      throw ClinicDICOM.Problem.viewer
    }
    var code: SecStaticCode?
    var rule: SecRequirement?
    let requirement =
      "anchor apple generic and identifier \"\(id)\" and certificate leaf[subject.OU] = \"DS9D9QBUJR\""
    guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
      SecRequirementCreateWithString(requirement as CFString, [], &rule) == errSecSuccess, let rule,
      SecStaticCodeCheckValidity(code, [], rule) == errSecSuccess
    else { throw ClinicDICOM.Problem.viewer }
    return url
  }
  func open(_ client: ClinicDICOM, series: String, instance: String? = nil) async throws
    -> NSRunningApplication
  {
    let viewer = try Self.installed()
    let folder = try await client.download(series, instance: instance)
    do {
      try Task.checkCancellation()
      let options = NSWorkspace.OpenConfiguration()
      options.createsNewApplicationInstance = true
      options.addsToRecentItems = false
      let app = try await NSWorkspace.shared.open(
        [folder], withApplicationAt: viewer, configuration: options)
      guard !app.isTerminated else { throw ClinicDICOM.Problem.viewer }
      folders[app.processIdentifier] = folder
      return app
    } catch {
      try? FileManager.default.removeItem(at: folder)
      throw error
    }
  }
}
