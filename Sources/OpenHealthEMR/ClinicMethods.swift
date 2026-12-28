// Generated from clinic.proto by scripts/clinic-client.py. Do not edit.
extension ClinicRPC {
  func list(_ request: OHPatientQuery) async throws -> OHBodyHistory {
    try await call("openhealth.clinic.v1.BodyCompositionService/List", request)
  }
  func record(_ request: OHBodyChange) async throws -> OHBodyPanel {
    try await call("openhealth.clinic.v1.BodyCompositionService/Record", request)
  }
  func recordOrMatch(_ request: OHBodyChange) async throws -> OHBodyRecordResult {
    try await call("openhealth.clinic.v1.BodyCompositionService/RecordOrMatch", request)
  }
  func listRevisions(_ request: OHBodyRevisionQuery) async throws -> OHBodyRevisions {
    try await call("openhealth.clinic.v1.BodyCompositionService/ListRevisions", request)
  }
  func correct(_ request: OHBodyChange) async throws -> OHBodyPanel {
    try await call("openhealth.clinic.v1.BodyCompositionService/Correct", request)
  }
  func void(_ request: OHBodyChange) async throws -> OHBodyPanel {
    try await call("openhealth.clinic.v1.BodyCompositionService/Void", request)
  }
  func listStudies(_ request: OHPatientQuery) async throws -> OHStudyList {
    try await call("openhealth.clinic.v1.ImagingService/ListStudies", request)
  }
  func openStudy(_ request: OHStudyQuery) async throws -> OHStudyDetail {
    try await call("openhealth.clinic.v1.ImagingService/OpenStudy", request)
  }
  func readFramePreview(_ request: OHFramePreviewQuery) async throws -> OHFramePreview {
    try await call("openhealth.clinic.v1.ImagingService/ReadFramePreview", request)
  }
  func saveAnnotationRevision(_ request: OHAnnotationChange) async throws -> OHAnnotation {
    try await call("openhealth.clinic.v1.ImagingService/SaveAnnotationRevision", request)
  }
  func listWorklist(_ request: OHPatientQuery) async throws -> OHReportList {
    try await call("openhealth.clinic.v1.ImagingReportService/ListWorklist", request)
  }
  func readHistory(_ request: OHReportQuery) async throws -> OHReportList {
    try await call("openhealth.clinic.v1.ImagingReportService/ReadHistory", request)
  }
  func readAttachment(_ request: OHAttachmentQuery) async throws -> OHReportAttachment {
    try await call("openhealth.clinic.v1.ImagingReportService/ReadAttachment", request)
  }
  func saveDraft(_ request: OHReportChange) async throws -> OHReport {
    try await call("openhealth.clinic.v1.ImagingReportService/SaveDraft", request)
  }
  func publishPreliminary(_ request: OHReportChange) async throws -> OHReport {
    try await call("openhealth.clinic.v1.ImagingReportService/PublishPreliminary", request)
  }
  func issue(_ request: OHReportChange) async throws -> OHReport {
    try await call("openhealth.clinic.v1.ImagingReportService/Issue", request)
  }
  func amend(_ request: OHReportChange) async throws -> OHReport {
    try await call("openhealth.clinic.v1.ImagingReportService/Amend", request)
  }
  func appendAddendum(_ request: OHReportChange) async throws -> OHReport {
    try await call("openhealth.clinic.v1.ImagingReportService/AppendAddendum", request)
  }
  func acknowledge(_ request: OHReportChange) async throws -> OHReport {
    try await call("openhealth.clinic.v1.ImagingReportService/Acknowledge", request)
  }
  func recordNotification(_ request: OHReportChange) async throws -> OHReport {
    try await call("openhealth.clinic.v1.ImagingReportService/RecordNotification", request)
  }
  func readScreeningResult(_ request: OHScreeningQuery) async throws -> OHScreeningResult {
    try await call("openhealth.clinic.v1.FollowUpService/ReadScreeningResult", request)
  }
  func listAssignedFollowUps(_ request: OHAssignedFollowUpQuery) async throws -> OHAssignedFollowUpPage {
    try await call("openhealth.clinic.v1.FollowUpService/ListAssignedFollowUps", request)
  }
  func listFollowUps(_ request: OHPatientQuery) async throws -> OHFollowUpList {
    try await call("openhealth.clinic.v1.FollowUpService/ListFollowUps", request)
  }
  func changeFollowUp(_ request: OHFollowUpChange) async throws -> OHFollowUpTask {
    try await call("openhealth.clinic.v1.FollowUpService/ChangeFollowUp", request)
  }
  func readMyRecords(_ request: OHMyRecordsQuery) async throws -> OHMyRecords {
    try await call("openhealth.clinic.v1.PatientRecordsService/ReadMyRecords", request)
  }
  func changeMyAppointment(_ request: OHMyBookingRequest) async throws -> OHMyBookingReceipt {
    try await call("openhealth.clinic.v1.PatientRecordsService/ChangeMyAppointment", request)
  }
  func listMyAppointments(_ request: OHMyRecordsQuery) async throws -> OHMyAppointments {
    try await call("openhealth.clinic.v1.PatientRecordsService/ListMyAppointments", request)
  }
  func listMyMessages(_ request: OHMyRecordsQuery) async throws -> OHMyMessages {
    try await call("openhealth.clinic.v1.PatientRecordsService/ListMyMessages", request)
  }
  func listMyReleases(_ request: OHMyRecordsQuery) async throws -> OHMyReleases {
    try await call("openhealth.clinic.v1.PatientRecordsService/ListMyReleases", request)
  }
  func requestVisitConfirmation(_ request: OHVisitConfirmationRequest) async throws -> OHVisitConfirmationReceipt {
    try await call("openhealth.clinic.v1.PatientRecordsService/RequestVisitConfirmation", request)
  }
  func listQueue(_ request: OHReceptionQuery) async throws -> OHReceptionPage {
    try await call("openhealth.clinic.v1.ReceptionService/ListQueue", request)
  }
}
