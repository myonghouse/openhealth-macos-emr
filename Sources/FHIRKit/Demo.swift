import Foundation

// Entirely fictional. The demo uses the same request and response path as the live client.
enum Demo {
  static let names = [
    "Mina Park", "Alex Morgan", "Daniel Kim", "Erin Brooks", "Hana Lee", "James Carter", "Jia Chen",
    "Julian Price", "Kai Brooks", "Leah Davis", "Noah Bennett", "Olivia Park", "Sofia Allen",
    "Theo Wilson", "Yuna Choi",
  ]
  static let korean = [
    "박민아", "김도윤", "이서준", "정수빈", "윤하나", "최지호", "한지원", "신지훈", "김태훈", "이예린", "서민호", "박서윤", "송은지",
    "김민준", "최유나",
  ]
  static let ko = Locale.preferredLanguages.first?.hasPrefix("ko") == true
  static func patient(_ i: Int) -> Object {
    let key = String(1042 + i)
    let female = [0, 3, 4, 6, 9, 11, 12, 14].contains(i)
    let year = 1992 - (i * 7) % 42
    let dob = String(format: "%d-%02d-%02d", year, (i + 3) % 12 + 1, (i * 7 + 15) % 28 + 1)
    return [
      "resourceType": "Patient", "id": "demo-" + key,
      "meta": ["lastUpdated": "2026-10-16T08:00:00Z"],
      "active": true, "name": [["use": "official", "text": (ko ? korean : names)[i]]],
      "birthDate": dob, "gender": female ? "female" : "male",
      "identifier": [["system": "https://example.org/mrn", "value": "OH-" + key]],
      "telecom": [
        ["system": "phone", "value": "+1 202 555 01" + String(format: "%02d", i + 10)],
        ["system": "email", "value": "patient" + key + "@example.org"],
      ],
      "address": [
        [
          "text": ko
            ? "서울특별시 예시구 새봄로 " + String(i + 15) : String(i + 15) + " Example Street, Seattle"
        ]
      ],
    ]
  }
  static func records(_ kind: RecordKind, id: String) -> [Object] {
    let offset = (Int(id.suffix(2)) ?? 42) - 42
    let base: Object = [kind.patientField: ["reference": "Patient/" + id], "resourceType": kind.rawValue]
    if kind == .observation {
      let metrics: [(String, String, String, [Double])] = [
        (
          "8867-4", ko ? "심박수" : "Heart rate", "bpm",
          [72, 76, 71, 74, 70, 72, 68, 71, 70, 73, 71, 72]
        ),
        (
          "29463-7", ko ? "체중" : "Body weight", "kg",
          [62.5, 62.6, 62.9, 62.6, 63.1, 63.0, 63.3, 63.1, 63.5, 63.2, 63.6, 63.8]
        ),
        (
          "2708-6", ko ? "산소포화도" : "Oxygen saturation", "%",
          [98, 99, 98, 97, 98, 98, 99, 98, 99, 97, 98, 98]
        ),
      ]
      var rows = [Object]()
      for j in 0..<12 {
        for (code, name, unit, values) in metrics {
          var row = base
          row["id"] = "sample-" + id + "-" + code + "-" + String(j)
          row["code"] = [
            "text": name,
            "coding": [["code": code, "system": "http://loinc.org", "display": name]],
          ]
          row["status"] = "final"
          let month = (21 - j) % 12 + 1
          row["effectiveDateTime"] = String(format: "%d-%02d-16", j < 10 ? 2026 : 2025, month)
          let v = values[j] + Double(unit == "%" ? 0 : offset)
          row["valueQuantity"] = ["value": v, "unit": unit] as Object
          rows.append(row)
        }
      }
      return rows
    }
    let entries: [String]
    switch kind {
    case .report: entries = ko ? ["일반 혈액 검사", "간 기능 검사"] : ["Complete blood count", "Liver panel"]
    case .condition: entries = ko ? ["계절성 비염"] : ["Seasonal rhinitis"]
    case .encounter:
      entries = ko ? ["외래 방문", "건강 검진"] : ["Outpatient visit", "Annual examination"]
    case .imaging:
      entries = ko ? ["흉부 X선", "복부 초음파"] : ["Chest radiograph", "Abdominal ultrasound"]
    case .allergy: entries = ko ? ["꽃가루"] : ["Pollen"]
    case .service: entries = ko ? ["혈액 검사 의뢰"] : ["Blood test request"]
    case .medication: entries = ko ? ["세티리진"] : ["Cetirizine"]
    default: entries = []
    }
    return entries.enumerated().map { index, title in
      var r = base
      r["id"] = kind.rawValue + "-" + id + "-" + String(index)
      let date = index == 0 ? "2026-10-16" : "2026-07-06"
      switch kind {
      case .service:
        r["code"] = ["text": title]
        r["authoredOn"] = date
        r["status"] = "active"
        r["intent"] = "order"
      case .condition, .allergy:
        r["code"] = ["text": title]
        r["clinicalStatus"] = ["text": "active"]
        r["recordedDate"] = date
      case .imaging:
        r["description"] = title
        r["started"] = date
        r["status"] = "available"
      case .encounter:
        r["type"] = [["text": title]]
        r["class"] = ["code": "AMB"]
        r["period"] = ["start": date]
        r["status"] = "finished"
      case .medication:
        r["medicationCodeableConcept"] = ["text": title]
        r["authoredOn"] = date
        r["status"] = "active"
        r["intent"] = "order"
      default:
        r["code"] = ["text": title]
        r["status"] = "final"
        r["effectiveDateTime"] = date
      }
      return r
    }
  }
  static func respond(_ request: URLRequest) throws -> (Data, Int) {
    guard let url = request.url, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
    else { throw FHIRFailure.endpoint }
    func json(_ object: Object) throws -> (Data, Int) {
      (try JSONSerialization.data(withJSONObject: object), 200)
    }
    func param(_ name: String) -> String? { parts.queryItems?.first { $0.name == name }?.value }
    func bundle(_ rows: [Object], limit: Int) throws -> (Data, Int) {
      let start = max(0, min(rows.count, Int(param("_cursor") ?? "") ?? 0))
      let end = min(start + limit, rows.count)
      var data: Object = [
        "resourceType": "Bundle", "type": "searchset", "total": rows.count,
        "entry": rows[start..<end].map { ["resource": $0] },
      ]
      if end < rows.count {
        var next = parts
        next.queryItems =
          (parts.queryItems ?? []).filter { $0.name != "_cursor" } + [
            URLQueryItem(name: "_cursor", value: String(end))
          ]
        data["link"] = [["relation": "next", "url": next.string!]]
      }
      return try json(data)
    }
    switch url.lastPathComponent {
    case "metadata":
      let kinds: [Object] = RecordKind.allCases.map {
        [
          "type": $0.rawValue, "interaction": [["code": "search-type"]],
          "searchParam": [["name": RecordKind.patientSearch]],
        ]
      }
      return try json([
        "resourceType": "CapabilityStatement", "fhirVersion": FHIRR4.version, "rest": [["mode": "server", "resource": kinds]],
      ])
    case "Patient":
      let rows = names.indices.filter { i in
        if let name = param("name") {
          return [names[i], korean[i]].contains { $0.localizedCaseInsensitiveContains(name) }
        }
        if let identifier = param("identifier") { return identifier == "OH-" + String(1042 + i) }
        return true
      }.map(patient)
      return try bundle(rows, limit: 10)
    default:
      if let kind = RecordKind(rawValue: url.lastPathComponent), let id = param(RecordKind.patientSearch) {
        return try bundle(records(kind, id: id), limit: 60)
      }
      if let i = names.indices.first(where: { url.lastPathComponent == "demo-" + String(1042 + $0) }
      ) {
        return try json(patient(i))
      }
      return (Data(), 404)
    }
  }
}
