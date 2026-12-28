import FHIRKit
import Foundation

public struct ImportBatch: Sendable {
  public let name: String
  public let birth: String
  public let member: UUID
  public let key: String
  public let events: [Entry]
  public let skipped: Int
  let baseline: Member
  public var nameMismatch: Bool {
    name.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(baseline.name)
      != .orderedSame
  }
  public func acceptsConfirmation(_ text: String) -> Bool {
    !nameMismatch || (!text.isEmpty && text == URL(string: key)?.lastPathComponent)
  }
  // New browser types must not silently become generic chart reports.
  private static let importable: [RecordKind] = [.observation, .condition, .medication, .report, .imaging, .encounter]
  public static let types = importable.map(\.rawValue)
  public static func fetch(
    for person: Member, patient: String, resource: String, endpoint: String, bearer: String,
    sample: Bool
  ) async throws -> Self {
    let api = try sample ? FHIRClient.demo : FHIRClient(endpoint: endpoint, bearer: bearer)
    guard let kind = RecordKind(rawValue: resource), importable.contains(kind), !patient.isEmpty else { throw Issue.invalid }
    let other = try await api.patient(patient)
    let key = api.base.appendingPathComponent("Patient").appendingPathComponent(other.id)
      .absoluteString
    guard other.id == patient, other.active != false, other.birthDate == person.birth,
      person.link == nil || person.link == key
    else { throw Issue.patient }
    var current = [String: Entry]()
    for item in person.entries {
      if let source = item.source { current[source] = item }
    }
    var visited = Set<URL>()
    var events = [Entry]()
    var skipped = 0
    var next: URL?
    var pages = 0
    var seen = Set<String>()
    var size = 0
    repeat {
      try Task.checkCancellation()
      if let next, !visited.insert(next).inserted { throw Issue.truncated }
      guard pages < 20 else { throw Issue.truncated }
      let page = try await api.records(kind, for: other.id, next: next)
      next = page.next
      pages += 1
      for row in page.items {
        size += row.json.utf8.count
        guard size <= 8 * 1024 * 1024, seen.count < 1000, seen.insert(row.id).inserted else {
          throw Issue.truncated
        }
        let source = resource + "/" + row.id
        if let status = row.status,
          ["entered-in-error", "cancelled", "refuted", "superseded"].contains(status)
        {
          if let previous = current[source], !previous.closed {
            events.append(closure(previous, status: status))
          } else {
            skipped += 1
          }
          continue
        }
        guard row.status != "draft", let d = row.date, let date = parsedDate(d) else {
          skipped += 1
          continue
        }
        let metric: Metric? =
          kind == .observation && row.system == "http://loinc.org"
            && ["final", "amended", "corrected"].contains(row.status ?? "")
          ? [
            "8867-4": Metric.pulse, "29463-7": .weight, "2708-6": .saturation, "8480-6": .systolic,
            "8462-4": .diastolic,
          ][row.code ?? ""] : nil
        let detail = [resource, row.status ?? "Status unknown", row.value].compactMap { $0 }.joined(
          separator: " · ")
        var e = Entry(kind == .imaging ? .imaging : .report, row.title, detail, date: date)
        if let metric, matchesUnit(metric, unit: row.unit, json: row.json), let value = row.quantity
        {
          e.kind = .measurement
          e.metric = metric
          e.value = value
        }
        e.source = source
        guard let checked = try? e.validated() else {
          skipped += 1
          continue
        }
        events.append(checked)
      }
    } while next != nil
    return Self(
      name: other.name, birth: person.birth, member: person.id, key: key, events: events,
      skipped: skipped, baseline: person)
  }
  static func closure(_ old: Entry, status: String) -> Entry {
    var copy = old
    copy.closed = true
    copy.note = "FHIR · " + status
    copy.recorded = Date()
    return copy
  }
  static func matchesUnit(_ metric: Metric, unit: String?, json: String) -> Bool {
    guard let unit,
      let root = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
      let quantity = root["valueQuantity"] as? [String: Any]
    else { return false }
    let accepted: Set<String>
    switch metric {
    case .pulse: accepted = ["bpm", "/min"]
    case .systolic, .diastolic: accepted = ["mmHg", "mm[Hg]"]
    default: accepted = [metric.unit]
    }
    guard accepted.contains(unit) else { return false }
    if let code = quantity["code"] as? String, !accepted.contains(code) { return false }
    if let system = quantity["system"] as? String, system != "http://unitsofmeasure.org" {
      return false
    }
    return true
  }
  static func parsedDate(_ s: String) -> Date? {
    if s.count == 10 {
      let f = DateFormatter()
      f.locale = Locale(identifier: "en_US_POSIX")
      f.dateFormat = "yyyy-MM-dd"
      f.isLenient = false
      guard let date = f.date(from: s), f.string(from: date) == s else { return nil }
      return date
    }
    guard
      s.range(
        of:
          #"^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(?:[.][0-9]+)?(?:Z|[+-][0-9]{2}:[0-9]{2})$"#,
        options: .regularExpression) != nil, parsedDate(String(s.prefix(10))) != nil
    else { return nil }
    let f = ISO8601DateFormatter()
    if let d = f.date(from: s) { return d }
    f.formatOptions.insert(.withFractionalSeconds)
    return f.date(from: s)
  }
}
