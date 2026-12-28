import AppKit
import Combine
import SwiftUI

struct FollowUpFilter: Equatable {
  var facility = ""
  var assignee = ""
  var valid: Bool { !facility.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

struct AssignedPage {
  let tasks: [OHFollowUpTask]
  let links: ChartPageLinks?
  let today: String
  let open, late, due: Int

  init(_ r: OHAssignedFollowUpPage, filter: FollowUpFilter, target: ChartPageTarget? = nil) throws {
    today = r.clinicDate
    open = Int(r.openCount)
    late = Int(r.overdueCount)
    due = Int(r.todayCount)
    guard filter.valid, r.facilityID == filter.facility, r.assignee == filter.assignee,
      FollowUpRules.date(today), r.hasPage, late + due <= open else { throw ClinicRPC.Failure.invalid }
    let key = "\(filter.facility.utf8.count):\(filter.facility)\(filter.assignee.utf8.count):\(filter.assignee)\(today)/\(open)/\(late)/\(due)"
    links = try ChartPageLinks.validate(r.page, patient: key, count: r.rows.count, target: target)
    let start = (Int(r.page.number) - 1) * ChartPageLinks.limit
    guard r.rows.count == min(ChartPageLinks.limit, open - start),
      !r.page.nextToken.isEmpty == (start + r.rows.count < open) else { throw ClinicRPC.Failure.invalid }
    var seen = Set<String>()
    var previous = ""
    for (i, row) in r.rows.enumerated() {
      let task = row.task
      guard row.facilityID == filter.facility, row.hasTask, task.state == .open,
        !task.patientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        FollowUpRules.valid(task, for: task.patientID), task.reason.isEmpty, task.eligibleVisits.isEmpty,
        filter.assignee.isEmpty || task.assignee == filter.assignee,
        seen.insert(task.taskID).inserted, task.dueDate >= previous else { throw ClinicRPC.Failure.invalid }
      let position = start + i
      guard position < late ? task.dueDate < today :
        (position < late + due ? task.dueDate == today : task.dueDate > today)
      else { throw ClinicRPC.Failure.invalid }
      previous = task.dueDate
    }
    tasks = r.rows.map(\.task)
  }
}

extension ClinicRPC {
  func assignedPage(_ filter: FollowUpFilter, target: ChartPageTarget? = nil) async throws -> AssignedPage {
    guard filter.valid else { throw ClinicRPC.Failure.invalid }
    var q = OHAssignedFollowUpQuery()
    q.facilityID = filter.facility
    q.assignee = filter.assignee
    q.page = ChartPageLinks.request(target)
    let reply = try await listAssignedFollowUps(q)
    try Task.checkCancellation()
    return try AssignedPage(reply, filter: filter, target: target)
  }
}

struct FollowUpBoard: View {
  @Environment(\.scenePhase) private var phase
  @State private var filter = FollowUpFilter()
  @State private var server = ""
  @State private var token = ""
  @State private var page: AssignedPage?
  @State private var pending: Task<Void, Never>?
  @State private var failed = false

  private func clear() {
    pending?.cancel()
    pending = nil
    page = nil
    failed = false
  }

  private func load(_ target: ChartPageTarget? = nil) {
    guard pending == nil, !token.isEmpty, filter.valid else { return }
    clear()
    guard let url = try? ServerEMRPolicy.endpoint(server) else { failed = true; return }
    let client = ClinicRPC(origin: url, token: token)
    pending = Task { [filter] in
      do {
        let result = try await client.assignedPage(filter, target: target)
        try Task.checkCancellation()
        page = result
      } catch {
        guard !Task.isCancelled else { return }
        failed = true
      }
      pending = nil
    }
  }

  private func summary(_ p: AssignedPage) -> String {
    [p.today, t("Open", "전체") + " " + String(p.open), t("Overdue", "기한 경과") + " " + String(p.late),
      t("Due today", "오늘") + " " + String(p.due)].joined(separator: " · ")
  }

  private func row(_ r: OHFollowUpTask, today: String) -> some View {
    let label = r.dueDate < today ? t("Overdue", "기한 경과") :
      r.dueDate == today ? t("Due today", "오늘") : t("Upcoming", "예정")
    let kind = r.source.kind == .screening ? t("Screening", "검진") : t("Imaging report", "영상 판독")
    return VStack(alignment: .leading) {
      Text("\(r.dueDate) · \(label) · \(r.assignee)").font(.headline)
      Text(t("Patient", "환자") + " " + r.patientID + " · " + t("Task", "재검") + " " + r.taskID)
      Text("\(kind) · \(r.source.recordID) · v\(r.source.version)")
    }
  }

  var body: some View {
    Form {
      Section(t("Facility follow-ups", "기관 재검 목록")) {
        TextField(t("Server origin", "서버 주소"), text: $server)
        SecureField(t("Staff session token", "직원 세션 토큰"), text: $token)
        TextField(t("Facility ID", "기관 ID"), text: $filter.facility)
        TextField(t("Assignee (blank for all)", "담당자 (공란은 전체)"), text: $filter.assignee)
        HStack {
          Button(t("Refresh follow-ups", "재검 목록 조회")) { load() }
            .disabled(pending != nil || server.isEmpty || token.isEmpty || !filter.valid)
          Button(t("Clear view", "화면 지우기")) { clear(); token = "" }
          if pending != nil { ProgressView().controlSize(.small) }
        }
        if failed { Text(t("Check follow-up filters and access.", "조회 조건과 재검 권한을 확인하세요.")) }
      }
      if let page {
        Section(summary(page)) {
          Text(t("The first page refreshes every minute while active.", "활성 창의 첫 페이지는 1분마다 갱신됩니다."))
            .font(.caption)
          ChartPager(links: page.links, listLabel: t("Follow-up pages", "재검 페이지")) { load($0) }
          if page.tasks.isEmpty { Text(t("No open follow-ups", "열린 재검 없음")) }
          ForEach(page.tasks, id: \.taskID) { item in row(item, today: page.today) }
        }
      }
    }
    .formStyle(.grouped)
    .task(id: page?.links?.number) {
      guard page?.links?.number == 1 else { return }
      while !Task.isCancelled {
        do { try await Task.sleep(for: .seconds(60)) } catch { return }
        if phase == .active && page?.links?.number == 1 { load(); return }
      }
    }
    .onChange(of: filter) { clear() }
    .onChange(of: server) { clear(); token = "" }
    .onChange(of: token) { clear() }
    .onDisappear { clear(); token = "" }
    .onChange(of: phase) { if phase == .background { clear(); token = "" } }
    .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidSleepNotification)
      .merge(with: NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification),
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.sessionDidResignActiveNotification))
    ) { _ in clear(); token = "" }
  }
}
