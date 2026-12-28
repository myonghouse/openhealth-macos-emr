import FHIRKit
import SwiftUI

struct ConnectionView: View {
  let model: Workspace
  @Environment(\.dismiss) private var dismiss
  @State private var endpoint = ""
  @State private var token = ""
  @State private var error: String?
  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      HStack {
        Logo()
        Text(t("FHIR connection", "FHIR 연결")).font(.title2.bold())
        Spacer()
      }
      VStack(alignment: .leading, spacing: 7) {
        Text(t("Server base URL", "서버 기본 URL")).fontWeight(.medium)
        TextField("https://example.org/api/fhir", text: $endpoint).textContentType(.URL)
        Text(
          t(
            "Use HTTPS. Local development servers may use HTTP.",
            "HTTPS를 사용하세요. 로컬 개발 서버에는 HTTP도 허용됩니다.")
        ).font(.caption).foregroundStyle(.secondary)
      }
      VStack(alignment: .leading, spacing: 7) {
        Text(t("Access token · optional", "액세스 토큰 · 선택 사항")).fontWeight(.medium)
        SecureField(t("Bearer token for this session", "현재 세션용 Bearer 토큰"), text: $token)
        Text(
          t(
            "Connection settings are held in memory. Switching sources clears the current records.",
            "연결 정보는 메모리에만 보관합니다. 연결을 변경하면 현재 기록을 비웁니다.")
        ).font(.caption).foregroundStyle(.secondary)
      }
      if let error { Text(error).foregroundStyle(.red) }
      HStack {
        Button(t("Use sample data", "샘플 데이터 사용")) {
          model.connect(.demo)
          dismiss()
        }
        Spacer()
        Button(t("Cancel", "취소")) { dismiss() }.keyboardShortcut(.cancelAction)
        Button(t("Connect", "연결")) {
          do {
            let client = try FHIRClient(endpoint: endpoint, bearer: token)
            token = ""
            model.connect(client)
            dismiss()
          } catch { self.error = FHIRFailure.endpoint.message }
        }.keyboardShortcut(.defaultAction).disabled(endpoint.isEmpty)
      }
    }.textFieldStyle(.roundedBorder).padding(24).frame(width: 480)
      .onAppear {
        endpoint =
          model.client.isDemo ? "http://localhost:8080/api/fhir" : model.client.base.absoluteString
      }
  }
}
