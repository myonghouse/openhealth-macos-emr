import ImagingViewer
import SwiftUI

@MainActor struct ClinicRecordsView: View {
  let session: IntegratedEMRSession
  let patientID: String
  let localID: UUID
  @State private var pending: Task<Void, Never>?
  @State private var mode = 0
  @State private var error = ""
  @State private var blockedModes: Set<Int> = []
  private var blocked: Bool { blockedModes.contains(mode) }
  @State private var screening: OHScreeningResult?
  @State private var follow = OHFollowUpList()
  @State private var snapshot = BodyHistorySnapshot([])
  @State private var stalePage = false
  @State private var links: ChartPageLinks?
  @State private var visible = 30
  private var panels: [OHBodyPanel] { snapshot.panels }
  private var obsoletePanel: Bool { panel != matchedPanel && !ClinicCollections.current(panel, in: panels) }
  @State private var revisions: BodyRevisionPage?
  @State private var matchedPanel: OHBodyPanel?
  @State private var confirmMatch = false
  @State private var source = "manual"
  @State private var testID = ""
  private var invalidKey: Bool {
    guard panel == nil else { return false }
    if testID.isEmpty { return source.trimmingCharacters(in: .whitespacesAndNewlines) != "manual" }
    return !filled(testID) || !filled(source) || !filled(device)
  }
  @State private var panel: OHBodyPanel?
  @State private var values: [Int: String] = [:]
  @State private var device = ""
  @State private var targets = PanelTargets()
  @State private var measured = Date()
  @State private var reason = ""
  @State private var addendum = ""
  @State private var confirmAppend = false
  @State private var reportReason = ""
  @State private var studies = ImagingPage<OHStudy>()
  @State private var pendingSwitch: ImagingSwitch?
  private enum ImagingSwitch {
    case study(OHStudy)
    case report(OHReport?)
  }
  @State private var preview: EvidencePreview?
  @State private var viewerStudy: WorkstationStudy?
  @State private var seriesIDs: [String] = []
  @State private var detail: OHStudyDetail?
  @State private var reports = ImagingPage<OHReport>()
  @State private var history: [OHReport]?
  @State private var comparedIndex = 0
  @State private var report: OHReport?
  @State private var newPDF = Data()
  @State private var retained: [String] = []
  @State private var findings = [OHFinding()]
  @State private var recommendation = ""
  @State private var impression = ""
  @State private var recipient = ""
  @State private var channel = ""
  @State private var label = ""
  @State private var confirmVoid = false
  @State private var publication: ReportPublication?

  private func run(
    write: Bool = false, _ work: @escaping @MainActor (ClinicRPC) async throws -> Void
  ) {
    guard pending == nil, !write || !blocked, session.verifiedLocalID == localID,
      session.verifiedPatientID == patientID, !session.token.isEmpty,
      let url = try? ServerEMRPolicy.endpoint(session.server)
    else { return }
    error = ""
    pending = Task { @MainActor in
      defer { pending = nil }
      do {
        try Task.checkCancellation()
        try await work(ClinicRPC(origin: url, token: session.token))
      } catch {
        if Task.isCancelled { return }
        if write { blockedModes.insert(mode) }
        switch error {
        case is ClinicDICOM.Problem:
          self.error = t("DICOM unavailable or identity mismatch.", "DICOM 조회 실패 또는 검사 식별자 불일치입니다.")
        case ClinicRPC.Failure.denied: self.error = t("Access denied", "권한이 없습니다.")
        case ClinicRPC.Failure.conflict:
          self.error = t("Conflict. Reload and compare.", "버전 충돌입니다. 재조회 후 대조하세요.")
        default:
          self.error = t("Request failed. Refresh to verify.", "처리 결과를 확인할 수 없습니다. 다시 조회하세요.")
        }
      }
    }
  }

