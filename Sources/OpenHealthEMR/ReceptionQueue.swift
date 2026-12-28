import AppKit
import Combine
import SwiftUI

struct ReceptionScope: Equatable {
  var facility = ""
  var date = ""
  var department = ""
  var valid: Bool {
    !facility.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && FollowUpRules.date(date)
  }
  // The pager key stays on this device and is never sent as a patient identifier.
  var key: String { "\(facility.utf8.count):\(facility)\(date)\(department)" }
}

struct ReceptionSnapshot {
  let rows: [OHReceptionTicket]
  let links: ChartPageLinks?
  init(_ reply: OHReceptionPage, scope: ReceptionScope, target: ChartPageTarget? = nil) throws {
    guard scope.valid, reply.facilityID == scope.facility, reply.serviceDate == scope.date,
      reply.department == scope.department, reply.hasPage else { throw ClinicRPC.Failure.invalid }
    links = try ChartPageLinks.validate(reply.page, patient: scope.key, count: reply.tickets.count, target: target)
    let dates = PatientDates()
    var seen = Set<UInt32>()
    for r in reply.tickets {
      guard r.facilityID == scope.facility, r.serviceDate == scope.date,
        !r.department.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        scope.department.isEmpty || r.department == scope.department,
        r.ticketNumber > 0, seen.insert(r.ticketNumber).inserted,
        [.waiting, .inVisit, .checkout].contains(r.stage), dates.instant(r.checkedInAt) != nil
      else { throw ClinicRPC.Failure.invalid }
    }
    rows = reply.tickets
  }
}

extension ClinicRPC {
  func receptionPage(_ scope: ReceptionScope, target: ChartPageTarget? = nil) async throws -> ReceptionSnapshot {
    guard scope.valid, target == nil || target?.patientID == scope.key else { throw ClinicRPC.Failure.invalid }
    var q = OHReceptionQuery()
    q.facilityID = scope.facility
    q.serviceDate = scope.date
    q.department = scope.department
    q.page = ChartPageLinks.request(target)
    let reply = try await listQueue(q)
    try Task.checkCancellation()
    return try ReceptionSnapshot(reply, scope: scope, target: target)
  }
}

struct ReceptionQueue: View {
  @Environment(\.scenePhase) private var phase
  @State private var scope = ReceptionScope()
  @State private var server = ""
  @State private var token = ""
  @State private var page: ReceptionSnapshot?
  @State private var pending: Task<Void, Never>?
  @State private var failed = false

  private func clear() {
    pending?.cancel()
    pending = nil
    page = nil
    failed = false
  }

  private func load(_ target: ChartPageTarget? = nil) {
    guard pending == nil, !token.isEmpty, scope.valid else { return }
    clear()
    guard let url = try? ServerEMRPolicy.endpoint(server) else { failed = true; return }
    let client = ClinicRPC(origin: url, token: token)
    pending = Task { [scope] in
      do {
        let result = try await client.receptionPage(scope, target: target)
        try Task.checkCancellation()
        page = result
      } catch {
        guard !Task.isCancelled else { return }
        failed = true
      }
      pending = nil
    }
  }

  private func label(_ stage: OHReceptionTicket.Stage) -> String {
    switch stage {
    case .waiting: t("Waiting", "대기")
    case .inVisit: t("In visit", "진료 중")
    case .checkout: t("Checkout", "수납 대기")
    default: t("Unknown", "미확인")
    }
  }

  var body: some View {
    Form {
      Section(t("Reception queue", "기관 접수 대기열")) {
        TextField(t("Server origin", "서버 주소"), text: $server)
        SecureField(t("Staff session token", "직원 세션 토큰"), text: $token)
        TextField(t("Facility ID", "기관 ID"), text: $scope.facility)
        TextField(t("Service date (YYYY-MM-DD)", "진료일 (YYYY-MM-DD)"), text: $scope.date)
        TextField(t("Department (optional)", "진료과 (선택)"), text: $scope.department)
        HStack {
          Button(t("Refresh queue", "대기열 조회")) { load() }
            .disabled(pending != nil || server.isEmpty || token.isEmpty || !scope.valid)
          Button(t("Clear view", "화면 지우기")) { clear(); token = "" }
          if pending != nil { ProgressView().controlSize(.small) }
        }
        if failed { Text(t("Check queue filters and access.", "조회 조건과 대기열 권한을 확인하세요.")) }
      }
      if let page {
        ChartPager(links: page.links, listLabel: t("Queue pages", "대기열 페이지")) { load($0) }
        if page.rows.isEmpty { Text(t("No active tickets", "접수 내역 없음")) }
        ForEach(page.rows, id: \.ticketNumber) { row in
          VStack(alignment: .leading) {
            Text("#\(row.ticketNumber) · \(row.department) · \(label(row.stage))").font(.headline)
            Text(row.checkedInAt)
          }
        }
      }
    }
    .formStyle(.grouped)
    .onChange(of: scope) { clear() }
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
