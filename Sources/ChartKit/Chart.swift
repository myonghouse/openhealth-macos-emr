import Foundation

public enum Issue: Error { case invalid, conflict, locked, limit, patient, truncated }
public enum Kind: String, CaseIterable, Codable, Sendable {
  case visit, measurement, medication, allergy, problem, followUp, imaging, report
  case immunization, procedure, goal, device, familyHistory, socialHistory, careTeam, advanceDirective
}
public enum Metric: String, CaseIterable, Codable, Sendable {
  case pulse, weight, systolic, diastolic, temperature, saturation, glucose
  public var unit: String {
    switch self {
    case .pulse: return "bpm"
    case .weight: return "kg"
    case .systolic, .diastolic: return "mmHg"
    case .temperature: return "°C"
    case .saturation: return "%"
    case .glucose: return "mg/dL"
    }
  }
}
public struct VisitNote: Codable, Equatable, Sendable {
  public var subjective = "", objective = "", assessment = "", plan = ""
  public init() {}
  public var fields: [String] { [subjective, objective, assessment, plan] }
}
public struct Entry: Codable, Identifiable, Equatable, Sendable {
  public var id = UUID()
  public var kind: Kind
  public var title: String
  public var note: String
  public var date: Date
  public var metric: Metric?
  public var value: Double?
  public var visit: VisitNote?
  public var closed = false
  public var source: String?
  public internal(set) var clinicalID: UUID?
  public var recorded = Date()
  public init(
    _ kind: Kind, _ title: String, _ note: String = "", date: Date = Date(), metric: Metric? = nil,
    value: Double? = nil
  ) {
    self.kind = kind
    self.title = title
    self.note = note
    self.date = date
    self.metric = metric
    self.value = value
  }
  public func matches(_ query: String) -> Bool {
    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
    return term.isEmpty
      || ([title, note, source ?? ""] + (visit?.fields ?? [])).contains {
        $0.localizedCaseInsensitiveContains(term)
      }
  }
  public func validated() throws -> Self {
    var e = self
    e.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard date.timeIntervalSinceReferenceDate.isFinite, !e.title.isEmpty, e.title.count <= 240,
      note.utf8.count <= 32_768,
      kind == .followUp || date <= Date().addingTimeInterval(60)
    else { throw Issue.invalid }
    if let visit {
      guard kind == .visit, visit.fields.reduce(0, { $0 + $1.utf8.count }) <= 32_768 else {
        throw Issue.invalid
      }
    }
    if kind == .measurement {
      guard let m = metric, let v = value, v.isFinite, v > 0, v <= 100000,
        m != .saturation || v <= 100
      else { throw Issue.invalid }
    } else if metric != nil || value != nil {
      throw Issue.invalid
    }
    return e
  }
}
public struct Member: Codable, Identifiable, Equatable, Sendable {
  public let id: UUID
  public var name: String
  public var relation: String
  public var birth: String
  public var contact: String
  public var tint: Int
  public fileprivate(set) var link: String?
  public internal(set) var clinical: ClinicalChart?
  public var records: ClinicalChart { clinical ?? ClinicalChart() }
  public var mrn: String { records.mrn.isEmpty ? String(id.uuidString.prefix(8)) : records.mrn }
  public internal(set) var history: [Entry] = []
  public init(
    _ name: String, _ relation: String, birth: String = "", contact: String = "", tint: Int = 0
  ) {
    id = UUID()
    self.name = name
    self.relation = relation
    self.birth = birth
    self.contact = contact
    self.tint = max(0, tint)
  }
  public var entries: [Entry] {
    var seen = Set<UUID>()
    return history.reversed().filter { seen.insert($0.id).inserted }.sorted { $0.date > $1.date }
  }
  public func active(_ kind: Kind) -> [Entry] { entries.filter { $0.kind == kind && !$0.closed } }
  public func readings(_ metric: Metric) -> [Entry] {
    active(.measurement).filter { $0.metric == metric }.reversed()
  }
  public static func validBirth(_ value: String) -> Bool {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd"
    f.isLenient = false
    guard let day = f.date(from: value), day <= Date() else { return false }
    return f.string(from: day) == value
  }
}
public struct Household: Codable, Equatable, Sendable {
  public internal(set) var members: [Member] = []
  public init() {}
  public subscript(_ id: UUID?) -> Member? { members.first { $0.id == id } }
  public mutating func register(_ person: Member) throws {
    var p = person
    p.name = p.name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard p.tint >= 0, !p.name.isEmpty, p.name.count <= 100, p.relation.count <= 60,
      p.contact.count <= 200,
      Member.validBirth(p.birth), members.count < 10000, self[p.id] == nil,
      !members.contains(where: { $0.mrn == p.mrn }), p.history.isEmpty,
      p.link == nil, p.clinical == nil
    else { throw Issue.invalid }
    members.append(p)
  }
  public mutating func update(
    id: UUID, name: String, relation: String, birth: String, contact: String
  ) throws {
    let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let n = members.firstIndex(where: { $0.id == id }), !clean.isEmpty, clean.count <= 100,
      relation.count <= 60,
      contact.count <= 200, Member.validBirth(birth),
      members[n].link == nil || members[n].birth == birth
    else { throw Issue.invalid }
    members[n].name = clean
    members[n].relation = relation
    members[n].birth = birth
    members[n].contact = contact
  }
  public mutating func save(_ e: Entry, for id: UUID, expecting prior: Entry? = nil) throws {
    var fresh = try e.validated()
    guard let index = members.firstIndex(where: { $0.id == id }), e.source == nil,
      e.clinicalID == nil,
      !members.contains(where: { $0.id != id && $0.history.contains { $0.id == e.id } })
    else { throw Issue.patient }
    let last = members[index].history.last { $0.id == fresh.id }
    guard last == prior,
      prior == nil
        || (prior?.kind == fresh.kind && prior?.source == nil && prior?.clinicalID == nil)
    else {
      throw Issue.conflict
    }
    if let prior {
      fresh.recorded = prior.recorded
      if prior == fresh { return }
    }
    fresh.recorded = Date()
    members[index].history.append(fresh)
  }
  public mutating func merge(_ batch: ImportBatch, into id: UUID, confirming patientID: String = "")
    throws
  {
    guard batch.acceptsConfirmation(patientID), !batch.key.isEmpty, id == batch.member,
      let idx = members.firstIndex(where: { $0.id == id }),
      members[idx].birth == batch.birth, members[idx].link == nil || members[idx].link == batch.key,
      !members.contains(where: { $0.id != id && $0.link == batch.key }), !batch.events.isEmpty
    else { throw Issue.patient }
    guard members[idx] == batch.baseline else { throw Issue.conflict }
    var person = members[idx]
    person.link = batch.key
    var known = [String: Entry]()
    for item in person.entries {
      guard let source = item.source else { continue }
      guard known.updateValue(item, forKey: source) == nil else { throw Issue.conflict }
    }
    var ids = Set(members.flatMap { $0.history.map(\.id) })
    var sources = Set<String>()
    for candidate in batch.events {
      var row = try candidate.validated()
      guard let key = row.source, !key.isEmpty, sources.insert(key).inserted else {
        throw Issue.invalid
      }
      if let old = known[key] {
        row.id = old.id
        row.recorded = old.recorded
        if old == row { continue }
        row.recorded = Date()
      } else if !ids.insert(row.id).inserted {
        throw Issue.conflict
      }
      person.history.append(row)
      known[key] = row
    }
    members[idx] = person
  }
}
