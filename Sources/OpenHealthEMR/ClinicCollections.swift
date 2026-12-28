import Foundation

enum ClinicCollections {
  static func unique<T>(_ rows: [T], _ id: KeyPath<T, String>) -> Bool {
    var seen = Set<String>()
    return rows.allSatisfy { row in
      let value = row[keyPath: id]
      return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && seen.insert(value).inserted
    }
  }
  static func current(_ panel: OHBodyPanel?, in panels: [OHBodyPanel]) -> Bool {
    guard let panel else { return true }
    return panels.contains {
      $0.patientID == panel.patientID && $0.panelID == panel.panelID && $0.version == panel.version
        && !$0.voided
    }
  }
  static func current(_ report: OHReport?, in reports: [OHReport]) -> Bool {
    guard let report else { return true }
    return reports.contains {
      $0.patientID == report.patientID && $0.reportID == report.reportID
        && $0.version == report.version && $0.input == report.input && $0.addenda == report.addenda
        && $0.notifications == report.notifications
        && $0.contentVersion == report.contentVersion && $0.acknowledgedVersion == report.acknowledgedVersion
        && $0.status == report.status && $0.acknowledgedAt == report.acknowledgedAt
    }
  }
}
extension ClinicRPC {
  func readPanels(_ q: OHPatientQuery, target: ChartPageTarget?) async throws -> (BodyHistorySnapshot, ChartPageLinks?) {
    var request = q
    request.page = ChartPageLinks.request(target)
    let h = try await list(request)
    try Task.checkCancellation()
    let links = try ChartPageLinks.validate(h.hasPage ? h.page : nil, patient: h.patientID,
                                          count: h.panels.count, target: target)
    guard h.patientID == q.patientID, ClinicCollections.unique(h.panels, \.panelID),
      h.panels.allSatisfy({ PanelRules.valid($0, patient: q.patientID) })
    else { throw Failure.invalid }
    return (BodyHistorySnapshot(h.panels), links)
  }
}
