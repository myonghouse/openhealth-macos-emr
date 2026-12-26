import ChartKit
import SwiftUI

let saveError = t(
  "Unable to save. Check the fields and local file. Your previous records are unchanged.",
  "저장할 수 없습니다. 입력값과 로컬 파일을 확인하세요. 기존 기록은 유지됩니다.")
struct FormFrame<Body: View>: View {
  let title: String
  let subtitle: String
  let error: String
  @ViewBuilder var content: () -> Body
  var body: some View {
    VStack(alignment: .leading, spacing: 17) {
      Text(title).font(.title.bold())
      Text(subtitle).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      content()
      if !error.isEmpty {
        Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
      }
    }.textFieldStyle(.roundedBorder).padding(26).frame(width: 510)
  }
}
struct Unlock: View {
  let s: EMRWorkspace
  @State private var password = ""
  @State private var confirm = ""
  @State private var error = ""
  @State private var busy = false
  var body: some View {
    let existing = s.hasFile
    let old = s.legacy
    FormFrame(
      title: existing
        ? t("Unlock records", "진료 기록 잠금 해제") : t("Create private workspace", "진료 공간 만들기"),
      subtitle: old != nil
        ? t(
          "Unlock to copy your previous records. The original remains unchanged. Continue using this app for future edits.",
          "잠금을 해제하면 기존 기록을 복사합니다. 원본은 보존되며 이후 편집은 새 앱에서 진행하세요.")
        : existing
          ? t(
            "Enter your local passphrase. This Mac holds the encrypted records.",
            "이 Mac에 암호화해 저장한 기록의 암호를 입력하세요.")
          : t(
            "Choose at least 12 characters. Keep the passphrase safe. It cannot be reset. Sample charts are never copied.",
            "12자 이상 입력하고 암호를 안전하게 보관하세요. 재설정할 수 없습니다. 샘플은 복사하지 않습니다."), error: error
    ) {
      SecureField(t("Passphrase", "암호"), text: $password)
      if !existing { SecureField(t("Repeat passphrase", "암호 확인"), text: $confirm) }
      HStack {
        if s.demo {
          Button(t("Cancel", "취소")) { s.sheet = nil }.keyboardShortcut(.cancelAction)
        } else {
          Button(t("Open demo clinic", "샘플 열기")) { s.samples() }
        }
        Spacer()
        if busy { ProgressView().controlSize(.small) }
        Button(existing ? t("Unlock", "잠금 해제") : t("Create", "생성")) {
          error = ""
          busy = true
          let pass = password
          let url = s.storageURL
          let session = s.session
          Task {
            defer { busy = false }
            do {
              let (vault, data) = try await Task.detached {
                if let old { return try Vault.migrate(from: old, to: url, password: pass) }
                return try existing
                  ? Vault.unlock(url, password: pass)
                  : (Vault.create(url, password: pass), Household())
              }.value
              guard s.session == session else { return }
              s.open(vault, data, session: session)
            } catch {
              self.error = t(
                "Check your passphrase and file, or close other copies of the app.",
                "암호와 파일을 확인하고 중복 실행 중인 앱을 닫으세요.")
            }
          }
        }.disabled(password.isEmpty || (!existing && (password.count < 12 || password != confirm)))
          .keyboardShortcut(.defaultAction)
      }
    }.disabled(busy).interactiveDismissDisabled(busy)
  }
}
struct CancelFormButton: View {
  let dirty: Bool
  let cancel: () -> Void
  @State private var confirming = false
  var body: some View {
    Button(t("Cancel", "취소")) { if dirty { confirming = true } else { cancel() } }
      .keyboardShortcut(.cancelAction)
      .confirmationDialog(
        t("Discard unsaved changes?", "저장하지 않은 내용을 버릴까요?"), isPresented: $confirming,
        titleVisibility: .visible
      ) {
        Button(t("Discard", "버리기"), role: .destructive, action: cancel)
        Button(t("Keep editing", "계속 작성"), role: .cancel) {}
      }
  }
}
struct MemberForm: View {
  let s: EMRWorkspace
  var prior: Member? = nil
  @State private var name = ""
  @State private var relation = ""
  @State private var birth = ""
  @State private var contact = ""
  @State private var registration = Registration()
  @State private var error = ""
  private var dirty: Bool {
    name != (prior?.name ?? "") || relation != (prior?.relation ?? "")
      || contact != (prior?.contact ?? "") || birth != (prior?.birth ?? "")
      || registration != (prior?.records.registration ?? Registration())
  }
  var body: some View {
    FormFrame(
      title: prior == nil ? t("Register patient", "환자 등록") : t("Edit patient", "환자 정보 수정"),
      subtitle: s.demo
        ? t("Sample mode. Use fictional details only.", "샘플 모드입니다. 가상 정보만 입력하세요.")
        : t(
          "Only add someone whose records you are authorized to manage.",
          "기록을 관리할 권한이 있는 환자만 등록하세요."), error: error
    ) {
      TextField(t("Full name", "이름"), text: $name)
      HStack {
        TextField(t("MRN · automatic if empty", "환자번호 · 미입력 시 자동"), text: $registration.number)
        TextField(t("Patient group", "환자 구분"), text: $relation)
      }
      TextField(t("Birth date · YYYY-MM-DD", "생년월일 · YYYY-MM-DD"), text: $birth).disabled(
        prior?.link != nil)
      HStack {
        TextField(t("Recorded sex", "성별"), text: $registration.sex)
        TextField(t("Contact", "연락처"), text: $contact)
      }
      TextField(t("Address", "주소"), text: $registration.address)
      TextField(t("Insurance or coverage", "보험 · 수급 구분"), text: $registration.coverage)
      TextField(t("Emergency contact", "비상 연락처"), text: $registration.emergency)
      HStack {
        CancelFormButton(dirty: dirty) { s.sheet = nil }
        Spacer()
        Button(prior == nil ? t("Register patient", "환자 등록") : t("Save", "저장")) {
          if let prior {
            do {
              guard prior.id == s.selected else { throw Issue.patient }
              try s.write {
                try $0.update(
                  id: prior.id, name: name, relation: relation, birth: birth, contact: contact)
                try $0.demographics(registration, for: prior.id)
              }
              s.sheet = nil
            } catch ClinicalError.duplicateMRN {
              self.error = t("This patient number is already assigned.", "이미 사용 중인 환자번호입니다.")
            } catch { self.error = saveError }
            return
          }
          let p = Member(name, relation, birth: birth, contact: contact, tint: s.book.members.count)
          do {
            try s.addMember(p, registration: registration)
          } catch ClinicalError.duplicateMRN {
            self.error = t("This patient number is already assigned.", "이미 사용 중인 환자번호입니다.")
          } catch { self.error = saveError }
        }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || !Member.validBirth(birth))
          .keyboardShortcut(.defaultAction)
      }
    }.onAppear {
      if let prior {
        name = prior.name
        relation = prior.relation
        birth = prior.birth
        contact = prior.contact
        registration = prior.records.registration
      }
    }.interactiveDismissDisabled(dirty)
  }
}
let soapLabels = [
  t("Subjective", "주관적 증상"), t("Objective", "객관적 소견"), t("Assessment", "평가"), t("Plan", "계획"),
]
struct Editor: View {
  let s: EMRWorkspace
  let p: Member
  let k: Kind
  let prior: Entry?
  @State private var title = ""
  @State private var visit = VisitNote()
  @State private var note = ""
  @State private var metric = Metric.pulse
  @State private var value = ""
  @State private var date = Date()
  @State private var error = ""
  @State private var initialDate: Date?
  private var dirty: Bool {
    if title != (prior?.title ?? "") || note != (prior?.note ?? "")
      || visit != (prior?.visit ?? VisitNote())
    {
      return true
    }
    if k == .measurement && value != (prior?.value.map { String($0) } ?? "") { return true }
    return initialDate != nil && initialDate != date
  }
  var body: some View {
    FormFrame(
      title: k.label,
      subtitle: p.name + "  ·  " + p.birth + (s.demo ? t("  ·  Sample only", "  ·  샘플") : ""),
      error: error
    ) {
      if k == .measurement {
        Picker(t("Type", "유형"), selection: $metric) {
          ForEach(Metric.allCases, id: \.self) { Text($0.label).tag($0) }
        }.disabled(prior != nil)
        HStack {
          TextField(t("Value", "측정값"), text: $value)
          Text(metric.unit)
        }
      } else {
        TextField(t("Title", "제목"), text: $title)
      }
      DatePicker(
        t("Date", "일시"), selection: $date,
        in: Date.distantPast...(k == .followUp ? Date.distantFuture : Date()))
      Text(t("Notes", "메모")).font(.headline)
      if k == .visit {
        Text(
          t(
            "Record the reason, observations, assessment and follow-up plan.",
            "방문 사유, 관찰 사항, 평가와 추후 계획을 기록하세요.")
        ).foregroundStyle(.secondary)
      }
      if k == .visit {
        ForEach(
          Array(
            zip(
              soapLabels.indices,
              [$visit.subjective, $visit.objective, $visit.assessment, $visit.plan])), id: \.0
        ) { i, field in
          TextField(soapLabels[i], text: field, axis: .vertical).lineLimit(1...3)
        }
      }
      TextEditor(text: $note).accessibilityLabel(t("Notes", "메모")).font(.body).frame(
        height: k == .visit ? 68 : 145
      ).padding(7).background(.background, in: RoundedRectangle(cornerRadius: 10))
      HStack {
        CancelFormButton(dirty: dirty) { s.sheet = nil }
        Spacer()
        Button(t("Save record", "기록 저장")) {
          var e = prior ?? Entry(k, title)
          e.date = date
          e.note = note
          e.title = title
          if k == .visit { e.visit = visit }
          if k == .measurement {
            e.title = metric.label
            e.metric = metric
            e.value = Double(value.trimmingCharacters(in: .whitespaces))
          }
          do {
            guard s.selected == p.id else { throw Issue.patient }
            try s.write { try $0.save(e, for: p.id, expecting: prior) }
            if k == .measurement {
              s.metric = metric
              s.tab = .trends
            } else if [.followUp, .allergy, .problem, .medication].contains(k) {
              s.tab = .care
            } else {
              s.tab = k == .imaging ? .imaging : .timeline
            }
            s.sheet = nil
          } catch { self.error = saveError }
        }.keyboardShortcut(.defaultAction).disabled(
          k == .measurement
            ? Double(value.trimmingCharacters(in: .whitespaces))?.isFinite != true
            : title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }.onAppear {
      visit = prior?.visit ?? VisitNote()
      title = prior?.title ?? ""
      note = prior?.note ?? ""
      date = prior?.date ?? Date()
      initialDate = date
      metric = prior?.metric ?? s.metric
      value = prior?.value.map { String($0) } ?? ""
    }.interactiveDismissDisabled()
  }
}
private struct HistoryItem: View {
  let row: Entry
  let previous: Bool
  var body: some View {
    if previous {
      Divider()
      Text(t("Previous version", "이전 버전") + " · " + row.title).bold()
    }
    Text(row.date.formatted() + (row.closed ? t(" · Closed", " · 종료") : ""))
      .foregroundStyle(.secondary)
    if let m = row.metric { Text(num(row.value) + " " + m.unit).font(.title2.bold()) }
    if let visit = row.visit {
      ForEach(soapLabels.indices, id: \.self) { i in
        if !visit.fields[i].isEmpty {
          Text(soapLabels[i]).font(.headline)
          Text(visit.fields[i]).textSelection(.enabled)
        }
      }
    }
    Text(row.note).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
    Text(t("Saved ", "저장 시각 ") + row.recorded.formatted()).font(.caption).foregroundStyle(
      .secondary)
  }
}
struct Detail: View {
  let s: EMRWorkspace
  let p: Member
  let e: Entry
  @State private var error = ""
  @State private var confirm = false
  var body: some View {
    let history = Array(p.history.filter { $0.id == e.id }.reversed())
    let action =
      e.closed
      ? t("Reopen", "다시 열기")
      : (e.kind == .followUp ? t("Mark complete", "완료 처리") : t("Close record", "기록 종료"))
    FormFrame(
      title: e.title, subtitle: p.name + "  ·  " + p.birth + "  ·  " + e.kind.label, error: error
    ) {
      if let source = e.source {
        Text((p.link ?? "FHIR") + " · " + source).font(.caption).textSelection(.enabled)
      }
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          ForEach(history.indices, id: \.self) { i in
            HistoryItem(row: history[i], previous: i > 0)
          }
        }
      }.frame(height: 245)
      HStack {
        if e.source == nil && e.clinicalID == nil {
          Button(action) { confirm = true }
          if !e.closed { Button(t("Edit", "수정")) { s.sheet = .edit(p.id, e.kind, e) } }
        }
        Spacer()
        Button(t("Done", "완료")) { s.sheet = nil }.keyboardShortcut(.defaultAction)
      }
    }.confirmationDialog(action + " · " + p.name + "?", isPresented: $confirm) {
      Button(action) {
        do {
          guard s.selected == p.id else { throw Issue.patient }
          var changed = e
          changed.closed.toggle()
          try s.write { try $0.save(changed, for: p.id, expecting: e) }
          s.sheet = nil
        } catch { self.error = saveError }
      }
    }
  }
}
struct Exchange: View {
  let s: EMRWorkspace
  let p: Member
  @State private var endpoint = ""
  @State private var token = ""
  @State private var patient = ""
  @State private var resource = "Observation"
  @State private var preview: ImportBatch?
  @State private var job: Task<Void, Never>?
  @State private var confirmed = false
  @State private var confirmID = ""
  @State private var previewSession: UUID?
  @State private var error = ""
  var body: some View {
    FormFrame(
      title: t("Import FHIR records", "FHIR 기록 가져오기"),
      subtitle: p.name + " · " + p.birth + (s.demo ? t(" · Offline sample", " · 오프라인 샘플") : ""),
      error: error
    ) {
      if let batch = preview {
        Text(batch.name + " · " + batch.birth).font(.headline)
        Text(batch.key).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
        Text(
          t("Records", "기록") + " \(batch.events.count)  ·  " + t("Skipped", "제외")
            + " \(batch.skipped)")
        List(batch.events) { e in RecordRow(row: e) }.frame(height: 205)
        if batch.nameMismatch {
          Text(
            t(
              "Names differ. Verify both records and re-enter the FHIR Patient ID.",
              "이름이 다릅니다. 두 기록을 확인하고 FHIR 환자 ID를 다시 입력하세요.")
          ).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
          TextField(t("Confirm patient ID", "환자 ID 확인"), text: $confirmID)
        }
        Toggle(
          t(
            "I verified both identities. Link this FHIR patient to this patient.",
            "양쪽 신원을 확인했습니다. 이 FHIR 환자와 환자를 연결합니다."), isOn: $confirmed)
        Text(
          t(
            "Local snapshots only. Later changes or deletions on the server are not synchronized.",
            "가져온 시점의 사본입니다. 서버의 수정·삭제는 자동으로 반영되지 않습니다.")
        ).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      } else {
        Group {
          if s.demo {
            Text(
              t(
                "Try Mina Park and demo-1042. No network request will be made.",
                "박민아와 demo-1042를 선택하세요. 네트워크를 사용하지 않습니다."))
          } else {
            TextField("https://…/fhir", text: $endpoint)
            SecureField(t("Bearer token (optional)", "Bearer 토큰 (선택)"), text: $token)
          }
          TextField(t("Patient ID", "환자 ID"), text: $patient)
          Picker(t("Resource", "리소스"), selection: $resource) {
            ForEach(ImportBatch.types, id: \.self) { Text($0).tag($0) }
          }
        }.disabled(job != nil)
      }
      HStack {
        Button(t("Cancel", "취소")) {
          job?.cancel()
          s.sheet = nil
        }.keyboardShortcut(.cancelAction)
        Spacer()
        if let preview {
          Button(t("Back", "뒤로")) {
            self.preview = nil
            confirmed = false
            confirmID = ""
            error = ""
          }
          Button(t("Import", "가져오기")) {
            do {
              guard confirmed, preview.acceptsConfirmation(confirmID), s.session == previewSession,
                p.id == s.selected
              else { throw Issue.patient }
              try s.write { try $0.merge(preview, into: p.id, confirming: confirmID) }
              s.tab = .timeline
              s.sheet = nil
            } catch { self.error = saveError }
          }.disabled(
            !confirmed || preview.events.isEmpty || !preview.acceptsConfirmation(confirmID))
        } else if job != nil {
          ProgressView().controlSize(.small)
        } else {
          Button(t("Preview", "미리보기")) {
            let session = s.session
            error = ""
            job = Task {
              defer {
                job = nil
                token = ""
              }
              do {
                let batch = try await ImportBatch.fetch(
                  for: p, patient: patient, resource: resource, endpoint: endpoint, bearer: token,
                  sample: s.demo)
                guard !Task.isCancelled, s.session == session, p.id == s.selected else { return }
                previewSession = session
                preview = batch
              } catch {
                guard !Task.isCancelled else { return }
                self.error = t(
                  "Import stopped. Check connection, patient ID, birth date, link and result limits.",
                  "연결, 환자 ID, 생년월일, 연결 정보와 결과 제한을 확인하세요.")
              }
            }
          }.disabled(patient.isEmpty || (!s.demo && endpoint.isEmpty)).keyboardShortcut(
            .defaultAction)
        }
      }
    }.onAppear { if s.demo && p.birth == "1992-04-16" { patient = "demo-1042" } }
      #if DEBUG
        .task {
          if s.demo && CommandLine.arguments.contains("--screens") {
            previewSession = s.session
            preview = try? await ImportBatch.fetch(
              for: p, patient: "demo-1042", resource: "Observation", endpoint: "", bearer: "",
              sample: true)
          }
        }
      #endif
      .onDisappear {
        job?.cancel()
        token = ""
      }
  }
}
