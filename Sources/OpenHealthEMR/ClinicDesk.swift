import AppKit
import Foundation
import SwiftUI

struct DeskVisit: Codable, Identifiable, Equatable {
  let visitId: UUID
  let serviceDate: String
  let stage: String
  let insurance: String
  let claim: String
  let gross: Int32
  let patientDue: Int32
  let benefit: Int32
  let nonCovered: Int32
  let paid: Int32
  let balance: Int32
  let receiptId: UUID?
  var id: UUID { visitId }
}
struct DeskEvent: Codable, Identifiable, Equatable {
  let requestId: UUID
  let visitId: UUID
  let version: Int
  let operation: String
  let fields: [String: String]
  let actor: String
  let recordedAt: String
  var id: UUID { requestId }
}
struct DeskDay: Decodable {
  let date, gross, patientDue, benefit, balance: String
  let netByMethod: [String:String]
}

struct DeskReply: Decodable {
  var days: [DeskDay]? = nil
  let patientId: String
  let payerId: String
  let version: Int
  let visits: [DeskVisit]
  let events: [DeskEvent]
}
struct DeskAppend: Encodable {
  let patientId: String
  let payerId: String
  let visitId: UUID
  let expectedVersion: Int
  let requestId: UUID
  let operation: String
  let fields: [String: String]
}
enum DeskPolicy {
  static let operations = ["OPEN", "START", "FINISH", "CLOSE", "REOPEN", "CANCEL", "COVERAGE", "CHARGE", "VOID", "PAYMENT", "REFUND", "RECEIPT", "REVIEW", "PREPARE", "RETURN"]
  static func label(_ name: String) -> String {
    let names = ["OPEN":"접수","START":"진료 시작","FINISH":"수납 대기","CLOSE":"마감","REOPEN":"재개","CANCEL":"취소",
      "COVERAGE":"보험 구분","CHARGE":"항목 추가","VOID":"항목 취소","PAYMENT":"수납","REFUND":"환불","RECEIPT":"영수증 발행",
      "REVIEW":"보험 검토","PREPARE":"내부 준비","RETURN":"보완","serviceDate":"진료일","department":"진료과","clinician":"담당자",
      "appointmentId":"예약 번호","reference":"보험 참조","reason":"사유","amount":"금액","code":"코드","label":"항목명",
      "quantity":"수량","unitPrice":"단가","nonCovered":"비급여","benefit":"보험 부담","diagnosis":"진단 코드","documentRef":"서류 참조"]
    return t(name, names[name] ?? name)
  }
  static func receiptLines(_ events: [DeskEvent], visitID: UUID, receipt: UUID) -> [String] {
    let rows = events.filter { $0.visitId == visitID }
    guard let issue = rows.first(where: { $0.requestId == receipt && $0.operation == "RECEIPT" }) else { return [] }
    let visible = rows.filter { $0.version < issue.version }
    let voided = Set(visible.filter { $0.operation == "VOID" }.compactMap { UUID(uuidString: $0.fields["targetId"] ?? "") })
    return visible.compactMap { row in
      let fields = row.fields
      switch row.operation {
      case "CHARGE" where !voided.contains(row.requestId):
        let item = [fields["code"], fields["label"]].compactMap { $0 }.joined(separator: " ")
        let units = (fields["quantity"] ?? "") + " × " + (fields["unitPrice"] ?? "")
        return item + " | " + units + " KRW | 보험부담 " + (fields["benefit"] ?? "") + " | 비급여 " + (fields["nonCovered"] ?? "")
      case "PAYMENT": return (fields["method"] ?? "") + " +" + (fields["amount"] ?? "") + " KRW"
      case "REFUND": return "Refund / 환불 −" + (fields["amount"] ?? "") + " KRW"
      default: return nil
      }
    }
  }

