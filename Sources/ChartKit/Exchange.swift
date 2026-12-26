import FHIRKit
import Foundation

public struct ImportBatch: Sendable {
  public let name: String
  public let birth: String
  public let member: UUID
  public let key: String
  public let events: [Entry]
  public let skipped: Int
  let baseline: Int
  public static let types = RecordKind.allCases.map(\.rawValue)
  public static func fetch(
    for person: Member, patient: String, resource: String, endpoint: String, bearer: String,
    sample: Bool
  ) async throws -> Self {
    let api = try sample ? FHIRClient.demo : FHIRClient(endpoint: endpoint, bearer: bearer)
    guard let kind = RecordKind(rawValue: resource), !patient.isEmpty else { throw Issue.invalid }
    let other = try await api.patient(patient)
    let key = api.base.appendingPathComponent("Patient").appendingPathComponent(other.id)
      .absoluteString
    guard other.active != false, other.birthDate == person.birth,
      person.link == nil || person.link == key
    else { throw Issue.patient }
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
        guard
          !["entered-in-error", "cancelled", "refuted", "superseded", "draft"].contains(
            row.status ?? ""),
          let d = row.date, let date = parsedDate(d)
        else {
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
        if let metric, metric.unit == row.unit, let value = row.quantity {
          e.kind = .measurement
          e.metric = metric
          e.value = value
        }
        e.source = resource + "/" + row.id
        guard let checked = try? e.validated() else {
          skipped += 1
          continue
        }
        events.append(checked)
      }
    } while next != nil
    return Self(
      name: other.name, birth: person.birth, member: person.id, key: key, events: events,
      skipped: skipped, baseline: person.history.count)
  }
  static func parsedDate(_ s: String) -> Date? {
    if s.count == 10 {
      let f = DateFormatter()
      f.locale = Locale(identifier: "en_US_POSIX")
      f.dateFormat = "yyyy-MM-dd"
      f.isLenient = false
      return f.date(from: s)
    }
    let f = ISO8601DateFormatter()
    if let d = f.date(from: s) { return d }
    f.formatOptions.insert(.withFractionalSeconds)
    return f.date(from: s)
  }
}
