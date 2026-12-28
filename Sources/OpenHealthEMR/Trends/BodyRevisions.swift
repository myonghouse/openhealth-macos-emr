import SwiftUI

struct BodyRevisionPage {
  let current: OHBodyPanel
  let prior: [OHBodyPanel]
  let links: ChartPageLinks?

  init(_ reply: OHBodyRevisions, current: OHBodyPanel, target: ChartPageTarget? = nil,
       previous: BodyRevisionPage? = nil) throws {
    let original = current.input
    guard current.version > 0, !current.panelID.isEmpty, reply.patientID == current.patientID,
      reply.panelID == current.panelID, reply.currentVersion == current.version, reply.hasPage
    else { throw ClinicRPC.Failure.invalid }
    links = try ChartPageLinks.validate(reply.page, patient: current.patientID,
      count: reply.prior.count, target: target)
    var ceiling = current.version
    for row in reply.prior {
      let v = row.input
      guard PanelRules.valid(row, patient: current.patientID), row.panelID == current.panelID,
        row.version < ceiling, v.source == original.source, v.deviceID == original.deviceID,
        v.testID == original.testID, v.measuredAt == original.measuredAt,
        v.screeningID == original.screeningID, v.visitID == original.visitID
      else { throw ClinicRPC.Failure.invalid }
      ceiling = row.version
    }
    if let target {
      guard let previous, previous.current == current, let old = previous.links,
        let first = previous.prior.first, let last = previous.prior.last, let start = reply.prior.first
      else { throw ClinicRPC.Failure.invalid }
      let forward = target.number > old.number
      let expected = forward ? old.next : old.previous
      guard target.token == expected?.token, target.number == expected?.number,
        target.snapshotID == expected?.snapshotID,
        forward ? start.version < last.version : ceiling > first.version
      else { throw ClinicRPC.Failure.invalid }
    }
    self.current = current
    prior = reply.prior
  }
}

struct BodyRevisionView: View {
  let page: BodyRevisionPage
  let go: (ChartPageTarget) -> Void
  let close: () -> Void
  @State private var index = 0
  var body: some View {
    Section(t("Measurement comparison", "측정 버전 비교")) {
      Text("\(page.current.panelID) · \(page.current.input.measuredAt)")
      ChartPager(links: page.links, listLabel: t("Revision pages", "정정 이력 페이지"), go: go)
      if page.prior.indices.contains(index) {
        Picker(t("Previous measurement version", "이전 측정 버전"), selection: $index) {
          ForEach(page.prior.indices, id: \.self) { i in
            let r = page.prior[i]
            Text("v\(r.version) · \(r.recordedAt) \(r.reason)").tag(i)
          }
        }
        MeasurementValues(panel: page.prior[index], label: t("Previous", "이전 저장본"))
        MeasurementValues(panel: page.current, label: t("Current saved", "현재 저장본"))
      } else {
        Text(t("No prior revision", "이전 버전 없음"))
      }
      Button(t("Close history", "이력 닫기"), action: close)
    }
  }
}

struct MeasurementValues: View {
  let panel: OHBodyPanel
  let label: String
  var body: some View {
    VStack(alignment: .leading) {
      Text("\(label) v\(panel.version)").font(.headline)
      if panel.voided {
        Text(t("Voided", "무효"))
      } else {
        ForEach(panel.input.values, id: \.self) { value in
          LabeledContent(PanelRules.label(value), value: value.decimalValue)
        }
        let targets = PanelTargets(panel.input)
        if !targets.weight.isEmpty { LabeledContent(t("Target weight", "목표 체중"), value: targets.weight + " kg") }
        if !targets.weightChange.isEmpty { LabeledContent(t("Weight adjustment", "체중 조절량"), value: targets.weightChange + " kg") }
        if !targets.fatChange.isEmpty { LabeledContent(t("Fat adjustment", "지방 조절량"), value: targets.fatChange + " kg") }
        if !targets.muscleChange.isEmpty { LabeledContent(t("Muscle adjustment", "근육 조절량"), value: targets.muscleChange + " kg") }
      }
      if !panel.recordedAt.isEmpty { LabeledContent(t("Recorded at", "등록 시각"), value: panel.recordedAt) }
      if !panel.reason.isEmpty { Text(panel.reason) }
    }.textSelection(.enabled)
  }
}
