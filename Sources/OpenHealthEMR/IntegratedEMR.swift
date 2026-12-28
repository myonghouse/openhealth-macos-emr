import Foundation
import Observation

// This is the non-FHIR JSON boundary of the Protobuf gRPC gateway.
// No local chart data is serialized; only explicitly entered server fields are sent.
enum ServerRecordKind: String, CaseIterable, Codable, Identifiable {
  case patient = "PATIENT", appointment = "APPOINTMENT", vital = "VITAL"
  case problem = "PROBLEM", allergy = "ALLERGY", medication = "MEDICATION", soap = "SOAP"
  case immunization = "IMMUNIZATION", procedure = "PROCEDURE", goal = "GOAL", device = "DEVICE"
  case familyHistory = "FAMILY_HISTORY", socialHistory = "SOCIAL_HISTORY", careTeam = "CARE_TEAM"
  case directive = "DIRECTIVE", prescription = "PRESCRIPTION", lab = "LAB", imaging = "IMAGING"
  case referral = "REFERRAL", followUp = "FOLLOW_UP", consent = "CONSENT", message = "MESSAGE"
  case admission = "ADMISSION", nursing = "NURSING", medicationAdministration = "MEDICATION_ADMINISTRATION"
  case reconciliation = "RECONCILIATION", custom = "CUSTOM"
  var id: String { rawValue }
  var label: String {
    let ko: String
    switch self {
    case .patient: ko = "환자"
    case .appointment: ko = "예약"
    case .vital: ko = "활력징후"
    case .problem: ko = "문제"
    case .allergy: ko = "알레르기"
    case .medication: ko = "약물"
    case .soap: ko = "SOAP 진료기록"
    case .immunization: ko = "예방접종"
    case .procedure: ko = "처치"
    case .goal: ko = "목표"
    case .device: ko = "의료기기"
    case .familyHistory: ko = "가족력"
    case .socialHistory: ko = "사회력"
    case .careTeam: ko = "진료팀"
    case .directive: ko = "사전의향"
    case .prescription: ko = "처방"
    case .lab: ko = "검사"
    case .imaging: ko = "영상"
    case .referral: ko = "의뢰"
    case .followUp: ko = "추적관찰"
    case .consent: ko = "동의"
    case .message: ko = "메시지"
    case .admission: ko = "입원"
    case .nursing: ko = "간호"
    case .medicationAdministration: ko = "투약"
    case .reconciliation: ko = "약물조정"
    case .custom: ko = "사용자 정의"
    }
    return t(rawValue.replacingOccurrences(of: "_", with: " "), ko)
  }
  var requiredFields: [String] {
    switch self {
    case .soap: return ["subjective", "objective", "assessment", "plan"]
    case .vital: return ["value", "unit"]
    case .appointment: return ["start", "clinician"]
    case .prescription: return ["dose", "route"]
    case .custom: return ["type"]
    default: return []
    }
  }
}

enum ServerRecordAction: String, Codable, CaseIterable, Identifiable {
  case update = "UPDATE", reschedule = "RESCHEDULE", noShow = "NO_SHOW", revoke = "REVOKE"
  case create = "CREATE", checkIn = "CHECK_IN", start = "START", complete = "COMPLETE"
  case finalize = "FINALIZE", addendum = "ADDENDUM", report = "REPORT"
  case acknowledge = "ACKNOWLEDGE", amend = "AMEND", cancel = "CANCEL", discharge = "DISCHARGE"
  var id: String { rawValue }
  var requiresNote: Bool { [.addendum, .amend, .report, .cancel].contains(self) }
  var label: String {
    switch self {
    case .update: return t("Updated", "수정")
    case .reschedule: return t("Rescheduled", "예약 변경")
    case .noShow: return t("No show", "미방문")
    case .revoke: return t("Revoke", "철회")
    case .create: return t("Create", "생성")
    case .checkIn: return t("Check in", "접수")
    case .start: return t("Start", "시작")
    case .complete: return t("Complete", "완료")
    case .finalize: return t("Finalize", "확정")
    case .addendum: return t("Addendum", "추가기록")
    case .report: return t("Report", "결과보고")
    case .acknowledge: return t("Acknowledge", "결과확인")
    case .amend: return t("Amend", "정정보고")
    case .cancel: return t("Cancel", "취소")
    case .discharge: return t("Discharge", "퇴원")
    }
  }
}

