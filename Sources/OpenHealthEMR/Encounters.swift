import ChartKit
import SwiftUI
import UniformTypeIdentifiers

extension EMRWorkspace {
  func focus(_ p: Member, _ v: Encounter) {
    guard sheet == nil, !locked, p.id == v.patientID, book[p.id] != nil else { return }
    select(p.id)
    focusedVisitID = v.id
    tab = .visits
  }
  func perform(_ action: ClinicalAction, _ v: Encounter, _ p: Member, open: Bool = false) {
    do {
      try write { try $0.apply(action, to: v, for: p.id) }
      if open { focus(p, v) }
    } catch { banner = clinicMessage(error) }
  }
}
struct EncounterActions: View {
  let s: EMRWorkspace, p: Member, v: Encounter
  var body: some View {
    HStack {
      switch v.stage {
      case .scheduled: Button(t("Check in", "접수")) { s.perform(.arrive, v, p) }
      case .waiting: Button(t("Start visit", "진료 시작")) { s.perform(.start, v, p, open: true) }
      case .examining:
        Button(s.desk == nil ? t("Write note", "진료 기록") : t("Consult", "진료실")) {
          if s.desk == nil { s.sheet = .workflow(Workflow(p, .document, v)) } else { s.focus(p, v) }
        }
      default: if s.desk != nil { Button(t("View", "보기")) { s.focus(p, v) } }
      }
      if [.waiting, .scheduled].contains(v.stage)
        || (v.stage == .examining && v.orders.isEmpty && v.lines.isEmpty && v.note == VisitNote()
          && v.code.isEmpty && v.diagnosis.isEmpty)
      {
        Menu {
          if s.desk != nil { Button(t("Encounter", "진료실")) { s.focus(p, v) } }
          if v.stage == .scheduled {
            Button(t("Reschedule", "예약 변경")) { s.sheet = .workflow(Workflow(p, .reschedule, v)) }
            Button(t("No-show", "미방문 처리")) { s.perform(.noShow, v, p) }.disabled(Date() < v.start)
          }
          if v.stage == .examining {
            Button(t("Return to queue", "대기로 되돌리기")) { s.perform(.returnToQueue, v, p) }
          } else {
            Button(t("Cancel visit", "예약·접수 취소")) { s.sheet = .workflow(Workflow(p, .cancel, v)) }
          }
        } label: {
          Image(systemName: "ellipsis.circle")
        }.menuStyle(.borderlessButton).fixedSize().accessibilityLabel(t("Visit actions", "진료 관리"))
      }
    }.fixedSize()
  }
}
struct OrderRow: View {
  let s: EMRWorkspace, p: Member, v: Encounter, o: ServiceOrder
  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      Image(systemName: o.type.icon).foregroundStyle(ink).frame(width: 24)
      VStack(alignment: .leading, spacing: 5) {
        Text(o.type.label + " · " + o.name).fontWeight(.semibold).strikethrough(
          o.stage == .cancelled)
        if let rx = o.prescription { Text(rx.description) }
        if !o.directions.isEmpty { Text(o.directions).foregroundStyle(.secondary) }
        if !o.result.isEmpty {
          if o.flagged {
            Label(t("Flagged", "주의 표시"), systemImage: "flag.fill").foregroundStyle(.orange)
          }
          Text(o.result).textSelection(.enabled)
        }
        Text(moment(o.reportedAt ?? o.created)).font(.caption).foregroundStyle(.secondary)
      }.fixedSize(horizontal: false, vertical: true)
      Spacer()
      VStack(alignment: .trailing, spacing: 6) {
        Badge(
          text: o.prescription != nil && o.stage == .reviewed
            ? t("Recorded", "기록됨") : o.stage.label,
          color: o.stage == .reported ? .orange : o.stage == .cancelled ? .secondary : ink)
        if o.stage == .requested {
          Button(t("Enter result", "결과 입력")) { s.sheet = .workflow(Workflow(p, .result(o), v)) }
        }
        if o.stage == .reported {
          Button(t("Mark reviewed", "확인 완료")) { s.perform(.review(o.id), v, p) }
            .primaryActionStyle()
        }
      }
      if o.stage != .cancelled {
        Menu {
          if !o.result.isEmpty {
            Button(t("Amend result…", "결과 정정…")) { s.sheet = .workflow(Workflow(p, .amend(o), v)) }
          }
          Button(t("Withdraw…", "철회…")) { s.sheet = .workflow(Workflow(p, .withdraw(o), v)) }
        } label: {
          Image(systemName: "ellipsis.circle")
        }.menuStyle(.borderlessButton).fixedSize().accessibilityLabel(t("Manage order", "오더 관리"))
      }
    }.padding(.vertical, 4)
  }
}
struct EncounterList: View {
  let s: EMRWorkspace, p: Member
  var body: some View {
    let rows = p.records.encounters.sorted { $0.start > $1.start }
    VStack(alignment: .leading, spacing: 16) {
      if let v = rows.first(where: { $0.id == s.focusedVisitID }) ?? rows.first {
        Picker(
          t("Encounter", "진료 선택"), selection: Binding(get: { v.id }, set: { s.focusedVisitID = $0 })
        ) {
          ForEach(rows) { r in
            Text(moment(r.start) + " · " + r.reason + " · " + r.stage.label).tag(r.id)
          }
        }.controlSize(.large)
        summary(v)
        if [.examining, .completed].contains(v.stage) {
          VStack(alignment: .leading, spacing: 10) {
            HStack {
              Heading(t("Orders & results", "오더·결과"))
              Spacer()
              if v.stage == .examining {
                Button(t("New order", "오더 추가")) { present(.order, v) }
                Button(t("Prescription", "처방 기록")) { present(.rx, v) }
              }
            }
            if v.orders.isEmpty {
              Text(t("No orders yet", "등록된 오더 없음")).foregroundStyle(.secondary)
            }
            ForEach(v.orders) { o in
              Divider()
              OrderRow(s: s, p: p, v: v, o: o)
            }
          }.card()
          HStack {
            Heading(t("Billing", "수납"))
            Spacer()
            Text(t("Due  ", "미수금  ") + won(v.due)).font(.headline.monospacedDigit())
            Button(t("Ledger", "원장")) { present(.ledger, v) }
          }.card()
        }
        DisclosureGroup(t("Activity log", "변경 이력") + " · \(v.events.count)") {
          ForEach(v.events.reversed()) { e in
            Divider()
            HStack(alignment: .top) {
              Text(moment(e.date)).foregroundStyle(.secondary)
              Text(e.actor)
              Text(eventLabel(e.action)).fontWeight(.medium)
              Text(e.detail)
              Spacer()
            }.font(.callout)
          }
        }.card()
      } else {
        ContentUnavailableView {
          Label(t("No encounters", "진료 내역 없음"), systemImage: "calendar")
        } actions: {
          Button(t("New visit", "예약·접수")) { s.sheet = .workflow(Workflow(p, .book)) }
        }
      }
    }
  }
  func present(_ kind: Flow, _ v: Encounter) { s.sheet = .workflow(Workflow(p, kind, v)) }
  func summary(_ v: Encounter) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        VStack(alignment: .leading) {
          Text(v.reason).font(.title2.bold())
          Text(v.department + "  ·  " + v.clinician + "  ·  " + moment(v.start)).foregroundStyle(
            .secondary)
        }
        Spacer()
        Badge(text: v.stage.label, color: v.stage.color)
        EncounterActions(s: s, p: p, v: v)
        if v.stage == .completed { Button(t("Addendum", "추가 기록")) { present(.addendum, v) } }
        if [.completed, .examining].contains(v.stage) {
          Menu("PDF") {
            ForEach(CopyKind.allCases, id: \.self) { kind in
              Button(kind.title) { export(v, kind) }
            }
          }.fixedSize()
        }
      }
      if !v.diagnosis.isEmpty {
        Text(v.diagnosis + "   " + v.code).font(.headline).foregroundStyle(ink)
      }
      ForEach(0..<4, id: \.self) { i in
        if !v.note.fields[i].isEmpty {
          HStack(alignment: .top) {
            Text(soapTitles[i]).frame(width: 112, alignment: .leading).foregroundStyle(.secondary)
            Text(v.note.fields[i]).textSelection(.enabled)
          }
        }
      }
      ForEach(v.addenda) { a in
        Divider()
        Text(t("Addendum · ", "추가 기록 · ") + moment(a.date)).font(.caption)
        Text(a.detail)
      }
    }.card()
  }
  func export(_ v: Encounter, _ kind: CopyKind) {
    let ticket = s.session
    let panel = NSSavePanel()
    panel.nameFieldStringValue = "OpenHealth-EMR.pdf"
    panel.allowedContentTypes = [.pdf]
    panel.message = t(
      "This PDF contains unencrypted personal information. Save it in a private location.",
      "암호화되지 않은 개인 정보가 포함됩니다. 안전한 위치에 저장하세요.")
    guard panel.runModal() == .OK, let url = panel.url, !s.locked, s.session == ticket,
      s.chart == p, s.desk == nil
    else { return }
    do {
      let title =
        (s.demo ? t("SAMPLE · ", "예시 · ") : "") + kind.title + " · " + t("Local copy", "기록 사본")
      try Printout.pdf(
        title: title, patient: p.name + " · " + p.mrn + " · " + p.birth, lines: kind.lines(v)
      ).write(to: url, options: .atomic)
    } catch { s.banner = t("Could not save PDF.", "PDF를 저장하지 못했습니다.") }
  }
}
let soapTitles = [
  t("S · Subjective", "S · 주관적 소견"), t("O · Objective", "O · 객관적 소견"),
  t("A · Assessment", "A · 평가"), t("P · Plan", "P · 계획"),
]
enum CopyKind: Int, CaseIterable {
  case summary, rx, referrals, receipt
  var title: String {
    [
      t("Visit summary", "진료 요약"), t("Medication orders", "처방 내역"), t("Referrals", "의뢰 내역"),
      t("Account statement", "수납 내역"),
    ][rawValue]
  }
  func lines(_ v: Encounter) -> [String] {
    var lines = [
      moment(v.start) + " · " + v.department + " · " + v.clinician + " · " + v.stage.label
    ]
    if self == .receipt {
      lines += v.lines.map {
        moment($0.date) + "   " + $0.action.label + " · " + $0.label + "   " + won($0.won)
      }
      return lines + [
        t("Billed  ", "진료비  ") + won(v.billed), t("Paid  ", "수납  ") + won(v.paid),
        t("Due  ", "미수금  ") + won(v.due),
      ]
    }
    lines += [v.reason, v.diagnosis + "  " + v.code]
    if self == .summary {
      lines += zip(soapTitles, v.note.fields).map { $0 + "   " + $1 }
      lines += v.addenda.map { t("Addendum · ", "추가 기록 · ") + moment($0.date) + "  " + $0.detail }
    }
    for o in v.orders
    where o.stage != .cancelled
      && (self == .summary || o.type == (self == .rx ? .prescription : .referral))
    {
      lines += [o.type.label + " · " + o.name, o.prescription?.description ?? "", o.directions]
      if self == .summary {
        lines += [o.stage.label + (o.flagged ? t(" · Flagged", " · 주의 표시") : "") + "  " + o.result]
      }
    }
    return lines.filter { !$0.isEmpty }
  }
}
func eventLabel(_ key: String) -> String {
  if let service = Service(rawValue: key) { return service.label }
  if let stage = VisitStage(rawValue: key) { return stage.label }
  if let entry = TransactionLine.Action(rawValue: key) { return entry.label }
  return [
    "amended": t("Result amended", "결과 정정"), "returnToQueue": t("Back to queue", "대기 복귀"),
    "arrive": t("Check-in", "접수"), "rescheduled": t("Rescheduled", "예약 변경"),
    "start": t("Started", "진료 시작"), "draft": t("Draft", "임시 저장"),
    "addendum": t("Addendum", "추가 기록"), "reported": t("Reported", "결과 입력"),
    "withdraw": t("Withdrawn", "철회"), "reviewed": t("Reviewed", "확인 완료"),
  ][key] ?? key
}