  static func keys(_ operation: String) -> [String] {
    switch operation {
    case "OPEN": return ["serviceDate", "department", "clinician", "appointmentId"]
    case "REOPEN", "CANCEL", "RETURN": return ["reason"]
    case "COVERAGE": return ["plan", "reference"]
    case "CHARGE": return ["code", "label", "quantity", "unitPrice", "benefit", "nonCovered"]
    case "VOID": return ["targetId", "reason"]
    case "PAYMENT": return ["amount", "method"]
    case "REFUND": return ["targetId", "amount", "reason"]
    case "REVIEW": return ["diagnosis", "documentRef"]
    default: return []
    }
  }
  static func allows(_ operation: String, visit: DeskVisit?) -> Bool {
    if operation == "OPEN" { return true }
    guard let visit else { return false }
    switch operation {
    case "START", "CANCEL": return visit.stage == "WAITING"
    case "FINISH": return visit.stage == "IN_VISIT"
    case "REOPEN": return visit.stage == "CLOSED"
    case "CHARGE", "VOID", "COVERAGE": return ["IN_VISIT", "CHECKOUT"].contains(visit.stage)
    case "CLOSE": return visit.stage == "CHECKOUT" && visit.balance == 0 && (visit.benefit == 0 || visit.claim == "PREPARED_LOCAL")
    case "RECEIPT": return visit.stage == "CHECKOUT" && visit.balance == 0 && visit.gross > 0
    case "REVIEW": return visit.stage == "CHECKOUT" && visit.benefit > 0 && ["NONE","RETURNED"].contains(visit.claim)
    case "PREPARE": return visit.stage == "CHECKOUT" && visit.claim == "REVIEWED"
    case "RETURN": return visit.stage == "CHECKOUT" && ["REVIEWED","PREPARED_LOCAL"].contains(visit.claim)
    default: return operations.contains(operation) && visit.stage == "CHECKOUT"
    }
  }
  static func fields(_ operation: String, values: [String: String], events: [DeskEvent], visitID: UUID) throws -> [String: String] {
    guard operations.contains(operation) else { throw ServerEMRError.invalid }
    let keys = keys(operation)
    guard keys.filter({ $0 != "appointmentId" }).allSatisfy({ !(values[$0] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { throw ServerEMRError.invalid }
    let fields = values.filter { keys.contains($0.key) && !$0.value.isEmpty }
    func amount(_ key: String, positive: Bool = false) throws -> Int64 {
      guard let raw = fields[key], raw.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int32(raw), value >= (positive ? 1 : 0) else { throw ServerEMRError.invalid }
      return Int64(value)
    }
    switch operation {
    case "OPEN":
      let format = DateFormatter(); format.locale = Locale(identifier: "en_US_POSIX"); format.timeZone = TimeZone(secondsFromGMT: 0); format.dateFormat = "yyyy-MM-dd"; format.isLenient = false
      guard let date = format.date(from: fields["serviceDate"] ?? ""),
        format.string(from: date) == fields["serviceDate"],
        fields["appointmentId"].map({ UUID(uuidString: $0) != nil }) ?? true
      else { throw ServerEMRError.invalid }
    case "COVERAGE":
      guard ["NHIS", "MEDICAL_AID", "PRIVATE", "SELF"].contains(fields["plan"] ?? "") else { throw ServerEMRError.invalid }
    case "CHARGE":
      let gross = try amount("quantity", positive: true) * amount("unitPrice", positive: true)
      let excluded = try amount("benefit") + amount("nonCovered")
      guard gross <= Int64(Int32.max), excluded <= gross else { throw ServerEMRError.invalid }
    case "PAYMENT":
      _ = try amount("amount", positive: true)
      guard ["CASH", "CARD", "TRANSFER"].contains(fields["method"] ?? "") else { throw ServerEMRError.invalid }
    case "VOID", "REFUND":
      guard let target = UUID(uuidString: fields["targetId"] ?? ""),
        events.contains(where: {
          $0.visitId == visitID && $0.requestId == target
            && $0.operation == (operation == "VOID" ? "CHARGE" : "PAYMENT")
        }) else { throw ServerEMRError.invalid }
      if operation == "REFUND" { _ = try amount("amount", positive: true) }
    default: break
    }
    return fields
  }
}

struct ClinicDeskView: View {
  let session: IntegratedEMRSession
  let localID: UUID
  let allowed: Bool
  @State private var payer = ""
  @State private var selected: UUID?
  @State private var newVisit = UUID()
  @State private var operation = "OPEN"
  @State private var values: [String: String] = [:]
  @State private var confirming = false
  private var visit: DeskVisit? { session.desk?.visits.first { $0.id == selected } }
  private var visitID: UUID { operation == "OPEN" ? newVisit : selected ?? newVisit }
  private var valid: Bool {
    DeskPolicy.allows(operation, visit: visit) && (try? DeskPolicy.fields(operation, values: values, events: session.desk?.events ?? [], visitID: visitID)) != nil
  }
  private func printStatement(desk: DeskReply, visit: DeskVisit, receipt: UUID) {
    let lines = DeskPolicy.receiptLines(desk.events, visitID: visit.id, receipt: receipt)
    guard !lines.isEmpty else { return }
    let heading = "INTERNAL ONLY / 내부 전용 — Statement / 명세서\n"
      + "Patient / 환자: \(desk.patientId)\nPayer / 납부자: \(desk.payerId)\n"
      + "Visit: \(visit.visitId) / \(visit.serviceDate)\nReceipt: \(receipt)\n"
    let totals = "\nKRW / 원\nGross / 총액: \(visit.gross)\nBenefit / 보험부담: \(visit.benefit)\n"
      + "Non-covered / 비급여: \(visit.nonCovered)\nPatient due / 환자부담: \(visit.patientDue)\n"
      + "Paid / 납부: \(visit.paid)\nBalance / 잔액: \(visit.balance)\n"
    let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 520, height: 720))
    text.string = heading + lines.joined(separator: "\n\n") + totals
    text.isVerticallyResizable = true
    text.isEditable = false
    text.font = NSFont.systemFont(ofSize: 11)
    text.sizeToFit()
    let operation = NSPrintOperation(view: text)
    operation.showsPrintPanel = true
    operation.showsProgressPanel = true
    operation.run()
  }
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        Text(t("Clinic desk • internal only • KRW", "원무 데스크 • 내부 전용 • 원")).font(.headline)
        Text(t("JWT emr.desk.read / emr.desk.write; emr_patients / emr_payers. Internal only; no claim delivery or real transactions.",
          "JWT emr.desk.read / emr.desk.write; emr_patients / emr_payers. 내부 전용; 청구 전송 및 실제 결제 없음.")).font(.caption)
        TextField(t("Explicit payer ID (never inferred from patient)", "별도 납부자 ID (환자에서 자동 입력하지 않음)"), text: $payer)
          .disabled(session.busy)
          .onChange(of: payer) { _, _ in session.clearDesk(); selected = nil; values = [:]; newVisit = UUID() }
        Button(t("Read / manually refresh desk", "원무 읽기 / 직접 새로고침")) {
          Task { await session.readDesk(payerID: payer, localID: localID, allowed: allowed) }
        }.disabled(session.busy || payer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        if let desk = session.desk, desk.payerId == payer {
          Text("v\(desk.version) • \(desk.patientId) • \(desk.payerId)").font(.caption)
          DisclosureGroup(t("Daily reconciliation (KST)", "일별 대사 (한국 시간)")) {
            ForEach(desk.days ?? [], id: \.date) { day in
              VStack(alignment: .leading) {
                Text(day.date).bold()
                Text(t("Service date • gross / insurer / patient / balance", "진료일 • 총액 / 보험부담 / 환자부담 / 미수"))
                Text([day.gross,day.benefit,day.patientDue,day.balance].joined(separator: " / ") + " KRW")
                Text(t("Net receipts", "순수납") + " • " + day.netByMethod.keys.sorted().map { $0 + " " + (day.netByMethod[$0] ?? "") }.joined(separator: " / "))
              }.font(.callout).monospacedDigit()
            }
          }
          Picker(t("Visit", "내원"), selection: $selected) {
            Text(t("Select visit", "내원 선택")).tag(Optional<UUID>.none)
            ForEach(desk.visits) { item in
              Text("\(item.serviceDate) • \(item.stage) • \(item.id.uuidString)").tag(Optional(item.id))
            }
          }.onChange(of: selected) { _, _ in
            values = [:]
            operation = DeskPolicy.operations.dropFirst().first { DeskPolicy.allows($0, visit: visit) } ?? "OPEN"
          }
          if let visit {
            Text("\(visit.stage) • \(visit.insurance) • \(visit.claim)")
            Text(t("Gross / benefit / non-covered / patient due / paid / balance (KRW)",
              "총액 / 보험부담 / 비급여 / 환자부담 / 납부 / 잔액 (원)"))
            Text("\(visit.gross) / \(visit.benefit) / \(visit.nonCovered) / \(visit.patientDue) / \(visit.paid) / \(visit.balance)")
            ForEach(desk.events.filter { $0.visitId == visit.id }) { event in
              VStack(alignment: .leading) {
                Text("\(event.operation) • \(event.requestId.uuidString)")
                Text("\(event.actor) • \(event.recordedAt)").font(.caption)
                if event.operation == "RECEIPT" {
                  Button(t("Reprint as issued", "발행 당시 명세서 재인쇄")) {
                    Task {
                      if let prior = await session.statement(event.requestId, payer: payer, localID: localID, allowed: allowed),
                         let row = prior.visits.first(where: { $0.id == visit.id && $0.receiptId == event.requestId }) {
                        printStatement(desk: prior, visit: row, receipt: event.requestId)
                      }
                    }
                  }.disabled(session.busy)
                }
                Text(event.fields.sorted(by: { $0.key < $1.key }).map { "\($0.key): \($0.value)" }.joined(separator: " • ")).font(.caption)
              }.textSelection(.enabled)
            }
            if let receipt = visit.receiptId {
              Text(t("Internal receipt", "내부 영수증") + " • " + receipt.uuidString).textSelection(.enabled)
              Button(t("Print current internal statement", "현재 내부 명세서 인쇄")) {
                printStatement(desk: desk, visit: visit, receipt: receipt)
              }
            }
          }
          Picker(t("Operation", "작업"), selection: $operation) {
            ForEach(DeskPolicy.operations.filter { DeskPolicy.allows($0, visit: visit) }, id: \.self) { Text(DeskPolicy.label($0)).tag($0) }
          }.onChange(of: operation) { _, _ in values = [:] }
          if operation == "OPEN" { Text(t("New visit", "신규 내원") + " • " + newVisit.uuidString).font(.caption) }
          ForEach(DeskPolicy.keys(operation), id: \.self) { key in
            let value = Binding(get: { values[key] ?? "" }, set: { values[key] = $0 })
            if key == "plan" || key == "method" {
              Picker(key == "plan" ? t("Plan", "보험 구분") : t("Method", "수납 수단"), selection: value) {
                Text("—").tag("")
                ForEach(key == "plan" ? ["NHIS","MEDICAL_AID","PRIVATE","SELF"] : ["CASH","CARD","TRANSFER"], id: \.self) { Text($0).tag($0) }
              }
            } else if key == "targetId" {
              Picker(t("Original entry", "원거래"), selection: value) {
                Text("—").tag("")
                ForEach(desk.events.filter { $0.visitId == selected && $0.operation == (operation == "VOID" ? "CHARGE" : "PAYMENT") }) { item in
                  Text((item.fields["label"] ?? item.fields["amount"] ?? "") + " • " + item.id.uuidString).tag(item.id.uuidString)
                }
              }
            } else {
              TextField(DeskPolicy.label(key) + (key == "appointmentId" ? t(" (optional)", " (선택)") : ""), text: value)
            }
          }
          Text(t("Date YYYY-MM-DD; plan NHIS/MEDICAL_AID/PRIVATE/SELF; method CASH/CARD/TRANSFER.",
            "날짜 YYYY-MM-DD; 보험 NHIS/MEDICAL_AID/PRIVATE/SELF; 결제 CASH/CARD/TRANSFER.")).font(.caption)
          Text(t("Integer KRW; benefit/nonCovered are line totals. targetId: original CHARGE/PAYMENT request UUID.",
            "정수 원; benefit/nonCovered는 항목 합계. targetId: 원 CHARGE/PAYMENT 요청 UUID.")).font(.caption)
          Button(t("Review desk append…", "원무 기록 검토…")) { confirming = true }
            .disabled(!allowed || !valid || session.busy || session.deskNeedsRefresh)
        }
        if let message = session.deskMessage { Text(message).foregroundStyle(.red) }
      }.padding(8)
    }
    .onChange(of: allowed) { _, permitted in
      if !permitted { payer = ""; values = [:]; selected = nil; confirming = false; session.clearDesk() }
    }
    .onChange(of: session.verifiedPatientID) { _, _ in
      payer = ""; values = [:]; selected = nil; confirming = false
    }
    .confirmationDialog(t("Append this internal desk operation?", "이 내부 원무 작업을 기록할까요?"), isPresented: $confirming, titleVisibility: .visible) {
      Button(t("Send append", "기록 전송")) {
        let id = visitID; let chosenOperation = operation; let fields = values; let payerID = payer
        Task {
          if await session.appendDesk(payerID: payerID, localID: localID, allowed: allowed,
            visitID: id, operation: chosenOperation, values: fields) {
            values = [:]
            if chosenOperation == "OPEN" { selected = id; newVisit = UUID() }
            operation = DeskPolicy.operations.dropFirst().first { DeskPolicy.allows($0, visit: visit) } ?? "OPEN"
          }
        }
      }
      Button(t("Cancel", "취소"), role: .cancel) {}
    } message: {
      Text("\(session.verifiedPatientID ?? "") • \(payer) • \(visitID)\n\(operation)\n" + values.sorted(by: { $0.key < $1.key }).map { "\($0.key): \($0.value)" }.joined(separator: "\n"))
    }
  }
}