struct ServerEMREvent: Codable, Equatable, Identifiable {
  let version: Int
  let requestId: UUID
  let recordId: UUID
  let kind: ServerRecordKind
  let action: ServerRecordAction
  let fields: [String: String]
  let actor: String
  let recordedAt: String
  var id: Int { version }
}

struct ServerEMRChart: Decodable {
  let patientId: String
  let version: Int
  let events: [ServerEMREvent]
  enum CodingKeys: String, CodingKey { case patientId, version, events }
  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    patientId = try container.decode(String.self, forKey: .patientId)
    version = try container.decode(Int.self, forKey: .version)
    events = try container.decodeIfPresent([ServerEMREvent].self, forKey: .events) ?? []
  }
}

struct ServerEMRAppend: Encodable {
  let patientId: String
  let expectedVersion: Int
  let requestId: UUID
  let kind: ServerRecordKind
  let action: ServerRecordAction
  let recordId: UUID
  let fields: [String: String]
}

struct ServerEMRRecord: Identifiable {
  let id: UUID
  let kind: ServerRecordKind
  var fields: [String: String]
  var action: ServerRecordAction
  var transitions: [ServerRecordAction] {
    switch (kind, action) {
    case (.appointment, .create), (.appointment, .reschedule): return [.checkIn, .reschedule, .cancel, .noShow]
    case (.appointment, .checkIn): return [.start, .cancel]
    case (.appointment, .start): return [.complete]
    case (.consent, .create): return [.revoke]
    case (.prescription, .create): return [.cancel]
    case (.soap, .create), (.soap, .update): return [.finalize]
    case (.soap, .finalize), (.soap, .addendum): return [.addendum]
    case (.lab, .create), (.imaging, .create): return [.report, .cancel]
    case (.lab, .report), (.imaging, .report), (.lab, .amend), (.imaging, .amend):
      return [.acknowledge]
    case (.lab, .acknowledge), (.imaging, .acknowledge): return [.amend]
    case (.referral, .create), (.followUp, .create): return [.complete, .cancel]
    case (.goal, .create), (.goal, .update): return [.complete]
    case (.admission, .create): return [.discharge]
    default: return []
    }
  }
  static func chart(_ events: [ServerEMREvent]) -> [ServerEMRRecord] {
    var records: [UUID: ServerEMRRecord] = [:]
    var order: [UUID] = []
    for event in events.sorted(by: { $0.version < $1.version }) {
      if event.action == .create {
        records[event.recordId] = .init(
          id: event.recordId, kind: event.kind, fields: event.fields, action: event.action)
        order.append(event.recordId)
      } else if var record = records[event.recordId] {
        if event.action == .update { record.fields = event.fields }
        else { record.fields.merge(event.fields) { _, new in new } }
        record.action = event.action
        records[event.recordId] = record
      }
    }
    return order.compactMap { records[$0] }
  }
}

enum ServerEMRError: Error { case invalid, conflict, failed }

