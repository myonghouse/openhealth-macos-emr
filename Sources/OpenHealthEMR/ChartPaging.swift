import SwiftUI

struct ChartPageTarget: Sendable {
  let patientID: String
  let number: UInt32
  let token: String
  let snapshotID: String
}

struct ChartPageLinks: Sendable {
  static let limit = 100
  let number: UInt32
  let previous: ChartPageTarget?
  let next: ChartPageTarget?

  static func request(_ target: ChartPageTarget?) -> OHChartPageRequest {
    var request = OHChartPageRequest()
    request.limit = UInt32(limit)
    request.token = target?.token ?? ""
    request.snapshotID = target?.snapshotID ?? ""
    return request
  }

  static func validate(_ info: OHChartPageInfo?, patient: String, count: Int,
                       target: ChartPageTarget?) throws -> Self? {
    func present(_ text: String) -> Bool {
      !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    guard present(patient), target == nil || target?.patientID == patient
    else { throw ClinicRPC.Failure.invalid }
    guard let info else {
      guard target == nil else { throw ClinicRPC.Failure.invalid }
      return nil
    }
    guard present(info.snapshotID), info.number == (target?.number ?? 1),
      target == nil || target?.snapshotID == info.snapshotID,
      count <= limit, count > 0 || (info.number == 1 && info.nextToken.isEmpty),
      (info.number > 1) == !info.previousToken.isEmpty,
      info.nextToken.isEmpty || (info.nextToken != info.previousToken && info.number < UInt32.max)
    else { throw ClinicRPC.Failure.invalid }
    func link(_ token: String, forward: Bool) throws -> ChartPageTarget? {
      if token.isEmpty { return nil }
      guard present(token), token != target?.token else { throw ClinicRPC.Failure.invalid }
      return ChartPageTarget(patientID: patient, number: forward ? info.number + 1 : info.number - 1,
                             token: token, snapshotID: info.snapshotID)
    }
    return try Self(number: info.number, previous: link(info.previousToken, forward: false),
                    next: link(info.nextToken, forward: true))
  }
}

struct ChartPager: View {
  let links: ChartPageLinks?
  var listLabel: String? = nil
  let go: (ChartPageTarget) -> Void
  var body: some View {
    if let links, links.previous != nil || links.next != nil {
      HStack {
        if let previous = links.previous {
          Button(t("Previous page", "이전 페이지")) { go(previous) }
        }
        if let listLabel {
          Text(listLabel + " · " + String(links.number))
        } else {
          Text(t("Page \(links.number) · trends on this page", "\(links.number)쪽 · 현재 페이지 기준 추세"))
        }
        if let next = links.next {
          Button(t("Next page", "다음 페이지")) { go(next) }
        }
      }
    }
  }
}