extension DeskReply {
  func validHistory(command: DeskAppend? = nil) -> Bool {
    guard version == events.count, Set(visits.map(\.visitId)).count == visits.count else { return false }
    if let c = command {
      guard events.indices.contains(c.expectedVersion) else { return false }
      let event = events[c.expectedVersion]
      guard event.operation == c.operation, event.requestId == c.requestId, event.visitId == c.visitId,
        event.fields.count == c.fields.count, c.fields.allSatisfy({ k, value in
          event.fields[k] == (["targetId", "appointmentId"].contains(k)
            ? value.lowercased() : value.trimmingCharacters(in: .whitespacesAndNewlines))
        }) else { return false }
    }
    let rows = Dictionary(uniqueKeysWithValues: visits.map { ($0.visitId, $0) })
    var totals = [UUID: VisitTotals]()
    var daysByDate = [String: DayTotals]()
    let seoul = DateFormatter()
    seoul.locale = Locale(identifier: "en_US_POSIX")
    seoul.timeZone = TimeZone(identifier: "Asia/Seoul")
    seoul.dateFormat = "yyyy-MM-dd"
    let dates = PatientDates()
    var stages = [UUID: String]()
    var seen = [UUID: DeskEvent]()
    var bookings = Set<UUID>()
    var linked = [UUID: UUID]()
    for (i, e) in events.enumerated() {
      let id = e.visitId
      guard let row = rows[id], e.version == i + 1, seen[e.requestId] == nil,
        e.fields.keys.allSatisfy(DeskPolicy.keys(e.operation).contains) else { return false }
      let target = e.fields["targetId"].flatMap(UUID.init(uuidString:)).flatMap { seen[$0] }
      guard (try? DeskPolicy.fields(e.operation, values: e.fields, events: target.map { [$0] } ?? [],
        visitID: id)) == e.fields else { return false }
      guard totals[id, default: VisitTotals()].apply(e, days: &daysByDate, dates: dates, seoul: seoul)
      else { return false }
      seen[e.requestId] = e
      switch (e.operation, stages[id]) {
      case ("OPEN", nil):
        guard row.serviceDate == e.fields["serviceDate"] else { return false }
        if let key = e.fields["appointmentId"].flatMap(UUID.init(uuidString:)) {
          guard bookings.insert(key).inserted else { return false }
          linked[id] = key
        }
        stages[id] = "WAITING"
      case ("START", "WAITING"): stages[id] = "IN_VISIT"
      case ("CANCEL", "WAITING"):
        if let key = linked[id] { bookings.remove(key) }
        stages[id] = "CANCELLED"
      case ("FINISH", "IN_VISIT"), ("REOPEN", "CLOSED"): stages[id] = "CHECKOUT"
      case ("CLOSE", "CHECKOUT"): stages[id] = "CLOSED"
      case (let op, "IN_VISIT") where ["CHARGE", "COVERAGE", "VOID"].contains(op): break
      case (let op, "CHECKOUT") where ["CHARGE", "COVERAGE", "VOID", "PAYMENT", "REFUND",
        "RECEIPT", "REVIEW", "PREPARE", "RETURN"].contains(op): break
      default: return false
      }
    }
    for v in visits {
      guard stages[v.visitId] == v.stage, totals[v.visitId]?.matches(v) == true else { return false }
      if v.stage != "CANCELLED" { daysByDate[v.serviceDate, default: DayTotals()].add(v) }
    }
    guard let days else { return true }
    guard days.count == daysByDate.count else { return false }
    return days.allSatisfy { daysByDate.removeValue(forKey: $0.date)?.matches($0) == true }
  }
}

