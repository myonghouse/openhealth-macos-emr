import FHIRKit
import SwiftUI

func t(_ english: String, _ korean: String) -> String {
  Locale.preferredLanguages.first?.hasPrefix("ko") == true ? korean : english
}
extension Color {
  static let ocean = Color.accentColor
  static let ink = Color(nsColor: .labelColor)
  static let canvas = Color(nsColor: .windowBackgroundColor)
  static let panel = Color(nsColor: .controlBackgroundColor)
}
extension RecordKind {
  var label: String {
    switch self {
    case .observation: return t("Observations", "관찰 기록")
    case .report: return t("Reports", "검사 보고서")
    case .imaging: return t("Imaging", "의료 영상")
    case .condition: return t("Conditions", "진단 기록")
    case .medication: return t("Medications", "처방 기록")
    case .allergy: return t("Allergies and intolerances", "알레르기 및 불내성")
    case .service: return t("Service requests", "검사·처치 의뢰")
    case .encounter: return t("Visits", "진료 이력")
    }
  }
  var symbol: String {
    switch self {
    case .observation: return "waveform.path.ecg"
    case .report: return "doc.text"
    case .imaging: return "viewfinder"
    case .condition: return "stethoscope"
    case .medication: return "pills"
    case .allergy: return "exclamationmark.triangle"
    case .service: return "list.clipboard"
    case .encounter: return "calendar"
    }
  }
}
extension SearchField {
  var label: String {
    switch self {
    case .name: return t("Name", "이름")
    case .identifier: return t("Identifier", "식별자")
    case .id: return t("Patient ID", "환자 ID")
    }
  }
}
extension FHIRFailure {
  var message: String {
    switch self {
    case .endpoint:
      return t(
        "Enter an HTTPS base URL or a local development URL.", "HTTPS 또는 로컬 개발 서버 주소를 입력하세요.")
    case .invalidID: return t("Enter a valid FHIR ID.", "올바른 FHIR ID를 입력하세요.")
    case .denied:
      return t("Access denied. Check your connection and token.", "접근 권한이 없습니다. 연결과 토큰을 확인하세요.")
    case .missing:
      return t("Resource not found. Check the FHIR base URL.", "리소스가 없습니다. FHIR 주소를 확인하세요.")
    case .transport: return t("Cannot reach this server.", "서버에 연결할 수 없습니다.")
    case .invalidData: return t("The response was not valid FHIR JSON.", "올바른 FHIR JSON 응답이 아닙니다.")
    case .unsupported: return t("This server does not support this request.", "서버에서 지원하지 않는 요청입니다.")
    case .mismatch:
      return t(
        "The patient reference did not match. Data was withheld.", "환자가 일치하지 않아 데이터를 표시하지 않았습니다.")
    case .tooLarge:
      return t(
        "Response exceeded 16 MiB. Refine your search.", "응답이 16 MiB를 초과했습니다. 검색 범위를 좁혀 주세요.")
    case .server(let code): return t("Server response", "서버 응답") + " · HTTP " + String(code)
    }
  }
}
extension Patient {
  var genderLabel: String {
    switch gender {
    case "male": return t("Male", "남성")
    case "female": return t("Female", "여성")
    case "other": return t("Other", "기타")
    default: return t("Unknown", "미상")
    }
  }
}
struct Avatar: View {
  let patient: Patient
  var size: CGFloat = 36
  var body: some View {
    let initials = patient.name.split(separator: " ").prefix(2).compactMap(\.first)
    let color: [Color] = [.ocean, .indigo, .blue, .orange, .purple, .pink]
    let tint = color[patient.id.utf8.reduce(0) { $0 + Int($1) } % color.count]
    Text(String(initials)).font(.system(size: size * 0.36, weight: .semibold, design: .rounded))
      .foregroundStyle(tint).frame(width: size, height: size).background(
        tint.opacity(0.13), in: Circle()
      ).accessibilityHidden(true)
  }
}
extension View {
  func panel() -> some View {
    self.background(Color.panel, in: RoundedRectangle(cornerRadius: 13))
      .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Color.primary.opacity(0.08)))
  }
}
struct StatusDot: View {
  var label: String
  var color: Color = .ocean
  var body: some View {
    HStack(spacing: 5) {
      Circle().fill(color).frame(width: 6, height: 6)
      Text(label).font(.caption.weight(.medium))
    }
    .padding(.horizontal, 9).padding(.vertical, 4).background(color.opacity(0.11), in: Capsule())
  }
}
struct Logo: View {
  var body: some View {
    Image(systemName: "cross.case").font(.title).foregroundStyle(.tint)
  }
}
