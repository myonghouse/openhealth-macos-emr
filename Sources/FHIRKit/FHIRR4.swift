// Generated from hl7.fhir.r4.core#4.0.1 by contracts/check.py. Do not edit.
public enum RecordKind: String, CaseIterable, Sendable {
  case observation = "Observation"
  case condition = "Condition"
  case medication = "MedicationRequest"
  case report = "DiagnosticReport"
  case imaging = "ImagingStudy"
  case encounter = "Encounter"
  case allergy = "AllergyIntolerance"
  case service = "ServiceRequest"
  static let patientSearch = "patient"
  var patientField: String {
    switch self {
    case .observation: return "subject"
    case .condition: return "subject"
    case .medication: return "subject"
    case .report: return "subject"
    case .imaging: return "subject"
    case .encounter: return "subject"
    case .allergy: return "patient"
    case .service: return "subject"
    }
  }
}
enum FHIRR4 {
  static let version = "4.0.1"
  static let idLimit = 64
}
