import ChartKit
import SwiftUI

enum Flow {
  case vitals, book, reschedule, cancel, document, addendum, order, rx
  case amend(ServiceOrder)
  case result(ServiceOrder)
  case withdraw(ServiceOrder)
  case ledger
  var title: String {
    switch self {
    case .vitals: return t("Record vitals", "활력징후 일괄 입력")
    case .book: return t("New visit", "예약·접수")
    case .reschedule: return t("Reschedule", "예약 변경")
    case .cancel: return t("Cancel visit", "예약·접수 취소")
    case .document: return t("Encounter note", "진료 기록")
    case .addendum: return t("Addendum", "추가 기록")
    case .order: return t("New order", "오더 추가")
    case .rx: return t("Prescription record", "처방 기록")
    case .amend(let order): return t("Amend · ", "결과 정정 · ") + order.name
    case .result(let order): return t("Result · ", "결과 · ") + order.name
    case .withdraw(let order): return t("Withdraw · ", "철회 · ") + order.name
    case .ledger: return t("Visit ledger", "진료비 원장")
    }
  }
}
struct Workflow: Identifiable {
  let id: UUID
  let p: Member, kind: Flow, visit: Encounter?
  init(_ p: Member, _ kind: Flow, _ visit: Encounter? = nil, id: UUID = UUID()) {
    self.id = id
    self.p = p
    self.kind = kind
    self.visit = visit
  }
}
func clinicMessage(_ error: Error) -> String {
  switch error {
  case ClinicalError.overlap:
    return t(
      "Another visit overlaps this patient or clinician. Choose another time.",
      "환자 또는 담당자 일정이 겹칩니다. 다른 시간을 선택하세요.")
  case ClinicalError.stage:
    return t("Check the visit status and other active visits.", "진료 상태와 이미 접수된 진료를 확인하세요.")
  case ClinicalError.amount:
    return t("Check the amount, paid total and remaining balance.", "금액, 수납 총액과 미수금을 확인하세요.")
  case ClinicalError.allergies:
    return t("Review allergies and medications before saving.", "알레르기와 복약 내역 확인이 필요합니다.")
  case ClinicalError.required:
    return t("Complete the required fields and check text length.", "필수 입력란과 글자 수를 확인하세요.")
  case Issue.conflict: return t("Records changed. Reopen this form.", "기록이 변경되었습니다. 양식을 다시 열어 주세요.")
  default: return saveError
  }
}
func parseWon(_ text: String) -> Int? {
  let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
  guard
    clean.range(of: "^(?:[0-9]+|[0-9]{1,3}(?:,[0-9]{3})+)$", options: .regularExpression) != nil,
    let n = Int(clean.replacingOccurrences(of: ",", with: "")), n > 0
  else { return nil }
  return n
}
struct WorkflowSheet: View {
  let s: EMRWorkspace
  @State private var request: Workflow
  @State private var initialDate: Date
  @State private var readings = [Metric: String]()
  @State private var lastSaved: Date?
  var dirty: Bool {
    if case .vitals = request.kind { return readings.values.contains { !$0.isEmpty } }
    if case .document = request.kind, let v = request.visit {
      return v.note != soap || v.diagnosis != name || v.code != code
    }
    if case .amend(let o) = request.kind {
      return !name.isEmpty || detail != o.result || flag != o.flagged
    }
    if case .book = request.kind, date != initialDate { return true }
    if case .reschedule = request.kind { return request.visit?.start != date }
    return ![name, detail, clinician, department, amount].allSatisfy { $0.isEmpty } || checked
      || flag || rx != Prescription() || minutes != 20 || walkIn
  }
  @State private var date = Date()
  @State private var minutes = 20
  @State private var walkIn = false
  @State private var clinician = ""
  @State private var department = ""
  @State private var name = ""
  @State private var detail = ""
  @State private var code = ""
  @State private var amount = ""
  @State private var error = ""
  @State private var soap = VisitNote()
  @State private var rx = Prescription()
  @State private var service = Service.laboratory
  @State private var checked = false
  @State private var flag = false
  @State private var finalizing = false
  @State private var action = TransactionLine.Action.charge
  @State private var voiding: TransactionLine?
  init(s: EMRWorkspace, request: Workflow) {
    self.s = s
    let initial = request.visit?.start ?? Date()
    _initialDate = State(initialValue: initial)
    _date = State(initialValue: initial)
    _request = State(initialValue: request)
    if case .amend(let o) = request.kind {
      _detail = State(initialValue: o.result)
      _flag = State(initialValue: o.flagged)
    }
    if let visit = request.visit {
      if case .document = request.kind {
        _soap = State(initialValue: visit.note)
        _name = State(initialValue: visit.diagnosis)
        _code = State(initialValue: visit.code)
      }
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 15) {
      Text(request.kind.title).font(.title.bold()).lineLimit(2)
      Text([request.p.name, request.p.mrn, request.p.birth].joined(separator: "  ·  ")).font(
        .headline
      ).foregroundStyle(ink)
      if let v = request.visit {
        Text(moment(v.start) + "  ·  " + v.clinician + "  ·  " + v.reason).foregroundStyle(
          .secondary
        ).lineLimit(2)
      }
      Divider()
      ViewThatFits(in: .vertical) {
        fields.fixedSize(horizontal: false, vertical: true)
        ScrollView { fields }.frame(height: 324)
      }.frame(maxHeight: 366)
      if !error.isEmpty {
        Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
      }
      Divider()
      HStack {
        CancelFormButton(dirty: dirty) { s.sheet = nil }
        if let lastSaved {
          Text(t("Last saved ", "최근 저장 ") + hour(lastSaved)).font(.caption).foregroundStyle(
            .secondary)
        }
        Spacer()
        if case .document = request.kind {
          Button(t("Save draft", "임시 저장")) { save() }
          Button(t("Finalize visit", "진료 확정")) { finalizing = true }.primaryActionStyle()
            .tint(ink)
        } else {
          Button(t("Save", "저장")) { save() }.disabled(invalid).primaryActionStyle().tint(
            ink)
        }
      }
    }.textFieldStyle(.roundedBorder).controlSize(.large).padding(24).frame(width: 575).fixedSize(
      horizontal: false, vertical: true
    ).interactiveDismissDisabled(dirty)
      .confirmationDialog(
        t("Finalize this note? Changes will require an addendum.", "진료를 확정할까요? 이후에는 추가 기록만 가능합니다."),
        isPresented: $finalizing
      ) {
        Button(t("Finalize", "확정")) { save(final: true) }
      }
  }
  var fields: some View {
    VStack(alignment: .leading, spacing: 12) {
      switch request.kind {
      case .vitals:
        LazyVGrid(
          columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 12
        ) {
          ForEach(Metric.allCases, id: \.self) { metric in
            labeled(
              metric.label + " · " + metric.unit,
              Binding(get: { readings[metric] ?? "" }, set: { readings[metric] = $0 }))
          }
        }
        Text(
          t("Only filled values are saved together at the current time.", "입력한 항목만 같은 시각으로 저장합니다.")
        ).font(.callout).foregroundStyle(.secondary)
      case .book:
        Picker("", selection: $walkIn) {
          Text(t("Appointment", "예약")).tag(false)
          Text(t("Walk-in now", "바로 접수")).tag(true)
        }.pickerStyle(.segmented).labelsHidden()
        if !walkIn { DatePicker(t("Start", "예약 일시"), selection: $date) }
        Stepper(
          t("Duration", "시간") + "  ·  \(minutes) " + t("min", "분"), value: $minutes, in: 5...480,
          step: 5)
        TextField(t("Department", "진료과"), text: $department)
        TextField(t("Clinician", "담당자"), text: $clinician)
        TextField(t("Reason for visit", "방문 사유"), text: $name)
      case .reschedule: DatePicker(t("New time", "변경 일시"), selection: $date)
      case .cancel, .withdraw:
        TextField(t("Reason (required)", "사유 (필수)"), text: $detail, axis: .vertical).lineLimit(
          2...5)
      case .addendum:
        TextField(
          t("Correction or additional information", "정정 사유 및 추가 내용"), text: $detail, axis: .vertical
        ).lineLimit(4...10)
      case .result, .amend:
        if case .amend = request.kind {
          TextField(t("Reason for correction", "정정 사유"), text: $name)
        }
        TextField(t("Findings, values and units", "결과, 수치 및 단위"), text: $detail, axis: .vertical)
          .lineLimit(4...9)
        Toggle(t("Flag for attention", "주의 표시"), isOn: $flag)
      case .order, .rx: order
      case .document: document
      case .ledger: if let v = request.visit { ledger(v) }
      }
    }
  }
  var document: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        TextField(t("Diagnosis", "진단명"), text: $name)
        TextField(t("Code (optional)", "진단 코드 (선택)"), text: $code).frame(width: 160)
      }
      note(0, $soap.subjective)
      note(1, $soap.objective)
      note(2, $soap.assessment)
      note(3, $soap.plan)
    }
  }
  func note(_ n: Int, _ field: Binding<String>) -> some View {
    HStack(alignment: .firstTextBaseline) {
      Text(soapTitles[n]).font(.callout).frame(width: 105, alignment: .leading)
      TextField(t("Notes", "내용"), text: field, axis: .vertical).lineLimit(2...4)
    }
  }
  func labeled(_ label: String, _ binding: Binding<String>) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(label).font(.callout.weight(.medium))
      TextField(label, text: binding).labelsHidden()
    }
  }
  var invalid: Bool {
    if case .rx = request.kind {
      return !checked
        || [name, rx.dose, rx.route, rx.frequency, rx.duration].contains {
          $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
    if case .vitals = request.kind { return !dirty }
    return false
  }
  var order: some View {
    VStack(alignment: .leading, spacing: 12) {
      if case .rx = request.kind {
        let allergies = request.p.active(.allergy).map { $0.title + " " + $0.note }
        let meds = request.p.active(.medication).map { $0.title }
        Label(
          t("Allergies", "알레르기") + " · "
            + (allergies.isEmpty ? t("Not recorded", "기록 없음") : allergies.joined(separator: ", ")),
          systemImage: "exclamationmark.triangle"
        ).foregroundStyle(.orange)
        Text(t("Current medications", "현재 복약") + " · " + meds.joined(separator: ", "))
          .foregroundStyle(.secondary)
        labeled(t("Medication and strength", "약품명 및 함량"), $name)
        HStack {
          labeled(t("Dose with unit", "1회 용량과 단위"), $rx.dose)
          labeled(t("Route", "투여 경로"), $rx.route)
        }
        HStack {
          labeled(t("Frequency", "투여 빈도"), $rx.frequency)
          labeled(t("Duration", "투여 기간"), $rx.duration)
        }
        Toggle(t("I reviewed allergies and medications", "알레르기 및 복약 내역을 확인했습니다"), isOn: $checked)
        Text(
          t(
            "Local record only. No automated checks or transmission.",
            "로컬 기록용입니다. 자동 검증이나 전송은 지원하지 않습니다.")
        ).font(.caption)
      } else {
        Picker(t("Service", "종류"), selection: $service) {
          ForEach(Service.allCases.filter { $0 != .prescription }, id: \.self) { item in
            Text(item.label).tag(item)
          }
        }
        TextField(t("Order or destination", "항목명 또는 의뢰처"), text: $name)
      }
      TextField(t("Instructions", "지시 사항"), text: $detail, axis: .vertical).lineLimit(2...5)
    }
  }
  func ledger(_ v: Encounter) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text(t("Charges ", "진료비 ") + won(v.billed))
        Spacer()
        Text(t("Paid ", "수납 ") + won(v.paid))
        Spacer()
        Text(t("Due ", "미수금 ") + won(v.due)).foregroundStyle(ink)
      }.font(.headline.monospacedDigit())
      if !v.lines.isEmpty {
        ScrollView {
          ForEach(v.lines.reversed()) { line in
            HStack {
              Text(line.action.label).foregroundStyle(.secondary)
              Text(line.label)
              Spacer()
              Text(won(line.won)).monospacedDigit()
              if line.action == .charge && !v.lines.contains(where: { $0.original == line.id }) {
                Button(t("Void…", "취소…")) {
                  voiding = line
                  name = ""
                }.controlSize(.small)
              }
            }
            Divider()
          }
        }.frame(height: 135)
      }
      if let voiding {
        HStack {
          Text(t("Void charge · ", "비용 취소 · ") + voiding.label + " " + won(voiding.won))
          Spacer()
          Button(t("Back", "돌아가기")) {
            self.voiding = nil
            name = ""
          }
        }
      } else {
        Picker("", selection: $action) {
          ForEach([TransactionLine.Action.charge, .payment, .refund], id: \.self) { a in
            Text(a.label).tag(a)
          }
        }.pickerStyle(.segmented).labelsHidden()
        TextField(t("Amount in KRW (digits only)", "금액 (원, 숫자만)"), text: $amount)
      }
      TextField(t("Item, payment method or reason", "항목, 수납 방법 또는 사유"), text: $name)
      Text(
        t(
          "Local ledger. No payment or insurance submission.",
          "로컬 원장 기록용입니다. 실제 결제나 보험 청구는 처리하지 않습니다.")
      ).font(.caption).foregroundStyle(.secondary)
    }
  }
  func change(final: Bool) throws -> ClinicalAction {
    switch request.kind {
    case .book, .vitals: throw Issue.invalid
    case .reschedule: return .reschedule(date)
    case .cancel: return .cancel(detail)
    case .addendum: return .addendum(detail)
    case .withdraw(let o): return .withdraw(o.id, detail)
    case .amend(let o): return .amend(o.id, detail, name, flag: flag)
    case .result(let o): return .result(o.id, detail, flag: flag)
    case .document: return .document(soap, code, name, final: final)
    case .order: return .request(service, name, detail, nil, allergiesChecked: false)
    case .rx: return .request(.prescription, name, detail, rx, allergiesChecked: checked)
    case .ledger:
      if let voiding { return .voidCharge(voiding.id, name) }
      guard let n = parseWon(amount) else { throw ClinicalError.amount }
      switch action {
      case .charge: return .charge(name, n)
      case .payment: return .pay(name, n)
      case .refund: return .refund(name, n)
      case .void: throw ClinicalError.amount
      }
    }
  }
  func save(final: Bool = false) {
    do {
      guard case .workflow(let current) = s.sheet, current.id == request.id,
        s.book[request.p.id] == request.p
      else { throw Issue.conflict }
      var created: UUID?
      try s.write { book in
        if case .vitals = request.kind {
          try book.recordVitals(readings, for: request.p.id)
        } else if case .book = request.kind {
          created = try book.book(
            for: request.p.id, at: date, minutes: minutes, clinician: clinician,
            department: department, reason: name, walkIn: walkIn)
        } else if let v = request.visit {
          try book.apply(change(final: final), to: v, for: request.p.id)
        } else {
          throw Issue.invalid
        }
      }
      let keepOpen: Bool
      switch request.kind {
      case .ledger: keepOpen = true
      case .document: keepOpen = !final
      default: keepOpen = false
      }
      if keepOpen, let updated = s.book[request.p.id],
        let v = updated.records.encounters.first(where: { $0.id == request.visit?.id })
      {
        request = Workflow(updated, request.kind, v, id: request.id)
        error = ""
        amount = ""
        voiding = nil
        lastSaved = Date()
        if case .ledger = request.kind {
          name = ""
        } else {
          name = v.diagnosis
          code = v.code
        }
        return
      }
      s.sheet = nil
      if let created,
        let v = s.book[request.p.id]?.records.encounters.first(where: { $0.id == created })
      {
        s.desk = .registry
        s.focus(request.p, v)
      }
    } catch { self.error = clinicMessage(error) }
  }
}
