import SwiftUI

struct PatientDates {
  private let iso = ISO8601DateFormatter()
  private let precise = ISO8601DateFormatter()
  init() {
    precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
  }
  func instant(_ value: String) -> Date? {
      guard FollowUpRules.date(String(value.prefix(10))),
        value.range(of: #"^\d{4}-\d\d-\d\dT(?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d(?:\.\d+)?(?:Z|[+-](?:[01]\d|2[0-3]):[0-5]\d)$"#,
          options: .regularExpression) != nil else { return nil }
      return iso.date(from: value) ?? precise.date(from: value)
    }
}

struct InboxPage {
  let messages: [OHMyMessage]
  let links: ChartPageLinks?
  init(_ reply: OHMyMessages, target: ChartPageTarget? = nil) throws {
    let dates = PatientDates()
    guard reply.hasPage, ClinicCollections.unique(reply.messages, \.messageID),
      reply.messages.allSatisfy({ row in
        row.patientID == reply.patientID && dates.instant(row.releasedAt) != nil
          && [row.sender, row.subject, row.text].allSatisfy {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
          }
      }) else { throw ClinicRPC.Failure.invalid }
    links = try ChartPageLinks.validate(reply.page, patient: reply.patientID,
      count: reply.messages.count, target: target)
    messages = reply.messages
  }
}

extension ClinicRPC {
  func inboxPage(_ target: ChartPageTarget?) async throws -> InboxPage {
    var q = OHMyRecordsQuery()
    q.page = ChartPageLinks.request(target)
    let response = try await listMyMessages(q)
    try Task.checkCancellation()
    return try InboxPage(response, target: target)
  }
}

struct MyInbox: View {
  let page: InboxPage
  let go: (ChartPageTarget) -> Void
  var body: some View {
    Section(t("My messages", "받은 메시지")) {
      ChartPager(links: page.links, listLabel: t("Message pages", "메시지 페이지"), go: go)
      if page.messages.isEmpty { Text(t("No messages", "받은 메시지 없음")) }
      ForEach(page.messages, id: \.messageID) { m in
        DisclosureGroup(m.subject + " · " + m.sender + " · " + m.releasedAt) {
          Text(verbatim: m.text).textSelection(.enabled)
        }
      }
    }
  }
}

struct ReleaseHistoryPage {
  let events: [OHMyRelease]
  let links: ChartPageLinks?

  init(_ reply: OHMyReleases, target: ChartPageTarget? = nil) throws {
    let dates = PatientDates()
    guard reply.hasPage, ClinicCollections.unique(reply.events, \.eventID),
      reply.events.allSatisfy({ row in
        row.patientID == reply.patientID && dates.instant(row.occurredAt) != nil &&
          row.version > 0 && [.measurement, .report].contains(row.kind) &&
          [.released, .withdrawn].contains(row.action)
      }) else { throw ClinicRPC.Failure.invalid }
    links = try ChartPageLinks.validate(reply.page, patient: reply.patientID,
      count: reply.events.count, target: target)
    events = reply.events
  }
}

extension ClinicRPC {
  func releaseHistoryPage(_ target: ChartPageTarget?) async throws -> ReleaseHistoryPage {
    var q = OHMyRecordsQuery()
    q.page = ChartPageLinks.request(target)
    let reply = try await listMyReleases(q)
    try Task.checkCancellation()
    return try ReleaseHistoryPage(reply, target: target)
  }
}

struct MyReleaseHistory: View {
  let page: ReleaseHistoryPage
  let go: (ChartPageTarget) -> Void

  var body: some View {
    Section(t("Release history", "공개 이력")) {
      ChartPager(links: page.links, listLabel: t("Release history pages", "공개 이력 페이지"), go: go)
      if page.events.isEmpty { Text(t("No release history", "공개 이력 없음")) }
      ForEach(page.events, id: \.eventID) { row in
        let title = row.kind == .report ? t("Report", "판독문") : t("Measurement", "측정값")
        let action = row.action == .withdrawn ? t("Withdrawn", "공개 철회") : t("Released", "공개")
        VStack(alignment: .leading) {
          Text("\(title) · v\(row.version) · \(action)").font(.headline)
          Text(row.occurredAt)
        }
      }
    }
  }
}
