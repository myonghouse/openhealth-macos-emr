import Foundation

public enum ClinicalError: Error { case overlap, stage, amount, duplicateMRN, allergies, required }
public enum VisitStage: String, Codable, CaseIterable, Sendable {
  case scheduled, waiting, examining, completed, cancelled, noShow
  public var open: Bool { [.scheduled, .waiting, .examining].contains(self) }
}
public enum Service: String, Codable, CaseIterable, Sendable {
  case laboratory, imaging, procedure, prescription, referral
}
public enum OrderStage: String, Codable, Sendable { case requested, reported, reviewed, cancelled }
public struct Registration: Codable, Equatable, Sendable {
  public var number = "", sex = "", address = "", coverage = "", emergency = ""
  public init() {}
}
public struct Prescription: Codable, Equatable, Sendable {
  public var dose = "", route = "", frequency = "", duration = ""
  public init() {}
  public var description: String { [dose, route, frequency, duration].joined(separator: " · ") }
}
public struct ServiceOrder: Codable, Equatable, Sendable, Identifiable {
  public let id: UUID
  public let type: Service
  public let name: String
  public let directions: String
  public let prescription: Prescription?
  public let created: Date
  public internal(set) var result = ""
  public internal(set) var stage = OrderStage.requested
  public internal(set) var reportedAt: Date?
  public internal(set) var reviewedAt: Date?
  public internal(set) var flagged = false
}
public struct TransactionLine: Codable, Equatable, Sendable, Identifiable {
  public enum Action: String, Codable, Sendable { case charge, payment, refund, void }
  public let id: UUID
  public let date: Date
  public let action: Action
  public let label: String
  public let won: Int
  public let original: UUID?
}
public struct ClinicalEvent: Codable, Equatable, Identifiable, Sendable {
  public let id: UUID
  public let date: Date
  public let actor: String
  public let action: String
  public let detail: String
}
public struct Encounter: Codable, Equatable, Identifiable, Sendable {
  public let id: UUID
  public let patientID: UUID
  public let clinician: String
  public let department: String
  public let reason: String
  public internal(set) var start: Date
  public let minutes: Int
  public internal(set) var walkIn = false
  public var end: Date { start.addingTimeInterval(Double(minutes) * 60) }
  public internal(set) var stage = VisitStage.scheduled
  public internal(set) var arrived: Date?
  public internal(set) var started: Date?
  public internal(set) var finalized: Date?
  public internal(set) var diagnosis = ""
  public internal(set) var code = ""
  public internal(set) var note = VisitNote()
  public internal(set) var orders: [ServiceOrder] = []
  public internal(set) var lines: [TransactionLine] = []
  public internal(set) var events: [ClinicalEvent] = []
  public var billed: Int {
    lines.reduce(0) { $0 + ($1.action == .charge ? $1.won : $1.action == .void ? -$1.won : 0) }
  }
  public var paid: Int {
    lines.reduce(0) { $0 + ($1.action == .payment ? $1.won : $1.action == .refund ? -$1.won : 0) }
  }
  public var due: Int { billed - paid }
  public var addenda: [ClinicalEvent] { events.filter { $0.action == "addendum" } }
  public var pendingOrders: [ServiceOrder] {
    orders.filter { $0.stage == .requested || $0.stage == .reported }
  }
}
public struct ClinicalChart: Codable, Equatable, Sendable {
  public internal(set) var registration = Registration()
  public var mrn: String { registration.number }
  public internal(set) var encounters: [Encounter] = []
  public init() {}
}
public enum ClinicalAction: Sendable {
  case returnToQueue, arrive, start
  case reschedule(Date)
  case cancel(String)
  case noShow
  case document(VisitNote, String, String, final: Bool)
  case addendum(String)
  case request(Service, String, String, Prescription?, allergiesChecked: Bool)
  case result(UUID, String, flag: Bool)
  case amend(UUID, String, String, flag: Bool)
  case review(UUID)
  case withdraw(UUID, String)
  case charge(String, Int)
  case pay(String, Int)
  case refund(String, Int)
  case voidCharge(UUID, String)
}
private func field(_ s: String, limit: Int = 200, optional: Bool = false) throws -> String {
  let v = s.trimmingCharacters(in: .whitespacesAndNewlines)
  guard optional || !v.isEmpty, v.utf8.count <= limit else { throw ClinicalError.required }
  return v
}
extension Household {
  public mutating func demographics(_ registration: Registration, for patient: UUID) throws {
    guard let i = members.firstIndex(where: { $0.id == patient }) else { throw Issue.patient }
    var r = registration
    r.number = try field(r.number, limit: 64, optional: true).uppercased()
    if r.number.isEmpty { r.number = String(patient.uuidString.prefix(8)) }
    guard r.number.range(of: "^[A-Z0-9._-]+$", options: .regularExpression) != nil else {
      throw Issue.invalid
    }
    guard !members.contains(where: { $0.id != patient && $0.mrn == r.number }) else {
      throw ClinicalError.duplicateMRN
    }
    _ = try field(r.address, limit: 1024, optional: true)
    for item in [r.sex, r.coverage, r.emergency] { _ = try field(item, limit: 256, optional: true) }
    var chart = members[i].records
    chart.registration = r
    members[i].clinical = chart
  }
  private func checkSlot(_ visit: Encounter) throws {
    guard visit.start.timeIntervalSinceReferenceDate.isFinite, (5...480).contains(visit.minutes)
    else { throw Issue.invalid }
    for p in members {
      for other in p.records.encounters
      where !other.walkIn && other.id != visit.id && other.stage.open {
        if (p.id == visit.patientID
          || visit.clinician.caseInsensitiveCompare(other.clinician) == .orderedSame)
          && visit.start < other.end && other.start < visit.end
        {
          throw ClinicalError.overlap
        }
      }
    }
  }
  @discardableResult public mutating func book(
    for patient: UUID, at date: Date, minutes: Int, clinician: String, department: String,
    reason: String, walkIn: Bool = false, now: Date = Date()
  ) throws -> UUID {
    guard let index = members.firstIndex(where: { $0.id == patient }) else { throw Issue.patient }
    var chart = members[index].records
    var v = Encounter(
      id: UUID(), patientID: patient, clinician: try field(clinician),
      department: try field(department), reason: try field(reason, limit: 240),
      start: walkIn ? now : date, minutes: minutes)
    if walkIn {
      v.walkIn = true
      v.stage = .waiting
      v.arrived = now
    }
    // Walk-ins queue in parallel. Only reserved time blocks compete for a slot.
    if !walkIn {
      try checkSlot(v)
    } else if !(5...480).contains(minutes)
      || chart.encounters.contains(where: { $0.stage == .waiting || $0.stage == .examining })
    {
      throw ClinicalError.stage
    }
    v.events.append(
      ClinicalEvent(
        id: UUID(), date: now, actor: v.clinician, action: walkIn ? "arrive" : "scheduled",
        detail: v.reason))
    chart.encounters.append(v)
    members[index].clinical = chart
    return v.id
  }
  public mutating func apply(
    _ action: ClinicalAction, to prior: Encounter, for patient: UUID, now: Date = Date()
  ) throws {
    guard patient == prior.patientID, let i = members.firstIndex(where: { $0.id == patient }) else {
      throw Issue.patient
    }
    var p = members[i]
    var chart = p.records
    guard let j = chart.encounters.firstIndex(where: { $0.id == prior.id }),
      chart.encounters[j] == prior
    else { throw Issue.conflict }
    var v = prior
    func log(_ key: String, _ detail: String = "") {
      v.events.append(
        ClinicalEvent(id: UUID(), date: now, actor: v.clinician, action: key, detail: detail))
    }
    func index(_ id: UUID, _ stage: OrderStage) throws -> Int {
      guard let idx = v.orders.firstIndex(where: { $0.id == id && $0.stage == stage }) else {
        throw ClinicalError.stage
      }
      return idx
    }
    func post(_ kind: Kind, _ title: String, _ note: String, _ id: UUID, soap: VisitNote? = nil)
      throws
    {
      var e = Entry(kind, title, note, date: now)
      e.id = id
      e.clinicalID = v.id
      e.visit = soap
      e.recorded = now
      p.history.append(try e.validated())
    }
    func line(_ kind: TransactionLine.Action, _ label: String, _ amount: Int, original: UUID? = nil)
      throws
    {
      guard [.examining, .completed].contains(v.stage), amount > 0, amount <= 1_000_000_000,
        v.lines.count < 10000
      else { throw ClinicalError.amount }
      let name = try field(label)
      v.lines.append(
        .init(id: UUID(), date: now, action: kind, label: name, won: amount, original: original))
      guard v.paid >= 0, v.due >= 0 else { throw ClinicalError.amount }
      log(kind.rawValue, name + " · ₩" + String(amount))
    }
    switch action {
    case .reschedule(let date):
      guard v.stage == .scheduled else { throw ClinicalError.stage }
      let was = v.start
      v.start = date
      try checkSlot(v)
      log("rescheduled", was.ISO8601Format() + " → " + date.ISO8601Format())
    case .arrive:
      guard v.stage == .scheduled,
        !chart.encounters.contains(where: { $0.stage == .waiting || $0.stage == .examining })
      else { throw ClinicalError.stage }
      v.stage = .waiting
      v.arrived = now
      log("arrive")
    case .start:
      guard v.stage == .waiting else { throw ClinicalError.stage }
      v.stage = .examining
      v.started = now
      log("start")
    case .returnToQueue:
      guard v.stage == .examining, v.orders.isEmpty, v.lines.isEmpty, v.note == VisitNote(),
        v.code.isEmpty, v.diagnosis.isEmpty
      else { throw ClinicalError.stage }
      v.stage = .waiting
      v.started = nil
      log("returnToQueue")
    case .cancel(let why):
      guard [.scheduled, .waiting].contains(v.stage) else { throw ClinicalError.stage }
      v.stage = .cancelled
      log("cancelled", try field(why, limit: 2000))
    case .noShow:
      guard v.stage == .scheduled, now >= v.start else { throw ClinicalError.stage }
      v.stage = .noShow
      log("noShow")
    case .document(let note, let code, let diagnosis, let final):
      guard v.stage == .examining else { throw ClinicalError.stage }
      guard note.fields.reduce(0, { $0 + $1.utf8.count }) <= 32768 else { throw Issue.limit }
      v.code = try field(code, limit: 64, optional: true)
      v.diagnosis = try field(diagnosis, limit: 240, optional: !final)
      v.note = note
      if final {
        guard
          note.fields.contains(where: {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
          })
        else { throw ClinicalError.required }
        v.stage = .completed
        v.finalized = now
        try post(
          .visit, v.reason,
          [v.department, v.clinician, v.code, v.diagnosis].filter { !$0.isEmpty }.joined(
            separator: " · "), v.id, soap: note)
      }
      log(final ? "completed" : "draft", v.diagnosis)
    case .addendum(let text):
      guard v.stage == .completed else { throw ClinicalError.stage }
      let detail = try field(text, limit: 8000)
      log("addendum", detail)
      try post(.visit, v.reason, detail, UUID())
    case .request(let type, let name, let directions, let rx, let checked):
      guard v.stage == .examining, (type == .prescription) == (rx != nil) else {
        throw ClinicalError.stage
      }
      let item = try field(name, limit: 240)
      let instructions = try field(directions, limit: 8000, optional: true)
      let id = UUID()
      if let rx {
        guard checked else { throw ClinicalError.allergies }
        for value in [rx.dose, rx.route, rx.frequency, rx.duration] { _ = try field(value) }
        try post(.medication, item, rx.description + "\n" + instructions, id)
      }
      var order = ServiceOrder(
        id: id, type: type, name: item, directions: instructions, prescription: rx, created: now)
      if rx != nil {
        order.stage = .reviewed
        order.reviewedAt = now
      }
      v.orders.append(order)
      log(type.rawValue, item)
    case .result(let id, let text, let flag):
      let n = try index(id, .requested)
      let result = try field(text, limit: 16000)
      v.orders[n].result = result
      v.orders[n].flagged = flag
      v.orders[n].stage = .reported
      v.orders[n].reportedAt = now
      let order = v.orders[n]
      try post(order.type == .imaging ? .imaging : .report, order.name, result, id)
      log("reported", order.name)
    case .amend(let id, let text, let reason, let flag):
      guard
        let n = v.orders.firstIndex(where: {
          $0.id == id && $0.type != .prescription && [.reported, .reviewed].contains($0.stage)
        })
      else { throw ClinicalError.stage }
      let result = try field(text, limit: 16000)
      let why = try field(reason, limit: 2000)
      let order = v.orders[n]
      guard order.result != result || order.flagged != flag else { throw Issue.invalid }
      log("amended", order.name + " · " + why + (order.flagged ? " [!]" : ""))
      v.orders[n].result = result
      v.orders[n].flagged = flag
      v.orders[n].stage = .reported
      v.orders[n].reportedAt = now
      v.orders[n].reviewedAt = nil
      try post(order.type == .imaging ? .imaging : .report, order.name, result, id)
    case .review(let id):
      let n = try index(id, .reported)
      v.orders[n].stage = .reviewed
      v.orders[n].reviewedAt = now
      log("reviewed", v.orders[n].name)
    case .withdraw(let id, let reason):
      guard let n = v.orders.firstIndex(where: { $0.id == id }), v.orders[n].stage != .cancelled
      else { throw ClinicalError.stage }
      let why = try field(reason, limit: 2000)
      if var e = p.history.last(where: { $0.id == id && $0.clinicalID == v.id }) {
        e.closed = true
        e.recorded = now
        p.history.append(e)
      }
      v.orders[n].stage = .cancelled
      log("withdraw", v.orders[n].name + " · " + why)
    case .charge(let text, let amount): try line(.charge, text, amount)
    case .pay(let text, let amount): try line(.payment, text, amount)
    case .refund(let text, let amount): try line(.refund, text, amount)
    case .voidCharge(let id, let reason):
      guard let original = v.lines.first(where: { $0.id == id && $0.action == .charge }),
        !v.lines.contains(where: { $0.original == id })
      else { throw ClinicalError.amount }
      try line(.void, reason, original.won, original: id)
    }
    chart.encounters[j] = v
    p.clinical = chart
    members[i] = p
  }
}
