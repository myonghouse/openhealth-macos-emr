import Foundation

enum ReportPublication {
  case preliminary, final

  func allowed(_ saved: OHReport?, in rows: [OHReport], dirty: Bool) -> Bool {
    guard let saved, !dirty, saved.version > 0, !saved.reportID.isEmpty,
      !saved.input.studyUid.isEmpty, !saved.input.impression.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      ReportFindings.valid(saved.input.findings),
      ClinicCollections.current(saved, in: rows),
      let current = rows.first(where: { $0.reportID == saved.reportID }),
      current.input == saved.input else { return false }
    switch self {
    case .preliminary: return saved.status == .draft && current.canPublishPreliminary
    case .final: return (saved.status == .draft || saved.status == .preliminary) && current.canIssue
    }
  }

  func accepts(_ reply: OHReport, for saved: OHReport) -> Bool {
    guard reply.patientID == saved.patientID, reply.reportID == saved.reportID,
      reply.version > saved.version, reply.hasInput, reply.input == saved.input,
      reply.addenda.isEmpty, reply.acknowledgedVersion == 0,
      reply.contentVersion == 0 || reply.contentVersion == reply.version,
      reply.acknowledgedAt.isEmpty, reply.acknowledgedBy.isEmpty else { return false }
    switch self {
    case .preliminary: return reply.status == .preliminary
    case .final:
      guard reply.status == .final, !reply.signedBy.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      else { return false }
      let formatter = ISO8601DateFormatter()
      if formatter.date(from: reply.signedAt) != nil { return true }
      formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
      return formatter.date(from: reply.signedAt) != nil
    }
  }
}

extension OHReport.Status {
  var displayName: String {
    switch self {
    case .draft: return t("Draft", "초안")
    case .preliminary: return t("Preliminary", "예비 판독")
    case .final: return t("Final", "확정")
    case .amended: return t("Amended", "정정")
    case .enteredInError: return t("Entered in error", "오류 등록")
    default: return t("Unknown", "상태 미확인")
    }
  }
}