  private func load(_ next: Int, target: ChartPageTarget? = nil) {
    run { c in
      var q = OHPatientQuery()
      q.patientID = patientID
      screening = nil
      revisions = nil
      if next == 3 {
        let list = try await c.listFollowUps(q)
        try FollowUpRules.validate(list, patient: patientID)
        follow = list
      } else if next == 1 {
        let page = try await c.readPanels(q, target: target)
        try Task.checkCancellation()
        matchedPanel = nil
        snapshot = page.0
        links = page.1
        stalePage = false
        visible = 30
      } else {
        if target == nil, let uid = detail?.study.studyUid {
          let patient = patientID
          async let list = c.studyPage(patient)
          async let worklist = c.reportPage(patient, study: uid)
          let pair = try await (list, worklist)
          try Task.checkCancellation()
          studies = pair.0
          reports = pair.1
        } else {
          studies = try await c.studyPage(patientID, target: target)
        }
      }
      if target == nil { blockedModes.remove(next) }
      mode = next
    }
  }
  private func revision(_ version: UInt32 = 0) -> OHRevision {
    var v = OHRevision()
    v.patientID = patientID
    v.requestID = UUID().uuidString
    v.expectedVersion = version
    return v
  }
  private func edit(_ p: OHBodyPanel? = nil, matched: Bool = false) {
    revisions = nil
    if !matched { matchedPanel = nil }
    source = p?.input.source ?? "manual"
    testID = p?.input.testID ?? ""
    panel = p
    targets = PanelTargets(p?.input ?? OHBodyInput())
    measured = Date()
    device = p?.input.deviceID ?? ""
    values = [:]
    for v in p?.input.values ?? [] { values[PanelRules.key(v)] = v.decimalValue }
    reason = ""
  }
  private var entries: [OHBodyValue] {
    PanelRules.template.compactMap { v in
      guard let text = values[PanelRules.key(v)], !text.isEmpty else { return nil }
      var item = v
      item.decimalValue = text
      return item
    }
  }
  private func save(_ void: Bool) {
    guard !obsoletePanel, !invalidKey else { return }
    run(write: true) { c in
      var cmd = OHBodyChange()
      cmd.revision = revision(panel?.version ?? 0)
      cmd.revision.reason = reason
      cmd.panelID = panel?.panelID ?? ""
      if !void {
        cmd.input = panel?.input ?? OHBodyInput()
        if panel == nil {
          cmd.input.measuredAt = MeasurementTime.string(measured)
          cmd.input.source = source.trimmingCharacters(in: .whitespacesAndNewlines)
          cmd.input.deviceID = device.trimmingCharacters(in: .whitespacesAndNewlines)
          cmd.input.testID = testID.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        cmd.input.values = entries
        targets.apply(to: &cmd.input)
      }
      let p: OHBodyPanel
      if void {
        p = try await c.void(cmd)
      } else if panel != nil {
        p = try await c.correct(cmd)
        if !cmd.input.testID.isEmpty && !BodyIdentity.sameMeasurement(p.input, cmd.input) {
          throw ClinicRPC.Failure.invalid
        }
      } else if !cmd.input.testID.isEmpty {
        let reply = try await c.recordOrMatch(cmd)
        try Task.checkCancellation()
        p = try BodyIdentity.resolve(reply, for: cmd)
        if reply.outcome == .existing {
          if let local = panels.first(where: { $0.panelID == p.panelID }), local.version > p.version {
            throw ClinicRPC.Failure.invalid
          }
          matchedPanel = p
          return
        }
      } else {
        p = try await c.record(cmd)
      }
      guard PanelRules.valid(p, patient: patientID), panel == nil || panel?.panelID == p.panelID,
        p.version > cmd.revision.expectedVersion, p.voided == void
      else { throw ClinicRPC.Failure.invalid }
      if links?.next != nil || links?.previous != nil { stalePage = true }
      links = nil
      snapshot = BodyHistorySnapshot([p] + panels.filter { $0.panelID != p.panelID })
      edit()
    }
  }
  @ViewBuilder private func existingMeasurement(_ row: OHBodyPanel) -> some View {
    Section(t("Existing measurement", "기존 검사")) {
      Text(t("Already recorded. No new measurement saved.", "이미 등록된 검사입니다. 새로 저장하지 않았습니다."))
      Text("\(row.panelID) v\(row.version) · " + [row.input.measuredAt, row.input.source,
        row.input.deviceID, row.input.testID].joined(separator: " · "))
      ForEach(row.input.values, id: \.self) { value in
        LabeledContent(PanelRules.label(value), value: value.decimalValue)
      }
      let old = PanelTargets(row.input)
      if !old.weight.isEmpty { LabeledContent(t("Target weight", "목표 체중"), value: old.weight + " kg") }
      if !old.weightChange.isEmpty { LabeledContent(t("Weight adjustment", "체중 조절량"), value: old.weightChange + " kg") }
      if !old.fatChange.isEmpty { LabeledContent(t("Fat adjustment", "지방 조절량"), value: old.fatChange + " kg") }
      if !old.muscleChange.isEmpty { LabeledContent(t("Muscle adjustment", "근육 조절량"), value: old.muscleChange + " kg") }
      if row.voided {
        Text(t("Voided", "무효"))
      } else {
        Button(t("Open saved values for correction", "기존 검사 정정 선택")) { confirmMatch = true }
          .disabled(blocked)
      }
      Button(t("Close comparison", "비교 닫기")) { matchedPanel = nil }
    }
    .confirmationDialog(t("Replace your entries with the saved values for correction?", "입력값을 기존 저장값으로 바꾸고 정정할까요?"),
      isPresented: $confirmMatch) {
      Button(t("Select to correct", "정정 선택")) { edit(row, matched: true) }
      Button(t("Cancel", "취소"), role: .cancel) {}
    }
  }
  private func loadRevisions(_ current: OHBodyPanel, target: ChartPageTarget? = nil) {
    let previous = revisions
    run { c in
      revisions = nil
      guard patientID == current.patientID, target == nil || target?.patientID == patientID
      else { throw ClinicRPC.Failure.invalid }
      var q = OHBodyRevisionQuery()
      q.patientID = patientID
      q.panelID = current.panelID
      q.expectedVersion = current.version
      q.page = ChartPageLinks.request(target)
      let reply = try await c.listRevisions(q)
      try Task.checkCancellation()
      guard session.verifiedPatientID == q.patientID, session.verifiedLocalID == localID
      else { throw ClinicRPC.Failure.invalid }
      revisions = try BodyRevisionPage(reply, current: current, target: target, previous: previous)
    }
  }
  private var bodyForm: some View {
    Group {
      if stalePage {
        Button(t("Refresh pages after saving", "저장 후 페이지 새로고침")) { load(1) }
      }
      ChartPager(links: links) { load(1, target: $0) }
        .disabled(panel != nil || blocked || pending != nil)
      BodyTrends(snapshot: snapshot).equatable()
      Section(t("History", "측정 이력")) {
        if panels.isEmpty { Text(t("No measurements", "등록된 검사가 없습니다")) }
        ForEach(panels.prefix(visible), id: \.panelID) { p in
          DisclosureGroup("\(p.input.measuredAt) · \(p.input.deviceID) · \(p.panelID) v\(p.version)")
          {
            Button(t("Revision history", "정정 이력")) { loadRevisions(p) }
            if p.voided {
              Text(t("Voided", "무효"))
            } else {
              ForEach(p.input.values, id: \.self) { v in
                LabeledContent(PanelRules.label(v), value: v.decimalValue)
              }
              Button(t("Select to correct", "정정 선택")) { edit(p) }
            }
          }
        }
      }
      if let revisions {
        BodyRevisionView(page: revisions, go: { loadRevisions(revisions.current, target: $0) },
          close: { self.revisions = nil }).id(revisions.links?.number)
      }
      if panels.count > visible { Button(t("More history", "이력 더 보기")) { visible += 30 } }
      if let matchedPanel, panel == nil { existingMeasurement(matchedPanel) }
      Section(t("Measurements", "측정값")) {
        if let panel {
          Text([panel.input.measuredAt, panel.input.source, panel.input.deviceID, panel.input.testID].joined(separator: " · "))
        } else {
          DatePicker(t("Measured at", "측정 시각"), selection: $measured)
          Text(MeasurementTime.string(measured)).foregroundStyle(.secondary)
          TextField(t("Device ID", "기기 ID"), text: $device).onChange(of: device) { matchedPanel = nil }
          TextField(t("Measurement source", "측정 원천"), text: $source).onChange(of: source) { matchedPanel = nil }
          TextField(t("External test ID", "외부 검사 번호"), text: $testID).onChange(of: testID) { matchedPanel = nil }
          if invalidKey { Text(t("Enter source, device ID and external test ID together.", "원천, 기기 ID와 외부 검사 번호를 함께 입력하세요.")) }
        }
        ForEach(PanelRules.template, id: \.self) { v in
          TextField(
            PanelRules.label(v),
            text: Binding(
              get: { values[PanelRules.key(v)] ?? "" }, set: { values[PanelRules.key(v)] = $0 }))
        }
        DisclosureGroup(t("Targets (kg)", "목표 (kg)")) {
          TextField(t("Target weight", "목표 체중"), text: $targets.weight)
          TextField(t("Weight adjustment", "체중 조절량"), text: $targets.weightChange)
          TextField(t("Fat adjustment", "지방 조절량"), text: $targets.fatChange)
          TextField(t("Muscle adjustment", "근육 조절량"), text: $targets.muscleChange)
          if !targets.valid { Text(t("Check target numbers", "목표값을 확인하세요")).foregroundStyle(.red) }
        }
        if panel != nil {
          if obsoletePanel {
            Text(
              t("Measurement changed. Reselect the latest panel.", "측정값이 변경됐습니다. 최신 항목을 다시 선택하세요."))
          }
          TextField(t("Reason", "정정 또는 무효 사유"), text: $reason)
          Button(t("New entry", "신규 입력")) { edit() }
          Button(t("Void", "무효 처리"), role: .destructive) { confirmVoid = true }.disabled(
            blocked || obsoletePanel
              || reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        Button(panel == nil ? t("Record measurements", "측정 등록") : t("Correct", "측정 정정")) {
          save(false)
        }
        .disabled(
          blocked || obsoletePanel || invalidKey || (matchedPanel != nil && panel == nil) || !targets.valid || !PanelRules.valid(entries)
            || (panel != nil && reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
      }
    }
  }
  private func select(_ r: OHReport? = nil) {
    preview = nil
    report = r
    newPDF = Data()
    retained = r?.input.attachmentRefs ?? []
    findings = r?.input.findings ?? []
    if findings.isEmpty { findings = [OHFinding()] }
    recommendation = r?.input.recommendation ?? ""
    impression = r?.input.impression ?? ""
    history = nil
    addendum = ""
    reportReason = ""
    recipient = ""
    channel = ""
  }
  private var dirtyReport: Bool {
    let original = report?.input.findings ?? []
    return !newPDF.isEmpty || retained != (report?.input.attachmentRefs ?? [])
      || findings != (original.isEmpty ? [OHFinding()] : original)
      || recommendation != (report?.input.recommendation ?? "")
      || impression != (report?.input.impression ?? "")
  }
  private func requestSwitch(_ change: ImagingSwitch) {
    var dirty = dirtyReport || !addendum.isEmpty || !reportReason.isEmpty || !recipient.isEmpty || !channel.isEmpty
    if case .study = change { dirty = dirty || !label.isEmpty }
    if dirty && detail != nil { pendingSwitch = change } else { applySwitch(change) }
  }
  private func applySwitch(_ change: ImagingSwitch) {
    switch change {
    case .report(let r): select(r)
    case .study(let s): open(s)
    }
  }
  private func loadReports(_ study: String, target: ChartPageTarget? = nil) {
    run { c in
      reports = try await c.reportPage(patientID, study: study, target: target)
    }
  }
  private func open(_ s: OHStudy) {
    run { c in
      let (d, worklist) = try await c.readImaging(patientID, study: s.studyUid)
      try Task.checkCancellation()
      reports = worklist
      seriesIDs = []
      detail = d
      label = ""
      select()
    }
  }
  private func mark(_ frame: OHFrame, _ study: OHStudy) {
    run(write: true) { c in
      var cmd = OHAnnotationChange()
      cmd.revision = revision()
      cmd.input.studyUid = study.studyUid
      cmd.input.frame = frame
      cmd.input.label = label
      let a = try await c.saveAnnotationRevision(cmd)
      guard a.patientID == patientID, a.input.studyUid == study.studyUid, a.input.frame == frame,
        !a.annotationID.isEmpty, a.version > 0
      else { throw ClinicRPC.Failure.invalid }
      detail?.annotations.append(a)
      label = ""
    }
  }
  private var canAppend: Bool {
    guard let report, report.status == .final || report.status == .amended,
      ClinicCollections.current(report, in: reports.rows),
      let latest = reports.rows.first(where: { $0.reportID == report.reportID }) else { return false }
    return latest.canAppendAddendum && latest.validAddenda
  }

  private var appendReady: Bool {
    canAppend && !blocked && !dirtyReport && filled(addendum) && reportReason.isEmpty
      && recipient.isEmpty && channel.isEmpty
  }

  private func update(_ op: ReportOperation, _ study: OHStudy) {
    guard op == .append ? appendReady : addendum.isEmpty else { return }
    let action: ReportPublication? = op == .issue ? .final : op == .preliminary ? .preliminary : nil
    if let action {
      guard !blocked, report?.input.studyUid == study.studyUid,
        action.allowed(report, in: reports.rows, dirty: dirtyReport) else { return }
    }
    run(write: true) { c in
      var cmd = OHReportChange()
      cmd.revision = revision(report?.version ?? 0)
      cmd.reportID = report?.reportID ?? ""
      if op == .draft || op == .amend {
        cmd.input = report?.input ?? OHReportInput()
        cmd.input.studyUid = study.studyUid
        cmd.input.visitID = study.visitID
        cmd.input.orderID = study.orderID
        cmd.input.attachmentRefs = retained
        cmd.newPdf = newPDF
        cmd.input.findings = findings
        cmd.input.recommendation = recommendation
        cmd.input.impression = impression
      }
      let r: OHReport
      switch op {
      case .draft: r = try await c.saveDraft(cmd)
      case .preliminary: r = try await c.publishPreliminary(cmd)
      case .issue: r = try await c.issue(cmd)
      case .amend:
        cmd.revision.reason = reportReason.trimmingCharacters(in: .whitespacesAndNewlines)
        r = try await c.amend(cmd)
      case .append:
        cmd.addendumText = addendum.trimmingCharacters(in: .whitespacesAndNewlines)
        r = try await c.appendAddendum(cmd)
      case .acknowledge:
        guard let report else { throw ClinicRPC.Failure.invalid }
        cmd.acknowledgeVersion = report.contentVersion == 0 ? report.version : report.contentVersion
        r = try await c.acknowledge(cmd)
      case .notify:
        guard let report, report.contentVersion > 0, report.contentVersion <= report.version
        else { throw ClinicRPC.Failure.invalid }
        cmd.notification.recipient = recipient.trimmingCharacters(in: .whitespacesAndNewlines)
        cmd.notification.channel = channel.trimmingCharacters(in: .whitespacesAndNewlines)
        cmd.notification.contentVersion = report.contentVersion
        cmd.notification.requestID = cmd.revision.requestID
        cmd.notification.sentAt = ISO8601DateFormatter().string(from: Date())
        r = try await c.recordNotification(cmd)
      }
      if let action {
        guard let report, action.accepts(r, for: report) else { throw ClinicRPC.Failure.invalid }
      }
      if op == .draft {
        guard r.status == .draft else { throw ClinicRPC.Failure.invalid }
      } else if action == nil {
        guard let report, op.acceptsChange(r, for: report, text: cmd.addendumText,
          sent: cmd.hasNotification ? cmd.notification : nil)
        else { throw ClinicRPC.Failure.invalid }
      }
      if op == .amend {
        var expected = cmd.input
        expected.attachmentRefs = r.input.attachmentRefs
        guard r.reason == cmd.revision.reason, r.input == expected else { throw ClinicRPC.Failure.invalid }
      }
      let retainedAttachments =
        (op == .draft || op == .amend)
        ? ReportPDF.accepted(r, for: cmd, previous: report?.input.attachmentRefs ?? []) : r.input.attachmentRefs == report?.input.attachmentRefs
      guard retainedAttachments,
        r.patientID == patientID, r.input.studyUid == study.studyUid, !r.reportID.isEmpty,
        report == nil || r.reportID == report?.reportID, r.version >= (report?.version ?? 1)
      else { throw ClinicRPC.Failure.invalid }
      reports.links = nil
      reports.rows.removeAll { $0.reportID == r.reportID }
      reports.rows.insert(r, at: 0)
      select(r)
    }
  }
  private func readHistory(_ r: OHReport) {
    run { c in
      history = nil
      var q = OHReportQuery()
      q.patientID = patientID
      q.reportID = r.reportID
      q.studyUid = r.input.studyUid
      q.expectedVersion = r.version
      guard r.patientID == patientID, q.studyUid == detail?.study.studyUid
      else { throw ClinicRPC.Failure.invalid }
      let h = try await c.readHistory(q)
      try Task.checkCancellation()
      comparedIndex = 0
      history = try ReportPDF.priorReports(h, current: r)
    }
  }

  @ViewBuilder private func comparison(_ rows: [OHReport], current: OHReport, study: OHStudy) -> some View {
    if rows.indices.contains(comparedIndex) {
      let prior = rows[comparedIndex]
      let changes = ReportPDF.changes(from: prior, to: current)
      Picker(t("Compare revision", "비교할 버전"), selection: $comparedIndex) {
        ForEach(rows.indices, id: \.self) { index in
          let r = rows[index]
          Text("v\(r.version) · \(r.signedAt) \(r.reason)").tag(index)
        }
      }
      Text(t("PDF · Kept \(changes.kept) · Added \(changes.added) · Removed \(changes.removed)",
        "PDF · 유지 \(changes.kept) · 추가 \(changes.added) · 제외 \(changes.removed)"))
      ForEach([prior, current], id: \.version) { h in
        VStack(alignment: .leading) {
          Text((h.version == current.version ? t("Current saved", "현재 저장본") : t("Previous", "이전 저장본"))
            + " v\(h.version) · \(h.status.displayName)").font(.headline)
          Text("\(h.signedBy) \(h.signedAt) \(h.reason)")
          ForEach(h.input.findings.indices, id: \.self) { index in
            let f = h.input.findings[index]
            Text([f.location, f.side, f.text, f.size, f.unit].filter { !$0.isEmpty }.joined(separator: " · "))
          }
          LabeledContent(t("Impression", "결론"), value: h.input.impression)
          LabeledContent(t("Recommendation", "권고"), value: h.input.recommendation)
          entries(h)
          attachments(h, study: study, editing: false)
        }.textSelection(.enabled)
      }
    } else { Text(t("No prior revision", "이전 버전 없음")) }
    Button(t("Close comparison", "비교 닫기")) { history = nil }
  }
  @ViewBuilder private func attachments(_ r: OHReport, study: OHStudy, editing: Bool) -> some View {
    ForEach(Array(r.input.attachmentRefs.enumerated()), id: \.offset) { index, ref in
      HStack {
        Button("PDF v" + String(r.version) + " · " + String(index + 1)) {
          run { c in
            try await ReportPDF.download(
              c, patient: patientID, study: study.studyUid, report: r, ref: ref)
          }
        }
        if editing {
          Toggle(
            t("Keep in next version", "다음 버전에 유지"),
            isOn: Binding(
              get: { retained.contains(ref) },
              set: { keep in
                retained = r.input.attachmentRefs.filter {
                  $0 == ref ? keep : retained.contains($0)
                }
              }))
        }
      }
    }
  }
  private func filled(_ s: String) -> Bool {
    !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }
  @ViewBuilder private func entries(_ r: OHReport) -> some View {
    ForEach(r.addenda, id: \.version) { a in
      Text(t("Addendum", "추기") + " v\(a.version) · \(a.signedBy) · \(a.signedAt) · \(a.text)")
        .textSelection(.enabled)
    }
    ForEach(r.notifications.indices, id: \.self) { index in
      let item = r.notifications[index]
      let version = item.contentVersion == 0 ? t("Unknown version", "버전 미상") : "v\(item.contentVersion)"
      Text([version, item.recipient, item.channel, item.sentAt].joined(separator: " · "))
    }
    if r.currentReceipt { Text("\(r.acknowledgedBy) · \(r.acknowledgedAt)") }
  }
  @ViewBuilder private func evidenceFrames(_ study: OHStudy) -> some View {
    ForEach(findings.indices, id: \.self) { index in
      ForEach(findings[index].frames, id: \.self) { frame in
        Button(t("Finding", "소견") + " \(index + 1) · " + t("Preview frame", "프레임 미리보기")
          + " \(frame.sopUid) #\(frame.frameNumber)") {
          preview = nil
          run { c in
            let q = try EvidencePreview.query(patient: patientID, study: study.studyUid, frame: frame)
            let reply = try await c.readFramePreview(q)
            try Task.checkCancellation()
            guard session.verifiedPatientID == q.patientID, session.verifiedLocalID == localID,
              detail?.study.studyUid == q.studyUid else { throw ClinicRPC.Failure.invalid }
            preview = try EvidencePreview(reply, for: q)
          }
        }
      }
    }
    if let preview {
      EvidencePreviewView(preview: preview) { self.preview = nil }
    }
  }

  @ViewBuilder private func reportForm(_ study: OHStudy) -> some View {
    let published = report?.status == .final || report?.status == .amended
    let stale = !ClinicCollections.current(report, in: reports.rows)
    let dirty = dirtyReport
    let editable = report == nil || report?.status == .draft || published
    Section(t("Reading", "판독")) {
      Button(t("Refresh reports", "판독 목록 새로고침")) { loadReports(study.studyUid) }
      ChartPager(links: reports.links, listLabel: t("Report pages", "판독 페이지")) {
        loadReports(study.studyUid, target: $0)
      }
      Button(t("New report", "새 판독")) { requestSwitch(.report(nil)) }
      ForEach(reports.rows, id: \.reportID) { r in
        Button(
          "\(r.status.displayName) v\(r.version) · \(r.input.impression) \(r.currentReceipt ? r.acknowledgedAt : "")"
        ) { requestSwitch(.report(r)) }
      }
      if stale { Text(t("Select the current revision before saving.", "최신 판독을 다시 선택하세요.")) }
      if let report {
        Text("\(report.status.displayName) · \(report.reportID) · v\(report.version) · \(report.signedBy) \(report.signedAt)")
          .textSelection(.enabled)
        if published {
          Text(report.hasCurrentNotification ? t("Current notification recorded", "현재 판독 통보 기록 있음")
            : t("No current notification", "현재 판독 통보 기록 없음"))
          if !report.currentReceipt { Text(t("Awaiting acknowledgement", "미확인")) }
        }
        entries(report)
        attachments(report, study: study, editing: editable)
        Button(t("Report history", "판독 이력")) { readHistory(report) }
        if let history { comparison(history, current: report, study: study) }
      }
      evidenceFrames(study)
      ReportFindings(items: $findings, frames: detail?.keyImages ?? []).disabled(!editable)
        .onChange(of: findings) { preview = nil }
      TextField(t("Recommendation", "권고"), text: $recommendation, axis: .vertical).disabled(!editable)
      TextField(t("Impression", "결론"), text: $impression, axis: .vertical).disabled(!editable)
      if published { TextField(t("Reason", "정정 사유"), text: $reportReason) }
      if report == nil || report?.status == .draft || published {
        Button(t("Choose PDF (up to 3 MiB)", "PDF 선택 (최대 3 MiB)")) {
          do { if let data = try ReportPDF.choose() { newPDF = data } } catch {
            self.error = t("Invalid or oversized PDF", "PDF 형식과 크기를 확인하세요.")
          }
        }
        if !newPDF.isEmpty {
          if let report, !report.input.attachmentRefs.isEmpty {
            LabeledContent(t("Previous files removed", "기존 첨부 제외"), value: String(report.input.attachmentRefs.count - retained.count))
          }
          Text(t("PDF will upload when saved", "저장 시 PDF 전송") + " · " + String(newPDF.count) + " B")
          Button(t("Remove selected PDF", "선택 해제")) { newPDF = Data() }
        }
        Button(published ? t("Amend", "판독 정정") : t("Save draft", "초안 저장")) {
          update(published ? .amend : .draft, study)
        }
        .disabled(
          blocked || stale || !ReportFindings.valid(findings) || !filled(impression)
            || (published && (!filled(reportReason) || !addendum.isEmpty || !recipient.isEmpty || !channel.isEmpty)))
      }
      if report?.status == .draft {
        Button(t("Publish preliminary", "예비 판독 발행")) { publication = .preliminary }
          .disabled(blocked || !ReportPublication.preliminary.allowed(report, in: reports.rows, dirty: dirty))
      }
      if report?.status == .draft || report?.status == .preliminary {
        Button(t("Issue report", "판독 확정")) { publication = .final }
          .disabled(blocked || !ReportPublication.final.allowed(report, in: reports.rows, dirty: dirty))
      }
      if published {
        if canAppend || !addendum.isEmpty {
          TextField(t("Addendum text", "추기 내용"), text: $addendum, axis: .vertical)
          Button(t("Append addendum", "추기 발행")) { confirmAppend = true }
            .disabled(!appendReady)
        }
        Button(t("Acknowledge", "수신 확인")) { update(.acknowledge, study) }
          .disabled(blocked || stale || dirty || report?.currentReceipt == true || !addendum.isEmpty || !reportReason.isEmpty || !recipient.isEmpty || !channel.isEmpty)
        Text(t("Log an existing contact. No message will be sent.", "이미 진행한 통보를 기록합니다. 메시지는 발송되지 않습니다."))
          .foregroundStyle(.secondary)
        TextField(t("Recipient", "통보 대상"), text: $recipient)
        TextField(t("Channel", "통보 수단"), text: $channel)
        Button(t("Record notification", "통보 이력 기록")) { update(.notify, study) }
          .disabled(blocked || stale || dirty || !addendum.isEmpty || !reportReason.isEmpty || !filled(recipient) || !filled(channel)
            || report?.contentVersion == 0 || (report?.contentVersion ?? 0) > (report?.version ?? 0))
      }
    }
  }
  private var imagingForm: some View {
    Group {
      Section(t("Studies", "영상 검사")) {
        ChartPager(links: studies.links, listLabel: t("Study pages", "검사 페이지")) {
          load(2, target: $0)
        }
        if studies.rows.isEmpty { Text(t("No imaging studies", "영상 검사가 없습니다")) }
        ForEach(studies.rows, id: \.studyUid) { s in
          Button(
            [
              s.modality, s.performedAt, s.description_p,
              s.accession.isEmpty ? s.studyUid : s.accession,
            ].joined(separator: " · ")
          ) { requestSwitch(.study(s)) }
        }
      }
      if let d = detail {
        Section(d.study.studyUid) {
          Button(t("List DICOM series", "DICOM 시리즈 조회")) {
            run { c in
              seriesIDs = try await ClinicDICOM(rpc: c, study: d.study.studyUid).series()
              if seriesIDs.isEmpty { error = t("No series", "시리즈가 없습니다") }
            }
          }
          ForEach(seriesIDs, id: \.self) { uid in
            Button(t("Open in viewer", "뷰어에서 열기") + " · " + uid) {
              presentSeries(study: d.study.studyUid, series: uid)
            }
          }
          let evidence =
            d.keyImages + findings.flatMap(\.frames) + d.annotations.map { $0.input.frame }
          ForEach(Array(Set(evidence)).sorted { $0.sopUid < $1.sopUid }, id: \.self) { f in
            Button(
              t("Open referenced instance", "근거 영상 열기") + " · " + f.sopUid + " #"
                + String(f.frameNumber)
            ) {
              presentSeries(
                study: d.study.studyUid, series: f.seriesUid,
                instance: f.sopUid, frame: Int(f.frameNumber))
            }.disabled(
              f.frameNumber == 0 || !ClinicDICOM.validUID(f.sopUid)
                || !ClinicDICOM.validUID(f.seriesUid))
          }
          if !evidence.isEmpty {
            Text(
              t(
                "Referenced instances open at the cited frame.",
                "근거 영상은 지정된 프레임에서 열립니다.")
            ).font(.caption)
          }
          ForEach(d.annotations, id: \.annotationID) { a in
            switch a.roiReview {
            case .complete: Text(t("ROI reviewed (annotation only)", "ROI 검토 완료 (주석에만 적용)"))
            case .needsReview: Text(t("ROI needs review", "ROI 검토 필요"))
            case .following: Text(t("ROI follow-up", "ROI 추적 중"))
            default: EmptyView()
            }
            Text("\(a.input.label) · \(a.input.frame.sopUid) #\(a.input.frame.frameNumber)")
          }
          if !d.keyImages.isEmpty { TextField(t("Key image note", "키 이미지 주석"), text: $label) }
          ForEach(d.keyImages, id: \.self) { f in
            Button("\(t("Add note","주석 추가")) · \(f.sopUid) #\(f.frameNumber)") { mark(f, d.study) }
              .disabled(blocked || !filled(label) || f.frameNumber == 0)
          }
        }
        reportForm(d.study)
      }
    }
  }
  private func presentSeries(
    study: String, series: String, instance: String? = nil, frame: Int? = nil
  ) {
    run { rpc in
      let client = ClinicDICOM(rpc: rpc, study: study)
      let server = session.server
      @MainActor func checkContext() throws {
        try Task.checkCancellation()
        guard detail?.study.studyUid == study, session.verifiedLocalID == localID,
          session.verifiedPatientID == patientID, session.token == rpc.token,
          session.server == server
        else { throw ClinicDICOM.Problem.invalid }
      }
      try checkContext()
      let instances: [String]
      if let instance {
        instances = [instance]
      } else {
        instances = try await client.instanceIDs(series)
      }
      try checkContext()
      let result = try await WorkstationStudy.load(
        study: study, series: series,
        instances: instances, frame: frame
      ) { sop in
        try checkContext()
        let data = try await client.verifiedInstance(series, sop: sop)
        try checkContext()
        return data
      }
      try checkContext()
      viewerStudy = result
    }
  }

  var body: some View {
    VStack {
      HStack {
        Button(t("Body composition", "체성분 조회")) { load(1) }
        Button(t("Imaging and reports", "영상 및 판독 조회")) { load(2) }
        Button(t("Follow-ups", "재검 추적")) { load(3) }
        if pending != nil { ProgressView().controlSize(.small) }
        if !error.isEmpty { Text(error).foregroundStyle(.red) }
      }
      Form {
        if mode == 1 { bodyForm }
        if mode == 2 { imagingForm }
        if mode == 3 {
          FollowUps(list: follow, blocked: blocked, result: screening, openResult: { source in
            screening = nil
            guard let source else { return }
            run { c in
              let q = try OHScreeningResult.query(patient: patientID, source: source)
              let row = try await c.readScreeningResult(q)
              try Task.checkCancellation()
              try row.validate(for: q)
              guard session.verifiedPatientID == q.patientID, session.verifiedLocalID == localID
              else { throw ClinicRPC.Failure.invalid }
              screening = row
            }
          }) { cmd, done in
            run(write: true) { c in
              let response = try await c.changeFollowUp(cmd)
              follow = try FollowUpRules.apply(response, command: cmd, to: follow)
              done()
            }
          }
        }
      }.formStyle(.grouped)
    }
    .disabled(pending != nil)
    .confirmationDialog(t("Void measurement?", "측정을 무효 처리합니까?"), isPresented: $confirmVoid) {
      Button(t("Void", "무효 처리"), role: .destructive) { save(true) }
    }
    .confirmationDialog(t("Append to the saved report?", "저장된 판독에 추기를 발행할까요?"), isPresented: $confirmAppend) {
      Button(t("Append addendum", "추기 발행")) {
        if let d = detail { update(.append, d.study) }
      }
      Button(t("Cancel", "취소"), role: .cancel) {}
    }
    .confirmationDialog(t("Publish saved revision?", "저장된 판독본을 발행할까요?"),
      isPresented: Binding(get: { publication != nil }, set: { if !$0 { publication = nil } }),
      presenting: publication
    ) { action in
      Button(action == .final ? t("Issue report", "판독 확정") : t("Publish preliminary", "예비 판독 발행")) {
        if let d = detail { update(action == .final ? .issue : .preliminary, d.study) }
      }
      Button(t("Cancel", "취소"), role: .cancel) {}
    }
    .confirmationDialog(t("Discard unsaved changes and switch?", "저장하지 않은 입력을 버리고 전환할까요?"),
      isPresented: Binding(get: { pendingSwitch != nil }, set: { if !$0 { pendingSwitch = nil } }),
      presenting: pendingSwitch
    ) { change in
      Button(t("Discard and switch", "버리고 전환"), role: .destructive) { applySwitch(change) }
      Button(t("Cancel", "취소"), role: .cancel) {}
    }
    .sheet(item: $viewerStudy) { item in
      if session.verifiedLocalID == localID && session.verifiedPatientID == patientID
        && !session.token.isEmpty && detail?.study.studyUid == item.studyUID
      {
        EmbeddedImagingViewer(source: item)
      }
    }
    .onChange(of: session.token) { _, _ in viewerStudy = nil }
    .onChange(of: session.server) { _, _ in viewerStudy = nil }
    .onChange(of: session.verifiedLocalID) { _, _ in viewerStudy = nil }
    .onChange(of: session.verifiedPatientID) { _, _ in viewerStudy = nil }
    .onDisappear {
      pending?.cancel()
      viewerStudy = nil
    }
  }
}
