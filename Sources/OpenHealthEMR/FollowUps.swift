import SwiftUI

extension OHFollowUpSource {
  var sourceKey: String { "\(kind.rawValue)|\(version)|\(recordID)" }
  var summary: String {
    [kind == .screening ? t("Screening", "검진") : t("Report", "판독"), title, recordID, "v\(version)"]
      .joined(separator: " · ")
  }
  func valid(for patient: String) -> Bool {
    patientID == patient && [.screening, .imagingReport].contains(kind)
      && !recordID.trimmedFollow.isEmpty && version > 0
  }
}
extension String {
  fileprivate var trimmedFollow: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
enum FollowUpRules {
  static func date(_ raw: String) -> Bool {
    guard raw.utf8.count == 10,
      raw.range(of: #"^[1-9][0-9]{3}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression) != nil
    else { return false }
    let parts = raw.split(separator: "-").compactMap { Int($0) }
    return DateComponents(year: parts[0], month: parts[1], day: parts[2]).isValidDate(
      in: Calendar(identifier: .gregorian))
  }
  static func valid(_ r: OHFollowUpTask, for patient: String) -> Bool {
    (r.state == .completed ? !r.visitID.isEmpty && r.visitID == r.visitID.trimmedFollow : r.visitID.isEmpty)
      && (r.state == .open || r.eligibleVisits.isEmpty)
      && r.eligibleVisits.allSatisfy {
        $0.patientID == patient && !$0.visitID.isEmpty && $0.visitID == $0.visitID.trimmedFollow
          && date($0.visitDate)
      }
      && Set(r.eligibleVisits.map(\.visitID)).count == r.eligibleVisits.count
      && r.patientID == patient && !r.taskID.trimmedFollow.isEmpty && r.version > 0
      && r.source.valid(for: patient) && !r.assignee.trimmedFollow.isEmpty && date(r.dueDate)
      && (r.state == .open || (r.state == .completed && !r.visitID.trimmedFollow.isEmpty)
        || (r.state == .cancelled && !r.reason.trimmedFollow.isEmpty))
  }
  static func validate(_ list: OHFollowUpList, patient: String) throws {
    guard !patient.isEmpty, list.patientID == patient, date(list.clinicDate),
      list.sources.allSatisfy({ $0.valid(for: patient) }),
      list.tasks.allSatisfy({ valid($0, for: patient) }),
      Set(list.tasks.map(\.taskID)).count == list.tasks.count,
      Set(list.sources.map { "\($0.kind.rawValue)|\($0.recordID)" }).count == list.sources.count
    else { throw ClinicRPC.Failure.invalid }
  }
  static func apply(_ r: OHFollowUpTask, command c: OHFollowUpChange, to list: OHFollowUpList)
    throws -> OHFollowUpList
  {
    let prior = list.tasks.first { $0.taskID == r.taskID }
    let state: OHFollowUpTask.State
    switch c.action {
    case .schedule, .reschedule: state = .open
    case .complete:
      guard prior?.eligibleVisits.contains(where: {
        $0.patientID == list.patientID && $0.visitID == c.visitID
      }) == true else { throw ClinicRPC.Failure.invalid }
      state = .completed
    case .cancel: state = .cancelled
    default: throw ClinicRPC.Failure.invalid
    }
    guard c.revision.patientID == list.patientID, c.source.valid(for: list.patientID),
      valid(r, for: list.patientID),
      r.source.sourceKey == c.source.sourceKey,
      ![.cancel, .reschedule].contains(c.action) ||
        (!c.revision.reason.trimmedFollow.isEmpty && r.reason == c.revision.reason),
      r.version > c.revision.expectedVersion, r.state == state, r.visitID == c.visitID,
      c.action == .schedule
        ? prior == nil && c.taskID.isEmpty && c.revision.expectedVersion == 0
          && list.sources.contains(where: { $0.sourceKey == c.source.sourceKey })
        : prior?.state == .open && prior?.version == c.revision.expectedVersion
          && c.taskID == r.taskID && prior?.source.sourceKey == r.source.sourceKey,
      r.dueDate == (c.dueDate.isEmpty ? prior?.dueDate : c.dueDate),
      r.assignee == (c.assignee.isEmpty ? prior?.assignee : c.assignee)
    else { throw ClinicRPC.Failure.invalid }
    var result = list
    result.tasks.removeAll { $0.taskID == r.taskID }
    result.tasks.insert(r, at: 0)
    return result
  }
}
struct FollowUpDraft {
  var source: OHFollowUpSource
  var task: OHFollowUpTask?
  var action: OHFollowUpChange.Action
  var assignee: String
  var due: String
  var visit = ""
  var reason = ""
  var scheduling: Bool { action == .schedule || action == .reschedule }
  var needsReason: Bool { action == .reschedule || action == .cancel }
  func current(_ list: OHFollowUpList) -> Bool {
    if let task {
      return list.tasks.contains {
        $0.taskID == task.taskID && $0.version == task.version && $0.state == .open
          && $0.source.sourceKey == source.sourceKey
      }
    }
    return action == .schedule && list.sources.contains { $0.sourceKey == source.sourceKey }
  }
  func visits(_ list: OHFollowUpList) -> [OHFollowUpVisit] {
    guard action == .complete, let task, current(list),
      let row = list.tasks.first(where: { $0.taskID == task.taskID }),
      FollowUpRules.valid(row, for: list.patientID) else { return [] }
    return row.eligibleVisits
  }
  func command(_ list: OHFollowUpList) -> OHFollowUpChange? {
    guard current(list), source.valid(for: list.patientID),
      [.schedule, .reschedule, .cancel, .complete].contains(action),
      (action == .schedule) == (task == nil),
      !scheduling || (FollowUpRules.date(due) && !assignee.trimmedFollow.isEmpty),
      !needsReason || !reason.trimmedFollow.isEmpty,
      action != .complete || visits(list).contains(where: { $0.visitID == visit })
    else { return nil }
    var c = OHFollowUpChange()
    c.source = source
    c.revision.patientID = list.patientID
    c.revision.expectedVersion = task?.version ?? 0
    c.taskID = task?.taskID ?? ""
    c.action = action
    if needsReason { c.revision.reason = reason.trimmedFollow }
    if scheduling {
      c.assignee = assignee.trimmedFollow
      c.dueDate = due
    }
    if action == .complete { c.visitID = visit.trimmedFollow }
    return c
  }
}
struct FollowUps: View {
  let list: OHFollowUpList
  let blocked: Bool
  let result: OHScreeningResult?
  let openResult: (OHFollowUpSource?) -> Void
  let save: (OHFollowUpChange, @escaping () -> Void) -> Void
  @State private var draft: FollowUpDraft?
  func choose(
    _ source: OHFollowUpSource, _ task: OHFollowUpTask?, _ action: OHFollowUpChange.Action
  ) {
    draft = FollowUpDraft(
      source: source, task: task, action: action, assignee: task?.assignee ?? "",
      due: task?.dueDate ?? list.clinicDate)
  }
  var body: some View {
    Section(list.clinicDate) {
      LabeledContent(
        t("Unnotified", "미통보"), value: String(list.sources.filter { !$0.notified }.count))
      LabeledContent(
        t("Unacknowledged", "미확인"), value: String(list.sources.filter { !$0.acknowledged }.count))
      LabeledContent(
        t("Overdue", "기한 경과"),
        value: String(list.tasks.filter { $0.state == .open && $0.dueDate < list.clinicDate }.count)
      )
      ForEach(list.sources, id: \.sourceKey) { s in
        LabeledContent(s.summary) {
          if s.kind == .screening {
            Button(t("View screening result", "검진 결과 보기")) { openResult(s) }
          }
          Button(t("Schedule follow-up", "재검 등록")) { choose(s, nil, .schedule) }
        }
      }
    }
    if let result {
      ScreeningDetail(row: result, list: list) { openResult(nil) }
    }
    Section(t("Follow-ups", "재검 추적")) {
      if list.tasks.isEmpty { Text(t("No follow-ups", "재검 일정 없음")) }
      ForEach(list.tasks, id: \.taskID) { r in
        VStack(alignment: .leading) {
          Text(r.source.summary)
          Text([r.taskID, r.assignee, r.dueDate, r.visitID, r.reason].joined(separator: " "))
          if r.state == .open {
            if r.dueDate < list.clinicDate { Text(t("Overdue", "기한 경과")).foregroundStyle(.red) }
            HStack {
              Button(t("Reschedule", "일정 변경")) { choose(r.source, r, .reschedule) }
              Button(t("Complete", "완료")) { choose(r.source, r, .complete) }
              Button(t("Cancel", "취소")) { choose(r.source, r, .cancel) }
            }
          } else {
            Text(r.state == .completed ? t("Completed", "완료") : t("Cancelled", "취소"))
          }
        }
      }
    }
    if let binding = Binding($draft) {
      FollowUpEditor(draft: binding, list: list, blocked: blocked) { c in save(c) { draft = nil } }
    }
  }
}
private struct FollowUpEditor: View {
  @Binding var draft: FollowUpDraft
  let list: OHFollowUpList
  let blocked: Bool
  let save: (OHFollowUpChange) -> Void
  var body: some View {
    Section(draft.source.summary) {
      if let task = draft.task { Text(task.taskID) }
      if draft.scheduling {
        TextField(t("Assigned to", "재검 담당자"), text: $draft.assignee)
        TextField(t("Due date (YYYY-MM-DD)", "재검 기한 (YYYY-MM-DD)"), text: $draft.due)
      }
      if draft.needsReason { TextField(t("Reason", "변경 사유"), text: $draft.reason) }
      if draft.action == .complete {
        let options = draft.visits(list)
        Picker(t("Follow-up visit", "후속 방문"), selection: $draft.visit) {
          Text(t("Select a visit", "방문 선택")).tag("")
          ForEach(options, id: \.visitID) { visit in
            Text(visit.visitDate + " · " + visit.visitID).tag(visit.visitID)
          }
        }
        .disabled(options.isEmpty)
        .onChange(of: options, initial: true) {
          if !options.contains(where: { $0.visitID == draft.visit }) { draft.visit = "" }
        }
        if options.isEmpty {
          Text(t("No eligible visits. Refresh the list.", "연결 가능한 방문 없음 · 새로고침하세요"))
        }
      }
      if !draft.current(list) { Text(t("Reselect the latest item.", "최신 항목을 다시 선택하세요.")) }
      Button(
        draft.action == .cancel ? t("Confirm cancellation", "취소 확정") : t("Save follow-up", "재검 저장")
      ) {
        if var cmd = draft.command(list) {
          cmd.revision.requestID = UUID().uuidString
          save(cmd)
        }
      }.disabled(blocked || draft.command(list) == nil)
    }
  }
}
