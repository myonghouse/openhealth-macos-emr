import SwiftUI

extension OHScreeningResult {
  static func query(patient: String, source: OHFollowUpSource) throws -> OHScreeningQuery {
    guard !patient.isEmpty, source.kind == .screening, source.valid(for: patient)
    else { throw ClinicRPC.Failure.invalid }
    var q = OHScreeningQuery()
    q.patientID = patient
    q.screeningID = source.recordID
    q.version = source.version
    return q
  }

  func validate(for q: OHScreeningQuery) throws {
    func filled(_ value: String) -> Bool {
      !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    guard hasIdentity, identity.patientID == q.patientID, identity.screeningID == q.screeningID,
      identity.version == q.version, FollowUpRules.date(screeningDate), filled(summary)
    else { throw ClinicRPC.Failure.invalid }
    var panelIDs = Set<String>()
    for citation in bodyCitations {
      let prior = citation.cited
      let latest = citation.latest
      let before = prior.input
      let now = latest.input
      guard PanelRules.valid(prior, patient: q.patientID), PanelRules.valid(latest, patient: q.patientID),
        filled(prior.panelID), panelIDs.insert(prior.panelID).inserted, prior.panelID == latest.panelID,
        !prior.voided, latest.version >= prior.version,
        before.screeningID == q.screeningID, now.screeningID == q.screeningID,
        filled(before.measuredAt), before.measuredAt == now.measuredAt,
        before.source == now.source, before.deviceID == now.deviceID, before.testID == now.testID,
        latest.version > prior.version || (!latest.voided && BodyIdentity.sameMeasurement(before, now))
      else { throw ClinicRPC.Failure.invalid }
    }
    var ids = Set<String>()
    for link in reports {
      let r = link.report
      guard link.study.patientID == q.patientID, filled(link.study.studyUid),
        r.patientID == q.patientID, r.input.studyUid == link.study.studyUid, filled(r.input.impression),
        filled(r.reportID), ids.insert(r.reportID).inserted, r.status == .final || r.status == .amended,
        r.contentVersion > 0, r.validAddenda, filled(r.signedBy), filled(r.signedAt)
      else { throw ClinicRPC.Failure.invalid }
    }
  }

  func linkedTasks(_ list: OHFollowUpList) -> [OHFollowUpTask] {
    var versions = [String: UInt32]()
    for link in reports { versions[link.report.reportID] = link.report.contentVersion }
    return list.tasks.filter { task in
      let source = task.source
      guard task.patientID == identity.patientID, source.patientID == identity.patientID else { return false }
      switch source.kind {
      case .screening: return source.recordID == identity.screeningID && source.version == identity.version
      case .imagingReport: return versions[source.recordID] == source.version
      default: return false
      }
    }
  }
}

struct ScreeningDetail: View {
  let row: OHScreeningResult
  let list: OHFollowUpList
  let close: () -> Void

  var body: some View {
    let tasks = row.linkedTasks(list)
    Section(t("Screening result", "검진 결과")) {
      Text("\(row.screeningDate) · \(row.identity.screeningID) · v\(row.identity.version)")
      Text(row.summary).textSelection(.enabled)
      if !row.recommendation.isEmpty {
        LabeledContent(t("Recommendation", "권고"), value: row.recommendation)
      }
      ForEach(row.bodyCitations, id: \.cited.panelID) { citation in
        let panel = citation.cited
        Text(t("Body composition", "체성분") + " · \(panel.panelID) · \(panel.input.measuredAt) · \(panel.input.deviceID)")
        MeasurementValues(panel: panel, label: t("Cited measurement", "검진 인용본"))
        if panel.version != citation.latest.version {
          MeasurementValues(panel: citation.latest, label: t("Latest measurement", "최신본"))
        }
      }
      if row.reports.isEmpty { Text(t("No linked reports", "연결된 판독 없음")) }
      ForEach(row.reports, id: \.report.reportID) { link in
        let r = link.report
        VStack(alignment: .leading, spacing: 5) {
          Text("\(link.study.modality) · \(link.study.description_p) · \(link.study.studyUid) · \(r.reportID) v\(r.contentVersion)").font(.headline)
          Text("\(r.signedBy) · \(r.signedAt)")
          ForEach(r.input.findings.indices, id: \.self) { index in
            let f = r.input.findings[index]
            Text([f.location, f.side, f.text, f.size, f.unit].filter { !$0.isEmpty }.joined(separator: " · "))
          }
          LabeledContent(t("Impression", "결론"), value: r.input.impression)
          if !r.input.recommendation.isEmpty {
            LabeledContent(t("Recommendation", "권고"), value: r.input.recommendation)
          }
          ForEach(r.addenda, id: \.version) { a in
            Text(t("Addendum", "추기") + " v\(a.version) · \(a.text) · \(a.signedBy) · \(a.signedAt)")
          }
        }.textSelection(.enabled)
      }
      LabeledContent(t("Linked follow-ups", "연결된 후속 조치"), value: String(tasks.count))
      ForEach(tasks, id: \.taskID) { task in
        let state = task.state == .open ? t("Open", "진행 중")
          : task.state == .completed ? t("Completed", "완료") : t("Cancelled", "취소")
        Text([task.source.summary, task.taskID, task.assignee, task.dueDate, state, task.visitID, task.reason]
          .filter { !$0.isEmpty }.joined(separator: " · "))
      }
      Button(t("Close result", "결과 닫기"), action: close)
    }
  }
}
