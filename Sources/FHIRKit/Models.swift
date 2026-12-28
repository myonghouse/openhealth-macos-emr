import Foundation

public enum SearchField: String, CaseIterable, Sendable {
  case name, identifier, id
}
public enum RecordKind: String, CaseIterable, Sendable {
  case observation = "Observation"
  case condition = "Condition"
  case medication = "MedicationRequest"
  case report = "DiagnosticReport"
  case imaging = "ImagingStudy"
  case encounter = "Encounter"
}
public enum FHIRFailure: Error, Equatable {
  case endpoint, invalidID, transport, denied, missing, unsupported, invalidData, mismatch, tooLarge
  case server(Int)
}

public struct Patient: Identifiable, Sendable {
  public let id: String
  public let name: String
  public let gender: String?
  public let birthDate: String?
  public let active: Bool?
  public let identifiers: [String]
  public let phone: String?
  public let email: String?
  public let address: String?
  public let updated: String?
  public let json: String
}

public struct ClinicalRecord: Identifiable, Sendable {
  public let id: String
  public let kind: RecordKind
  public let title: String
  public let code: String?
  public let system: String?
  public var series: [String?] { [system, code, unit] }
  public let date: String?
  public let status: String?
  public let value: String?
  public let quantity: Double?
  public let unit: String?
  public let json: String
}

public struct Page<Item: Sendable>: Sendable {
  public let items: [Item]
  public let total: Int?
  public let next: URL?
  let requestURL: URL?
  public init(items: [Item], total: Int? = nil, next: URL? = nil, requestURL: URL? = nil) {
    self.items = items
    self.total = total
    self.next = next
    self.requestURL = requestURL
  }
}

typealias Object = [String: Any]
extension Dictionary where Key == String, Value == Any {
  func text(_ key: String) -> String? {
    guard let value = self[key] as? String else { return nil }
    let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return cleaned.isEmpty ? nil : cleaned
  }
  func object(_ key: String) -> Object { self[key] as? Object ?? [:] }
  func rows(_ key: String) -> [Object] { self[key] as? [Object] ?? [] }
  func concept(_ key: String) -> String? {
    let item = object(key)
    return item.text("text") ?? item.rows("coding").first?.text("display")
      ?? item.rows("coding").first?.text("code")
  }
  func formatted() throws -> String {
    String(
      decoding: try JSONSerialization.data(
        withJSONObject: self, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
      as: UTF8.self)
  }
}

enum Decoder {
  static func validID(_ s: String) -> Bool {
    (1...64).contains(s.utf8.count)
      && s.utf8.allSatisfy {
        (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45
          || $0 == 46
      } && s != "." && s != ".."
  }
  static func patient(_ r: Object, expected: String? = nil) throws -> Patient {
    guard r["resourceType"] as? String == "Patient", let id = r["id"] as? String, validID(id) else {
      throw FHIRFailure.invalidData
    }
    guard expected == nil || expected == id else { throw FHIRFailure.mismatch }
    let names = r.rows("name")
    let name = names.first(where: { $0.text("use") == "official" }) ?? names.first ?? [:]
    let given = name["given"] as? [String] ?? []
    let parts = (given + [name.text("family")].compactMap { $0 }).joined(separator: " ")
    let contacts = r.rows("telecom")
    func contact(_ system: String) -> String? {
      contacts.first(where: { $0.text("system") == system })?.text("value")
    }
    let addr = r.rows("address").first ?? [:]
    let address =
      ((addr["line"] as? [String] ?? [])
      + ["city", "state", "postalCode", "country"].compactMap { addr.text($0) }).joined(
        separator: ", ")
    return Patient(
      id: id, name: name.text("text") ?? (parts.isEmpty ? id : parts), gender: r.text("gender"),
      birthDate: r.text("birthDate"), active: r["active"] as? Bool,
      identifiers: r.rows("identifier").compactMap { $0.text("value") }, phone: contact("phone"),
      email: contact("email"), address: addr.text("text") ?? (address.isEmpty ? nil : address),
      updated: r.object("meta").text("lastUpdated"), json: try r.formatted())
  }
  static func record(_ r: Object, kind: RecordKind, patientID: String, base: URL) throws
    -> ClinicalRecord
  {
    guard r.text("resourceType") == kind.rawValue, let id = r["id"] as? String, validID(id) else {
      throw FHIRFailure.invalidData
    }
    let subject = r.object("subject").text("reference")
    let reference = "Patient/" + patientID
    guard
      subject == reference
        || subject
          == base.appendingPathComponent("Patient").appendingPathComponent(patientID).absoluteString
    else { throw FHIRFailure.mismatch }
    let q = r.object("valueQuantity")
    let unit = q.text("unit") ?? q.text("code")
    let scalar = q["value"] as? NSNumber
    let amount = scalar.map {
      (q.text("comparator") ?? "") + $0.stringValue + (unit.map { " " + $0 } ?? "")
    }
    let title =
      r.concept("code") ?? r.concept("medicationCodeableConcept") ?? r.object("medicationReference")
      .text("display") ?? r.text("description") ?? r.rows("type").first?.text("text") ?? r.object(
        "class"
      ).text("display") ?? kind.rawValue
    let date =
      ["effectiveDateTime", "issued", "authoredOn", "recordedDate", "onsetDateTime", "started"]
      .compactMap { r.text($0) }.first ?? r.object("period").text("start")
      ?? r.object("effectivePeriod").text("start")
    return ClinicalRecord(
      id: id, kind: kind, title: title, code: r.object("code").rows("coding").first?.text("code"),
      system: r.object("code").rows("coding").first?.text("system"), date: date,
      status: r.text("status") ?? r.concept("clinicalStatus"),
      value: amount ?? r.text("valueString") ?? r.concept("valueCodeableConcept")
        ?? r.text("conclusion"),
      quantity: q.text("comparator") == nil
        && !["entered-in-error", "cancelled"].contains(r.text("status") ?? "")
        ? scalar?.doubleValue : nil, unit: unit, json: try r.formatted())
  }
}
