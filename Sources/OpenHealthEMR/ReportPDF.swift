import AppKit
import UniformTypeIdentifiers

enum ReportPDF {
  static let limit = 3 * 1024 * 1024
  static func valid(_ data: Data) -> Bool {
    data.count <= limit && data.starts(with: Data("%PDF-".utf8))
  }
  static func accepted(_ reply: OHReport, for command: OHReportChange, previous: [String] = []) -> Bool {
    let sent = command.input.attachmentRefs
    let saved = reply.input.attachmentRefs
    guard validReferences(saved) else { return false }
    if command.newPdf.isEmpty { return sent == saved }
    return !command.revision.requestID.isEmpty && reply.pdfRequestID == command.revision.requestID
      && saved.count == sent.count + 1 && saved.starts(with: sent) && saved.last?.isEmpty == false
      && !previous.contains(saved.last ?? "")
  }
  @MainActor static func choose() throws -> Data? {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.pdf]
    panel.allowsMultipleSelection = false
    guard panel.runModal() == .OK, let url = panel.url else { return nil }
    guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max) <= limit else {
      throw ClinicRPC.Failure.invalid
    }
    let pdf = try Data(contentsOf: url)
    guard valid(pdf) else { throw ClinicRPC.Failure.invalid }
    return pdf
  }
  static func validReferences(_ refs: [String]) -> Bool {
    Set(refs).count == refs.count && refs.allSatisfy {
      !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
  }

  static func priorReports(_ list: OHReportList, current: OHReport) throws -> [OHReport] {
    guard !list.hasPage, !current.input.studyUid.isEmpty, !current.reportID.isEmpty,
      list.patientID == current.patientID, list.studyUid.isEmpty || list.studyUid == current.input.studyUid
    else { throw ClinicRPC.Failure.invalid }
    var versions = Set<UInt32>()
    for row in list.reports {
      guard row.patientID == current.patientID, row.reportID == current.reportID,
        row.input.studyUid == current.input.studyUid, row.version > 0, row.version <= current.version,
        versions.insert(row.version).inserted, validReferences(row.input.attachmentRefs)
      else { throw ClinicRPC.Failure.invalid }
      if row.version == current.version {
        guard row.status == current.status, row.contentVersion == current.contentVersion,
          row.input == current.input, row.addenda == current.addenda else { throw ClinicRPC.Failure.invalid }
      }
    }
    guard versions.contains(current.version) else { throw ClinicRPC.Failure.invalid }
    return list.reports.filter { $0.version < current.version }.sorted { $0.version > $1.version }
  }

  static func changes(from prior: OHReport, to current: OHReport) -> (kept: Int, added: Int, removed: Int) {
    let before = Set(prior.input.attachmentRefs)
    let after = Set(current.input.attachmentRefs)
    let kept = before.intersection(after).count
    return (kept, after.count - kept, before.count - kept)
  }

  static func read(
    _ rpc: ClinicRPC, patient: String, study: String, report: OHReport, ref: String
  ) async throws -> Data {
    guard patient == report.patientID, study == report.input.studyUid, report.version > 0,
      !report.reportID.isEmpty, validReferences(report.input.attachmentRefs), report.input.attachmentRefs.contains(ref)
    else { throw ClinicRPC.Failure.invalid }
    var q = OHAttachmentQuery()
    q.patientID = patient
    q.studyUid = study
    q.reportID = report.reportID
    q.version = report.version
    q.attachmentRef = ref
    let result = try await rpc.readAttachment(q)
    guard result.identity == q, valid(result.pdf) else { throw ClinicRPC.Failure.invalid }
    try Task.checkCancellation()
    return result.pdf
  }

  @MainActor static func download(
    _ rpc: ClinicRPC, patient: String, study: String, report: OHReport, ref: String
  ) async throws {
    let pdf = try await read(rpc, patient: patient, study: study, report: report, ref: ref)
    try Task.checkCancellation()
    let save = NSSavePanel()
    save.allowedContentTypes = [.pdf]
    save.nameFieldStringValue = "Report-v\(report.version)-\((report.input.attachmentRefs.firstIndex(of: ref) ?? 0) + 1).pdf"
    if save.runModal() == .OK, let url = save.url {
      try pdf.write(to: url, options: .atomic)
    }
  }
}