struct ServerEMRPolicy {
  static func endpoint(_ text: String) throws -> URL {
    guard let components = URLComponents(string: text), let scheme = components.scheme?.lowercased(),
      let host = components.host?.lowercased(), !host.isEmpty,
      components.user == nil, components.password == nil,
      components.query == nil, components.fragment == nil,
      components.path.isEmpty || components.path == "/",
      components.port.map({ (1...65535).contains($0) }) ?? true,
      scheme == "https" || (scheme == "http" && ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)),
      let url = components.url
    else { throw ServerEMRError.invalid }
    return url
  }
  static func fields(kind: ServerRecordKind, action: ServerRecordAction, values: [String: String]) throws -> [String: String] {
    if action == .reschedule {
      guard kind == .appointment else { throw ServerEMRError.invalid }
      let visit = try fields(kind: kind, action: .create, values: values.merging(["title": "Reschedule"]) { _, v in v })
      return visit.filter { $0.key == "start" || $0.key == "clinician" }
    }
    if action != .create {
      if !action.requiresNote { return [:] }
      guard let note = values["note"], !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      else { throw ServerEMRError.invalid }
      return ["note": note]
    }
    let required = ["title"] + kind.requiredFields
    guard required.allSatisfy({ !(values[$0] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
    else { throw ServerEMRError.invalid }
    if kind == .appointment {
      let instant = values["start"] ?? ""
      let formatter = ISO8601DateFormatter()
      formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
      guard instant.range(of: #":00(?:\.0+)?Z$"#, options: .regularExpression) != nil,
        formatter.date(from: instant) != nil || ISO8601DateFormatter().date(from: instant) != nil
      else { throw ServerEMRError.invalid }
    }
    if kind == .vital && Double(values["value"] ?? "")?.isFinite != true { throw ServerEMRError.invalid }
    if kind == .prescription && values["reviewed"] != "true" { throw ServerEMRError.invalid }
    var result = values.filter { (required + ["note"]).contains($0.key) && !$0.value.isEmpty }
    if kind == .custom, let raw = values["_extra"], !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      guard let extra = try? JSONDecoder().decode([String: String].self, from: Data(raw.utf8)),
        extra.count <= 37, extra.allSatisfy({ key, value in
          key.range(of: "^[A-Za-z][A-Za-z0-9_]{0,63}$", options: .regularExpression) != nil &&
          !["title", "type", "note"].contains(key) && value.utf16.count <= 8192 && !value.contains("\0")
        }) else { throw ServerEMRError.invalid }
      result.merge(extra) { old, _ in old }
    }
    if kind == .prescription { result["reviewed"] = "true" }
    return result
  }
}

final class ServerEMRNoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
  func urlSession(_ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void) {
    completionHandler(nil)
  }
}

@MainActor protocol ServerEMRGateway: AnyObject {
  func cancel()
  func post(_ path: String, body: Data, endpoint: URL, token: String) async throws -> ServerEMRChart
  func deskPost(_ path: String, body: Data, endpoint: URL, token: String) async throws -> DeskReply
}

@MainActor final class ServerEMRTransport: ServerEMRGateway {
  private let session: URLSession
  init() {
    let config = URLSessionConfiguration.ephemeral
    config.urlCache = nil
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.httpShouldSetCookies = false
    config.requestCachePolicy = .reloadIgnoringLocalCacheData
    config.timeoutIntervalForRequest = 30
    session = URLSession(configuration: config, delegate: ServerEMRNoRedirect(), delegateQueue: nil)
  }
  func cancel() { session.invalidateAndCancel() }
  func post(_ path: String, body: Data, endpoint: URL, token: String) async throws -> ServerEMRChart {
    return try JSONDecoder().decode(ServerEMRChart.self,
      from: await send(path, body: body, endpoint: endpoint, token: token))
  }
  func deskPost(_ path: String, body: Data, endpoint: URL, token: String) async throws -> DeskReply {
    return try JSONDecoder().decode(DeskReply.self,
      from: await send("desk/" + path, body: body, endpoint: endpoint, token: token))
  }
  private func send(_ path: String, body: Data, endpoint: URL, token: String) async throws -> Data {
    var request = URLRequest(url: endpoint.appendingPathComponent("api/emr/v1/" + path))
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
    request.httpBody = body
    let (data, response) = try await session.data(for: request)
    guard let response = response as? HTTPURLResponse else { throw ServerEMRError.failed }
    if response.statusCode == 409 { throw ServerEMRError.conflict }
    guard response.statusCode == 200 else { throw ServerEMRError.failed }
    return data
  }
}

@MainActor @Observable final class IntegratedEMRSession {
  var server = ""
  var token = ""
  var patientID = ""
  var reenteredID = ""
  var identityConfirmed = false
  private(set) var verifiedLocalID: UUID?
  private(set) var verifiedPatientID: String?
  private(set) var version: Int?
  private(set) var events: [ServerEMREvent] = []
  private(set) var busy = false
  private(set) var needsRefresh = false
  private(set) var message: String?
  private(set) var desk: DeskReply?
  private(set) var deskNeedsRefresh = false
  private(set) var deskMessage: String?
  private var deskGeneration = UUID()
  private var generation = UUID()
  private var transport: (any ServerEMRGateway)?
  private let transportFactory: @MainActor () -> any ServerEMRGateway
  init(transportFactory: (@MainActor () -> any ServerEMRGateway)? = nil) {
    self.transportFactory = transportFactory ?? { ServerEMRTransport() }
  }
  var records: [ServerEMRRecord] { ServerEMRRecord.chart(events) }
  var canConfirm: Bool {
    !patientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && patientID == patientID.trimmingCharacters(in: .whitespacesAndNewlines)
      && patientID == reenteredID && identityConfirmed && !token.isEmpty
      && !token.contains(where: { $0.isWhitespace }) && (try? ServerEMRPolicy.endpoint(server)) != nil
  }
  func confirm(localID: UUID, allowed: Bool) {
    guard allowed, canConfirm, !busy, verifiedLocalID == nil else { return }
    verifiedLocalID = localID
    verifiedPatientID = patientID
    message = nil
  }
  func clear() {
    generation = UUID()
    clearDesk()
    transport?.cancel()
    transport = nil
    server = ""
    token = ""
    patientID = ""
    reenteredID = ""
    identityConfirmed = false
    verifiedLocalID = nil
    verifiedPatientID = nil
    version = nil
    events = []
    busy = false
    needsRefresh = false
    message = nil
  }
  func statement(_ receipt: UUID, payer: String, localID: UUID, allowed: Bool) async -> DeskReply? {
    guard permitted(localID: localID, allowed: allowed), !busy, let patient = verifiedPatientID,
      desk?.payerId == payer, let transport, let endpoint = try? ServerEMRPolicy.endpoint(server) else { return nil }
    let ticket = deskGeneration
    busy = true
    defer { busy = false }
    do {
      let body = try JSONEncoder().encode(["patientId":patient, "payerId":payer, "receiptId":receipt.uuidString])
      let result = try await transport.deskPost("read", body: body, endpoint: endpoint, token: token)
      guard ticket == deskGeneration, result.patientId == patient, result.payerId == payer,
        result.validHistory(), result.events.last?.operation == "RECEIPT", result.events.last?.requestId == receipt else { return nil }
      return result
    } catch {
      if ticket == deskGeneration { deskMessage = t("Statement unavailable", "명세서를 조회하지 못했습니다") }
      return nil
    }
  }
  func clearDesk() {
    deskGeneration = UUID()
    desk = nil
    deskNeedsRefresh = false
    deskMessage = nil
  }
  func readDesk(payerID: String, localID: UUID, allowed: Bool) async {
    guard permitted(localID: localID, allowed: allowed), !busy,
      !payerID.isEmpty, payerID == payerID.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
    struct Read: Encodable { let patientId: String; let payerId: String }
    if desk?.payerId != payerID { clearDesk() }
    _ = await performDesk(path: "read", body: Read(patientId: patientID, payerId: payerID), payerID: payerID)
  }
  func appendDesk(payerID: String, localID: UUID, allowed: Bool, visitID: UUID,
    operation: String, values: [String: String]) async -> Bool {
    guard permitted(localID: localID, allowed: allowed), !busy, !deskNeedsRefresh,
      let desk, desk.payerId == payerID,
      DeskPolicy.allows(operation, visit: desk.visits.first { $0.id == visitID }),
      operation != "OPEN" || !desk.visits.contains(where: { $0.id == visitID }),
      let fields = try? DeskPolicy.fields(operation, values: values, events: desk.events, visitID: visitID)
    else { return false }
    return await performDesk(path: "append", body: DeskAppend(patientId: patientID,
      payerId: payerID, visitId: visitID, expectedVersion: desk.version, requestId: UUID(),
      operation: operation, fields: fields), payerID: payerID)
  }
  private func performDesk<T: Encodable>(path: String, body: T, payerID: String) async -> Bool {
    guard let endpoint = try? ServerEMRPolicy.endpoint(server), let verifiedPatientID else { return false }
    let ticket = generation
    let deskTicket = deskGeneration
    if transport == nil { transport = transportFactory() }
    guard let transport else { return false }
    busy = true
    deskMessage = nil
    defer { if generation == ticket { busy = false } }
    do {
      let reply = try await transport.deskPost(path, body: JSONEncoder().encode(body), endpoint: endpoint, token: token)
      guard generation == ticket, deskGeneration == deskTicket else { return false }
      guard reply.patientId == verifiedPatientID, reply.payerId == payerID,
        reply.version >= (desk?.version ?? 0), reply.validHistory(command: body as? DeskAppend)
      else { throw ServerEMRError.failed }
      desk = reply
      deskNeedsRefresh = false
      return true
    } catch {
      guard generation == ticket, deskGeneration == deskTicket else { return false }
      deskNeedsRefresh = true
      if case ServerEMRError.conflict = error {
        deskMessage = t("Desk changed (409). Refresh manually; do not retry automatically.", "원무 변경 충돌(409). 직접 새로고침하세요. 자동 재시도하지 않습니다.")
      } else {
        deskMessage = t("Desk request failed. Verify access and refresh manually before writing.", "원무 요청 실패. 접근 권한 확인 후 직접 새로고침하세요.")
      }
      return false
    }
  }
  private func permitted(localID: UUID, allowed: Bool) -> Bool {
    allowed && verifiedLocalID == localID && verifiedPatientID == patientID && canConfirm
  }
  func read(localID: UUID, allowed: Bool) async {
    guard permitted(localID: localID, allowed: allowed), !busy else { return }
    struct Read: Encodable { let patientId: String }
    await perform(path: "read", body: Read(patientId: patientID), reading: true)
  }
  func append(localID: UUID, allowed: Bool, recordID: UUID, kind: ServerRecordKind,
    action: ServerRecordAction, values: [String: String]) async -> Bool {
    guard permitted(localID: localID, allowed: allowed), !busy, !needsRefresh, let version,
      let fields = try? ServerEMRPolicy.fields(kind: kind, action: action, values: values)
    else { return false }
    if action == .create {
      guard !records.contains(where: { $0.id == recordID }) else { return false }
    } else {
      guard records.contains(where: { $0.id == recordID && $0.kind == kind && $0.transitions.contains(action) })
      else { return false }
    }
    return await perform(path: "append", body: ServerEMRAppend(patientId: patientID,
      expectedVersion: version, requestId: UUID(), kind: kind, action: action,
      recordId: recordID, fields: fields), reading: false)
  }
  @discardableResult private func perform<T: Encodable>(path: String, body: T, reading: Bool) async -> Bool {
    guard let endpoint = try? ServerEMRPolicy.endpoint(server), let verifiedPatientID else { return false }
    let ticket = generation
    if transport == nil { transport = transportFactory() }
    guard let transport else { return false }
    busy = true
    message = nil
    defer { if generation == ticket { busy = false } }
    do {
      let reply = try await transport.post(
        path, body: JSONEncoder().encode(body), endpoint: endpoint, token: token)
      guard generation == ticket else { return false }
      guard reply.patientId == verifiedPatientID, reply.version >= (version ?? 0),
        Set(reply.events.map(\.version)).count == reply.events.count,
        reply.events.allSatisfy({ $0.version > 0 && $0.version <= reply.version })
      else { throw ServerEMRError.failed }
      if reading {
        events = reply.events.sorted { $0.version < $1.version }
      } else {
        var combined = Dictionary(uniqueKeysWithValues: events.map { ($0.version, $0) })
        for event in reply.events { combined[event.version] = event }
        events = combined.values.sorted { $0.version < $1.version }
      }
      version = reply.version
      needsRefresh = false
      return true
    } catch {
      guard generation == ticket else { return false }
      needsRefresh = true
      if case ServerEMRError.conflict = error {
        message = t("The chart changed. Refresh manually before writing again.", "차트가 변경되었습니다. 직접 새로고침한 후 기록하세요.")
      } else {
        message = t("Request failed. Refresh manually before writing. Check server access and authorization.", "요청에 실패했습니다. 서버 접근 권한을 확인하고 직접 새로고침하세요.")
      }
      return false
    }
  }
}
