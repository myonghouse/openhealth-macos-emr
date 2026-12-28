import Foundation
import Observation

struct ReleasedRecords {
  let history: BodyHistorySnapshot
  let reports: [OHReleasedReport]

  let links: ChartPageLinks?
  init(_ result: OHMyRecords, target: ChartPageTarget? = nil) throws {
    links = try ChartPageLinks.validate(result.hasPage ? result.page : nil, patient: result.patientID,
      count: result.measurements.count + result.reports.count, target: target)
    let patient = result.patientID
    let iso = ISO8601DateFormatter()
    let precise = ISO8601DateFormatter()
    precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    func dated(_ value: String) -> Bool {
      iso.date(from: value) != nil || precise.date(from: value) != nil
    }
    func present(_ value: String) -> Bool {
      !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    guard present(patient),
      ClinicCollections.unique(result.measurements, \.panelID),
      ClinicCollections.unique(result.reports, \.reportID),
      result.reports.allSatisfy({
        $0.patientID == patient && $0.version > 0 && present($0.title)
          && present($0.summary) && dated($0.releasedAt)
      }) else { throw ClinicRPC.Failure.invalid }
    reports = result.reports
    history = try BodyHistorySnapshot(result.measurements.map { row in
      guard row.patientID == patient, PanelRules.valid(row.values), dated(row.measuredAt)
      else { throw ClinicRPC.Failure.invalid }
      var p = OHBodyPanel()
      p.patientID = patient
      p.panelID = row.panelID
      p.input.measuredAt = row.measuredAt
      p.input.deviceID = row.deviceLabel
      p.input.source = row.source
      p.input.values = row.values
      return p
    })
  }
}


extension ClinicRPC {
  // Decode and build the trend index outside the main actor.
  func releasedPage(_ target: ChartPageTarget?) async throws -> ReleasedRecords {
    var query = OHMyRecordsQuery()
    query.page = ChartPageLinks.request(target)
    let reply = try await readMyRecords(query)
    try Task.checkCancellation()
    return try ReleasedRecords(reply, target: target)
  }
}

@MainActor @Observable final class MyRecordsStore {
  enum Section { case records, appointments, messages, releases }
  enum State {
    case idle, loading, loaded(ReleasedRecords), appointments(AppointmentPage), messages(InboxPage), releases(ReleaseHistoryPage), booking(OHMyAppointment), confirmation(String), uncertain, failed
  }
  private(set) var state: State = .idle
  @ObservationIgnored private var pending: Task<Void, Never>?
  var busy: Bool { if case .loading = state { return true }; return false }

  func clear() {
    pending?.cancel()
    pending = nil
    state = .idle
  }

  func load(server: String, token: String, target: ChartPageTarget? = nil, section: Section = .records) {
    guard !busy else { return }
    guard let url = try? ServerEMRPolicy.endpoint(server), !token.isEmpty else {
      state = .failed
      return
    }
    let client = ClinicRPC(origin: url, token: token)
    switch section {
    case .releases: perform { .releases(try await client.releaseHistoryPage(target)) }
    case .messages: perform { .messages(try await client.inboxPage(target)) }
    case .appointments:
      perform { .appointments(try await client.appointmentPage(target)) }
    case .records:
      fetch { try await client.releasedPage(target) }
    }
  }

  func change(_ offer: OHMyBookingOffer, server: String, token: String) {
    guard case .appointments(let page) = state, page.offers.contains(offer),
      let url = try? ServerEMRPolicy.endpoint(server), !token.isEmpty else { return }
    let client = ClinicRPC(origin: url, token: token)
    let q = offer.command()
    perform {
      do {
        let receipt = try await client.changeMyAppointment(q)
        return .booking(try offer.result(receipt, for: q))
      } catch { return .uncertain }
    }
  }

  func request(_ row: OHMyAppointment, server: String, token: String) {
    guard case .appointments(let page) = state, page.rows.contains(row),
      let url = try? ServerEMRPolicy.endpoint(server), !token.isEmpty,
      let q = try? row.visitRequest() else { return }
    let client = ClinicRPC(origin: url, token: token)
    perform {
      do {
        let reply = try await client.requestVisitConfirmation(q)
        return .confirmation(try row.visitReference(reply, for: q))
      } catch { return .uncertain }
    }
  }

  func fetch(_ work: @escaping () async throws -> ReleasedRecords) {
    perform { .loaded(try await work()) }
  }

  private func perform(_ work: @escaping @MainActor () async throws -> State) {
    clear()
    state = .loading
    pending = Task { [weak self] in
      do {
        try Task.checkCancellation()
        let result = try await work()
        try Task.checkCancellation()
        self?.state = result
      } catch {
        guard !Task.isCancelled else { return }
        self?.state = .failed
      }
      self?.pending = nil
    }
  }
}
