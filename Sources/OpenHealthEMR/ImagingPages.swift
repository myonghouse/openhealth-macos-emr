import Foundation

struct ImagingPage<Row: Sendable>: Sendable {
  var rows: [Row] = []
  var links: ChartPageLinks?
}

extension ClinicRPC {
  func studyPage(_ patient: String, target: ChartPageTarget? = nil) async throws -> ImagingPage<OHStudy> {
    var q = OHPatientQuery()
    q.patientID = patient
    q.page = ChartPageLinks.request(target)
    let reply = try await listStudies(q)
    try Task.checkCancellation()
    guard reply.patientID == patient, ClinicCollections.unique(reply.studies, \.studyUid),
      reply.studies.allSatisfy({ $0.patientID == patient })
    else { throw Failure.invalid }
    let links = try ChartPageLinks.validate(reply.hasPage ? reply.page : nil,
      patient: patient, count: reply.studies.count, target: target)
    return ImagingPage(rows: reply.studies, links: links)
  }

  func reportPage(_ patient: String, study: String, target: ChartPageTarget? = nil)
    async throws -> ImagingPage<OHReport> {
    guard !study.isEmpty else { throw Failure.invalid }
    var q = OHPatientQuery()
    q.patientID = patient
    q.studyUid = study
    q.page = ChartPageLinks.request(target)
    let reply = try await listWorklist(q)
    try Task.checkCancellation()
    return try Self.validateWorklist(reply, patient: patient, study: study, target: target)
  }

  static func validateWorklist(_ reply: OHReportList, patient: String, study: String,
                                 target: ChartPageTarget? = nil) throws -> ImagingPage<OHReport> {
    let scoped = reply.hasPage || !reply.studyUid.isEmpty
    guard !study.isEmpty, reply.patientID == patient, !scoped || reply.studyUid == study,
      ClinicCollections.unique(reply.reports, \.reportID),
      reply.reports.allSatisfy({
        $0.patientID == patient && $0.version > 0 && !$0.input.studyUid.isEmpty
          && (!scoped || $0.input.studyUid == study)
      }) else { throw Failure.invalid }
    let links = try ChartPageLinks.validate(reply.hasPage ? reply.page : nil,
      patient: patient, count: reply.reports.count, target: target)
    // Old servers ignore study_uid and return a patient-wide unpaged list.
    return ImagingPage(rows: reply.reports.filter { $0.input.studyUid == study }, links: links)
  }

  func readImaging(_ patient: String, study: String) async throws -> (OHStudyDetail, ImagingPage<OHReport>) {
    var q = OHStudyQuery()
    q.patientID = patient
    q.studyUid = study
    let request = q
    async let detail = openStudy(request)
    async let reports = reportPage(patient, study: study)
    let (d, r) = try await (detail, reports)
    try Task.checkCancellation()
    guard d.study.patientID == patient, d.study.studyUid == study,
      d.annotations.allSatisfy({ $0.patientID == patient && $0.input.studyUid == study })
    else { throw Failure.invalid }
    return (d, r)
  }
}
