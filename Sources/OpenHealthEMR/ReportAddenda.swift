import Foundation

private func present(_ value: String) -> Bool {
  !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
}

extension OHReport {
  var currentReceipt: Bool {
    (status == .final || status == .amended) && present(signedBy) && present(signedAt)
      && contentVersion > 0 && contentVersion <= version && acknowledgedVersion == contentVersion
      && present(acknowledgedBy) && present(acknowledgedAt)
  }

  var validAddenda: Bool {
    var previous: UInt32 = 0
    for a in addenda {
      guard a.version > previous, a.version <= contentVersion, present(a.text),
        present(a.signedBy), present(a.signedAt) else { return false }
      previous = a.version
    }
    return contentVersion <= version
  }
}

enum ReportOperation {
  case draft, preliminary, issue, amend, append, acknowledge, notify

  func acceptsChange(_ r: OHReport, for saved: OHReport, text: String = "", sent: OHNotification? = nil) -> Bool {
    guard saved.status == .final || saved.status == .amended,
      r.patientID == saved.patientID, r.reportID == saved.reportID,
      r.hasInput, saved.hasInput, r.input.studyUid == saved.input.studyUid,
      (self == .notify) == (sent != nil), r.preservesNotifications(of: saved, sent: sent),
      r.version >= saved.version, saved.validAddenda, r.validAddenda,
      r.addenda.count == saved.addenda.count + (self == .append ? 1 : 0),
      r.addenda.starts(with: saved.addenda), self == .amend || r.input == saved.input
    else { return false }
    switch self {
    case .acknowledge, .notify:
      return r.status == saved.status && r.signedBy == saved.signedBy && r.signedAt == saved.signedAt
        && r.contentVersion == (saved.contentVersion == 0 ? saved.version : saved.contentVersion)
        && (self == .acknowledge ? r.currentReceipt : r.currentReceipt == saved.currentReceipt)
    case .amend, .append:
      guard r.version > saved.version, r.status == .amended, r.contentVersion == r.version,
        present(r.signedBy), present(r.signedAt), r.acknowledgedVersion == 0,
        r.acknowledgedAt.isEmpty, r.acknowledgedBy.isEmpty else { return false }
      if self == .amend { return true }
      guard let a = r.addenda.last else { return false }
      return a.version == r.version && a.text == text.trimmingCharacters(in: .whitespacesAndNewlines)
        && a.signedBy == r.signedBy && a.signedAt == r.signedAt
    default: return false
    }
  }
}
