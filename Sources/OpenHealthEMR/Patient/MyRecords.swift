import AppKit
import Combine
import SwiftUI

// This window never reads the clinician's selected patient or bearer token.
struct MyRecords: View {
  @Environment(\.scenePhase) private var phase
  @State private var server = ""
  @State private var token = ""
  @State private var store = MyRecordsStore()
  private func load(_ target: ChartPageTarget? = nil) {
    store.load(server: server, token: token, target: target)
  }
  var body: some View {
    Form {
      Section(t("My health records", "내 건강 기록")) {
        Text(t("View your appointments, released measurements and report summaries.", "본인의 예약과 공개된 측정값·판독 요약입니다."))
        TextField(t("Server origin", "서버 주소"), text: $server)
        SecureField(t("Personal session token", "본인 세션 토큰"), text: $token)
        HStack {
          Button(t("Load my records", "내 기록 조회")) { load() }
            .disabled(store.busy || token.isEmpty || server.isEmpty)
          Button(t("My appointments", "내 예약 조회")) {
            store.load(server: server, token: token, section: .appointments)
          }.disabled(store.busy || token.isEmpty || server.isEmpty)
          Button(t("My messages", "받은 메시지")) {
            store.load(server: server, token: token, section: .messages)
          }.disabled(store.busy || token.isEmpty || server.isEmpty)
        }
        HStack {
          Button(t("Release history", "공개 이력")) {
            store.load(server: server, token: token, section: .releases)
          }.disabled(store.busy || token.isEmpty || server.isEmpty)
          Button(t("Clear view", "화면 지우기")) { store.clear(); token = "" }
          if store.busy { ProgressView().controlSize(.small) }
        }
        if case .failed = store.state { Text(t("Check the server and self-access permission.", "서버와 본인 조회 권한을 확인하세요.")) }
      }
      if case .releases(let page) = store.state {
        MyReleaseHistory(page: page) { store.load(server: server, token: token, target: $0, section: .releases) }
      }
      if case .messages(let page) = store.state {
        MyInbox(page: page) { store.load(server: server, token: token, target: $0, section: .messages) }
      }
      if case .booking(let row) = store.state {
        let status = row.state == .cancelled ? t("Cancelled", "취소") :
          row.state == .confirmed ? t("Confirmed", "확정") : t("Requested", "신청")
        Text("\(row.clinic) · \(row.service) · \(row.startsAt) · \(status)")
      }
      if case .confirmation(let reference) = store.state {
        Text(t("Request received", "신청 접수") + " · " + reference)
      } else if case .uncertain = store.state {
        Text(t("Receipt unknown. Reload appointments to check.", "접수 여부가 불분명합니다. 내 예약을 다시 조회하세요."))
      }
      if case .appointments(let page) = store.state {
        MyAppointmentList(page: page, change: { store.change($0, server: server, token: token) },
          request: { store.request($0, server: server, token: token) }) { store.load(server: server, token: token, target: $0, section: .appointments) }
      }
      if case .loaded(let result) = store.state {
        ChartPager(links: result.links) { load($0) }
        if result.history.panels.isEmpty { Text(t("No released readings", "공개된 측정값 없음")) }
        BodyTrends(snapshot: result.history).equatable()
        Section(t("Measurements", "측정값")) {
          ForEach(result.history.panels, id: \.panelID) { panel in
            DisclosureGroup(panel.input.measuredAt + " · " + panel.panelID) {
              ForEach(panel.input.values, id: \.self) { v in
                LabeledContent(PanelRules.label(v), value: v.decimalValue)
              }
            }
          }
        }
        Section(t("Reports", "판독 요약")) {
          if result.reports.isEmpty { Text(t("No released reports", "공개된 판독 없음")) }
          ForEach(result.reports, id: \.reportID) { report in
            DisclosureGroup(report.title + " · v" + String(report.version)) {
              Text(report.releasedAt)
              Text(report.summary)
            }
          }
        }
      }
    }
    .formStyle(.grouped)
    .onChange(of: server) { store.clear(); token = "" }
    .onChange(of: token) { store.clear() }
    .onDisappear { store.clear(); token = "" }
    .onChange(of: phase) { if phase == .background { store.clear(); token = "" } }
    .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidSleepNotification)
      .merge(with: NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification),
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.sessionDidResignActiveNotification))
    ) { _ in store.clear(); token = "" }
  }
}
