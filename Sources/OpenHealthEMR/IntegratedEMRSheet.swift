import ChartKit
import SwiftUI

struct IntegratedEMRSheet: View {
  @Bindable var workspace: EMRWorkspace
  let patient: Member
  @Environment(\.dismiss) private var dismiss
  @State private var kind = ServerRecordKind.patient
  @State private var values: [String: String] = [:]
  @State private var recordID = UUID()
  @State private var selectedRecord: UUID?
  @State private var action = ServerRecordAction.create
  @State private var confirmingWrite = false
  @State private var history = false
  @State private var deskMode = 0
  private var session: IntegratedEMRSession { workspace.integratedEMR }
  private var allowed: Bool {
    !workspace.demo && !workspace.locked && workspace.selected == patient.id
  }
  private var record: ServerEMRRecord? { session.records.first { $0.id == selectedRecord } }
  private var effectiveKind: ServerRecordKind { record?.kind ?? kind }
  private var validFields: Bool {
    (try? ServerEMRPolicy.fields(kind: effectiveKind, action: action, values: values)) != nil
  }
  private func field(_ key: String) -> Binding<String> {
    Binding(get: { values[key] ?? "" }, set: { values[key] = $0 })
  }
  var body: some View {
    @Bindable var connection = workspace.integratedEMR
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text(t("Integrated EMR server", "통합 EMR 서버")).font(.title2.bold())
        Spacer()
        Button(t("Close", "닫기")) { dismiss() }.keyboardShortcut(.cancelAction)
      }
      Text(t("Non-FHIR • Protobuf · gRPC", "비 FHIR • Protobuf · gRPC"))
        .font(.caption).foregroundStyle(.secondary)
      Text("\(patient.name) • \(patient.id.uuidString)").textSelection(.enabled)
      Text(t("Only explicit server requests. No local chart upload, billing, or external transmission.",
        "명시적으로 요청한 서버 작업만 수행합니다. 로컬 차트 업로드, 청구, 외부 전송은 하지 않습니다."))
        .font(.callout)
      if !allowed {
        Text(t("Server access is unavailable in sample mode or while locked.", "샘플 모드 또는 잠금 상태에서는 서버에 연결할 수 없습니다."))
      } else if session.verifiedLocalID == nil {
        Form {
          TextField(t("Server origin (HTTPS or HTTP loopback)", "서버 주소 (HTTPS 또는 HTTP 루프백)"), text: $connection.server)
          SecureField(t("Session-only bearer JWT", "세션 전용 Bearer JWT"), text: $connection.token)
          Text(t("The gateway must authorize both emr.read and emr.write. The token is never saved.",
            "게이트웨이는 emr.read 및 emr.write 권한을 검증해야 합니다. 토큰은 저장하지 않습니다."))
            .font(.caption).foregroundStyle(.secondary)
          TextField(t("Verified server patient ID", "확인된 서버 환자 ID"), text: $connection.patientID)
          TextField(t("Re-enter server patient ID", "서버 환자 ID 재입력"), text: $connection.reenteredID)
          Toggle(t("I verified this server ID belongs to the selected patient above.",
            "이 서버 ID가 위에서 선택한 환자의 ID임을 확인했습니다."), isOn: $connection.identityConfirmed)
          Button(t("Confirm patient and server", "환자 및 서버 확인")) {
            session.confirm(localID: patient.id, allowed: allowed)
          }.disabled(!session.canConfirm)
        }.formStyle(.grouped)
      } else {
        HStack {
          Text("\(session.server) • \(session.verifiedPatientID ?? "")")
            .font(.callout).textSelection(.enabled)
          Spacer()
          Button(t("Disconnect / clear", "연결 해제 / 지우기")) { resetDraft(); session.clear() }
          Button(t("Read / refresh chart", "차트 읽기 / 새로고침")) {
            resetDraft()
            Task { await session.read(localID: patient.id, allowed: allowed) }
          }.disabled(session.busy)
        }
        if let message = session.message {
          Text(message).foregroundStyle(.red).accessibilityAddTraits(.isStaticText)
        }
        if session.busy { ProgressView().controlSize(.small) }
        Picker(t("Workspace", "작업 공간"), selection: $deskMode) {
          Text(t("Chart", "차트")).tag(0)
          Text(t("Clinic desk", "원무 데스크")).tag(1)
          Text(t("Body composition & imaging", "체성분 · 영상판독")).tag(2)
        }.pickerStyle(.segmented)
        if deskMode == 2, let id = session.verifiedPatientID {
          ClinicRecordsView(session: session, patientID: id, localID: patient.id).id(id)
        } else if deskMode == 1 {
          ClinicDeskView(session: session, localID: patient.id, allowed: allowed)
        } else if let version = session.version {
          HStack {
            Text(t("Server chart version \(version)", "서버 차트 버전 \(version)"))
            Spacer()
            Picker(t("View", "보기"), selection: $history) {
              Text(t("Chart", "차트")).tag(false)
              Text(t("History", "이력")).tag(true)
            }.pickerStyle(.segmented).frame(width: 200)
          }
          HSplitView {
            ScrollView {
              VStack(alignment: .leading, spacing: 12) {
                if session.events.isEmpty { Text(t("No server events.", "서버 이력이 없습니다.")) }
                if history {
                  ForEach(session.events.reversed()) { event in
                    VStack(alignment: .leading, spacing: 4) {
                      Text("v\(event.version) • \(event.kind.label) • \(event.action.label)").bold()
                      Text("\(event.recordedAt) • \(event.actor)").font(.caption)
                      Text("\(event.recordId.uuidString) • \(event.requestId.uuidString)").font(.caption2)
                      serverFields(event.fields)
                    }.card(10)
                  }
                } else {
                  ForEach(session.records) { record in
                    VStack(alignment: .leading, spacing: 5) {
                      Text(record.fields["title"] ?? record.kind.label).font(.headline)
                      Text("\(record.kind.label) • \(record.action.label)").font(.caption)
                      Text(record.id.uuidString).font(.caption2)
                      serverFields(record.fields)
                      if !record.transitions.isEmpty {
                        Button(t("Choose for action", "작업 대상으로 선택")) {
                          selectedRecord = record.id
                          action = record.transitions[0]
                          values = [:]
                        }.disabled(session.busy || session.needsRefresh)
                      }
                    }.card(10)
                  }
                }
              }.padding(4).textSelection(.enabled)
            }.frame(minWidth: 280)
            ScrollView {
              VStack(alignment: .leading, spacing: 12) {
                editor
                Button(t("Review and send append…", "기록 검토 후 전송…")) { confirmingWrite = true }
                  .buttonStyle(.borderedProminent)
                  .disabled(!validFields || session.busy || session.needsRefresh)
              }.padding(12)
            }.frame(minWidth: 290)
          }
        } else {
          Text(t("Read the server chart explicitly before creating or changing records.",
            "기록 생성 또는 변경 전에 서버 차트를 직접 읽으세요."))
          Spacer()
        }
      }
    }
    .padding(20).frame(minWidth: 820, idealWidth: 980, minHeight: 640, idealHeight: 760)
    .onDisappear { resetDraft(); session.clear() }
    .confirmationDialog(t("Send this record to the verified EMR server?", "확인된 EMR 서버에 이 기록을 전송할까요?"),
      isPresented: $confirmingWrite, titleVisibility: .visible) {
      Button(t("Send append", "기록 전송")) {
        let targetID = record?.id ?? recordID
        let targetKind = effectiveKind
        let targetAction = action
        let fields = values
        Task {
          let success = await session.append(localID: patient.id, allowed: allowed,
            recordID: targetID, kind: targetKind, action: targetAction, values: fields)
          if success { resetDraft() }
        }
      }
      Button(t("Keep editing", "계속 편집"), role: .cancel) {}
    } message: {
      Text("\(patient.name) • \(session.verifiedPatientID ?? "")\n\(effectiveKind.label) • \(action.label)\n\(values["title"] ?? values["note"] ?? "")")
    }
  }
  @ViewBuilder private var editor: some View {
    if let record {
      HStack {
        Text(record.fields["title"] ?? record.kind.label).font(.headline)
        Spacer()
        Button(t("New record", "새 기록")) { resetDraft() }
      }
      Picker(t("Action", "작업"), selection: $action) {
        ForEach(record.transitions) { option in Text(option.label).tag(option) }
      }.onChange(of: action) { _, _ in values = [:] }
      if action == .reschedule {
        ForEach(["start", "clinician"], id: \.self) { key in
          TextField(fieldLabel(key), text: field(key))
        }
      }
      if action.requiresNote {
        TextField(t("Required note", "필수 기록"), text: field("note"), axis: .vertical).lineLimit(3...8)
      }
    } else {
      Text(t("Create server record", "서버 기록 생성")).font(.headline)
      Picker(t("Kind", "종류"), selection: $kind) {
        ForEach(ServerRecordKind.allCases) { option in Text(option.label).tag(option) }
      }.onChange(of: kind) { _, _ in values = [:]; recordID = UUID() }
      TextField(t("Title (required)", "제목 (필수)"), text: field("title"))
      ForEach(kind.requiredFields, id: \.self) { key in
        TextField(fieldLabel(key), text: field(key), axis: .vertical)
      }
      if kind == .custom {
        TextField(t("Additional fields (JSON string map)", "추가 필드 (문자열 JSON 객체)"),
          text: field("_extra"), axis: .vertical).lineLimit(2...6)
        Text(#"{"room":"A1"}"#).font(.caption).foregroundStyle(.secondary)
      }
      if kind == .prescription {
        Toggle(t("I reviewed this prescription.", "처방을 검토했습니다."), isOn: Binding(
          get: { values["reviewed"] == "true" }, set: { values["reviewed"] = $0 ? "true" : "false" }))
      }
      TextField(t("Note (optional)", "기록 (선택)"), text: field("note"), axis: .vertical).lineLimit(2...6)
    }
  }
  private func resetDraft() {
    selectedRecord = nil
    recordID = UUID()
    values = [:]
    action = .create
  }
  private func fieldLabel(_ key: String) -> String {
    switch key {
    case "subjective": return t("Subjective", "주관적 소견")
    case "objective": return t("Objective", "객관적 소견")
    case "assessment": return t("Assessment", "평가")
    case "plan": return t("Plan", "계획")
    case "value": return t("Value", "측정값")
    case "unit": return t("Unit", "단위")
    case "start": return t("Start (UTC ISO, e.g. 2026-12-28T09:00:00Z)", "시작 (UTC ISO, 예: 2026-12-28T09:00:00Z)")
    case "clinician": return t("Clinician", "담당 의료진")
    case "dose": return t("Dose", "용량")
    case "route": return t("Route", "투여 경로")
    case "type": return t("Custom type", "사용자 정의 유형")
    default: return key
    }
  }
  private func serverFields(_ fields: [String: String]) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      ForEach(fields.keys.sorted(), id: \.self) { key in
        Text("\(key): \(fields[key] ?? "")").font(.callout)
      }
    }
  }
}