private struct DayTotals {
  var gross: Int64 = 0, benefit: Int64 = 0, due: Int64 = 0, balance: Int64 = 0
  var net = [String: Int64]()
  mutating func add(_ v: DeskVisit) {
    gross += Int64(v.gross)
    benefit += Int64(v.benefit)
    due += Int64(v.patientDue)
    balance += Int64(v.balance)
  }
  func matches(_ d: DeskDay) -> Bool {
    d.gross == String(gross) && d.benefit == String(benefit) && d.patientDue == String(due) &&
      d.balance == String(balance) && d.netByMethod == net.mapValues { String($0) }
  }
}

private struct VisitTotals {
  var plan = "UNSET", claim = "NONE"
  var receipt: UUID?
  var gross = 0, benefit = 0, nonCovered = 0, paid = 0
  var balance: Int { gross - benefit - paid }
  var lines = [UUID: (gross: Int, benefit: Int, nonCovered: Int)]()
  var payments = [UUID: (method: String, remaining: Int)]()

  mutating func apply(_ e: DeskEvent, days: inout [String: DayTotals], dates: PatientDates,
    seoul: DateFormatter) -> Bool {
    let f = e.fields
    switch e.operation {
    case "COVERAGE":
      guard let next = f["plan"], benefit == 0 || next == plan else { return false }
      plan = next
    case "CHARGE":
      guard let units = Int(f["quantity"] ?? ""), let price = Int(f["unitPrice"] ?? ""),
        let insured = Int(f["benefit"] ?? ""), let excluded = Int(f["nonCovered"] ?? ""),
        plan != "UNSET", plan != "SELF" || insured == 0, gross + units * price <= Int(Int32.max)
      else { return false }
      lines[e.requestId] = (units * price, insured, excluded)
      gross += units * price
      benefit += insured
      nonCovered += excluded
    case "VOID":
      guard let id = UUID(uuidString: f["targetId"] ?? ""), let line = lines.removeValue(forKey: id),
        balance >= line.gross - line.benefit else { return false }
      gross -= line.gross
      benefit -= line.benefit
      nonCovered -= line.nonCovered
    case "PAYMENT", "REFUND":
      guard let value = Int(f["amount"] ?? ""), let date = dates.instant(e.recordedAt) else { return false }
      let method: String
      let delta: Int
      if e.operation == "REFUND" {
        guard let id = UUID(uuidString: f["targetId"] ?? ""), let p = payments[id],
          p.remaining >= value else { return false }
        payments[id] = (p.method, p.remaining - value)
        method = p.method
        delta = -value
      } else {
        guard let name = f["method"], value <= balance else { return false }
        payments[e.requestId] = (name, value)
        method = name
        delta = value
      }
      paid += delta
      days[seoul.string(from: date), default: DayTotals()].net[method, default: 0] += Int64(delta)
    case "RECEIPT":
      guard gross > 0, balance == 0 else { return false }
      receipt = e.requestId
      return true
    case "REVIEW":
      guard benefit > 0, ["NONE", "RETURNED"].contains(claim) else { return false }
      claim = "REVIEWED"
      return true
    case "PREPARE":
      guard claim == "REVIEWED" else { return false }
      claim = "PREPARED_LOCAL"
      return true
    case "RETURN":
      guard ["REVIEWED", "PREPARED_LOCAL"].contains(claim) else { return false }
      claim = "RETURNED"
      return true
    case "CLOSE": return balance == 0 && (benefit == 0 || claim == "PREPARED_LOCAL")
    default: return true
    }
    receipt = nil
    claim = "NONE"
    return true
  }

  func matches(_ v: DeskVisit) -> Bool {
    plan == v.insurance && claim == v.claim && receipt == v.receiptId && gross == v.gross &&
      benefit == v.benefit && nonCovered == v.nonCovered && paid == v.paid &&
      gross - benefit == v.patientDue && balance == v.balance
  }
}
