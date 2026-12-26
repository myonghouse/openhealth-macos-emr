import ChartKit
import SwiftUI

struct PatientBanner: View {
  let p: Member
  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(p.name).font(.title2.weight(.semibold)).lineLimit(1)
      Text(
        [p.mrn, p.birth, p.records.registration.sex, p.relation].filter { !$0.isEmpty }.joined(
          separator: "   ·   ")
      ).font(.callout.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
      let allergies = p.active(.allergy)
      if let first = allergies.first {
        Label {
          Text(
            first.title + " · " + first.note + (allergies.count > 1 ? " +\(allergies.count-1)" : "")
          ).foregroundStyle(.primary)
        } icon: {
          Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
        .lineLimit(2).font(.callout.weight(.medium))
      } else {
        Text(t("Allergies not recorded", "알레르기 기록 없음")).font(.caption).foregroundStyle(.secondary)
      }
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
}
struct WorkDetail: View {
  let s: EMRWorkspace, item: WorkItem, scope: Desk
  var p: Member { item.patient }
  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 12) {
        PatientBanner(p: p)
        Button(t("Open chart", "차트 열기")) {
          s.select(p.id)
          s.tab = .overview
        }
        if scope == .registry || scope == .recalls {
          Button(t("New visit", "예약·접수")) { s.sheet = .workflow(Workflow(p, .book)) }
            .primaryActionStyle()
        }
      }.padding(20)
      Divider()
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          if let v = item.visit {
            HStack {
              VStack(alignment: .leading, spacing: 5) {
                Text(v.reason).font(.title3.weight(.semibold))
                Text(moment(v.start) + "  ·  " + v.department + "  ·  " + v.clinician)
                  .foregroundStyle(.secondary)
              }
              Spacer()
              Badge(text: v.stage.label, color: v.stage.color)
              if scope == .queue {
                EncounterActions(s: s, p: p, v: v)
              } else {
                Button(t("Encounter", "진료실")) { s.focus(p, v) }
              }
            }
            if scope == .billing {
              account(v)
            } else {
              if !v.diagnosis.isEmpty {
                Text(v.diagnosis + "   " + v.code).font(.headline).foregroundStyle(ink)
              }
              if !v.orders.isEmpty {
                Heading(t("Orders & results", "오더·결과"))
                ForEach(v.orders) { o in
                  Divider()
                  OrderRow(s: s, p: p, v: v, o: o)
                }
              }
              if scope == .queue {
                Button {
                  s.sheet = .workflow(Workflow(p, .vitals))
                } label: {
                  Label(t("Record vitals", "활력징후 일괄 입력"), systemImage: "waveform.path.ecg")
                }
                history
              }
            }
          } else {
            if let e = item.reminder {
              Text(e.title).font(.title3.bold())
              Text(moment(e.date) + " · " + e.note)
              Button(t("Mark complete", "완료 처리")) {
                do {
                  var next = e
                  next.closed = true
                  try s.write { try $0.save(next, for: p.id, expecting: e) }
                } catch { s.banner = saveError }
              }
            }
            profile
            history
          }
        }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
      }
    }.background(Color(nsColor: .textBackgroundColor))
  }
  var profile: some View {
    let r = p.records.registration
    let pairs = [
      (t("Contact", "연락처"), p.contact), (t("Address", "주소"), r.address),
      (t("Coverage", "보험"), r.coverage), (t("Emergency contact", "비상 연락처"), r.emergency),
    ]
    return VStack(alignment: .leading, spacing: 10) {
      Heading(t("Registration", "등록 정보"), t("Edit", "수정")) {
        s.select(p.id)
        s.sheet = .profile(p.id)
      }
      ForEach(pairs.indices, id: \.self) { i in
        LabeledContent(pairs[i].0, value: pairs[i].1.isEmpty ? "—" : pairs[i].1)
      }
      Divider()
    }
  }
  var history: some View {
    let entries = p.entries.filter { !$0.closed && $0.date <= Date() }
    return VStack(alignment: .leading, spacing: 9) {
      Heading(t("Recent activity", "최근 기록"), t("Timeline", "진료 이력")) {
        s.select(p.id)
        s.tab = .timeline
      }
      ForEach(entries.prefix(5)) { e in
        Button {
          s.select(p.id)
          s.sheet = .detail(p.id, e)
        } label: {
          RecordRow(row: e)
        }.buttonStyle(.plain)
        Divider()
      }
      if entries.isEmpty { Text(t("No entries yet", "기록 없음")).foregroundStyle(.secondary) }
    }
  }
  func account(_ v: Encounter) -> some View {
    VStack(alignment: .leading, spacing: 15) {
      Divider()
      HStack {
        VStack(alignment: .leading, spacing: 4) {
          Text(t("Balance due", "미수금")).foregroundStyle(.secondary)
          Text(won(v.due)).font(.system(size: 30, weight: .semibold)).monospacedDigit()
        }
        Spacer()
        Button {
          s.sheet = .workflow(Workflow(p, .ledger, v))
        } label: {
          Label(t("Record transaction", "거래 입력"), systemImage: "plus")
        }.primaryActionStyle().tint(ink).controlSize(.large)
      }
      HStack {
        Text(t("Charges  ", "진료비  ") + won(v.billed))
        Divider().frame(height: 14)
        Text(t("Net paid  ", "순수납  ") + won(v.paid))
      }.monospacedDigit().foregroundStyle(.secondary)
      Divider()
      Heading(t("Transactions", "거래 내역"))
      ForEach(v.lines.reversed()) { line in
        HStack(spacing: 12) {
          Image(systemName: line.action == .payment ? "creditcard" : "doc.text").foregroundStyle(
            ink)
          VStack(alignment: .leading, spacing: 4) {
            Text(line.label).fontWeight(.medium)
            Text(moment(line.date) + " · " + line.action.label).font(.callout).foregroundStyle(
              .secondary)
          }
          Spacer()
          Text(([.void, .payment].contains(line.action) ? "−" : "+") + won(line.won))
            .monospacedDigit()
        }
        Divider()
      }
      if v.lines.isEmpty { Text(t("No transactions yet", "거래 내역 없음")) }
      Text(t("Local records in KRW. No payments are processed.", "로컬 원화 기록용입니다. 실제 결제는 처리하지 않습니다."))
        .font(.caption).foregroundStyle(.secondary)
    }
  }
}
