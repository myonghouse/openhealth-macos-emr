import ChartKit
import Combine
import SwiftUI

let korean = Locale.preferredLanguages.first?.hasPrefix("ko") == true
func t(_ en: String, _ ko: String) -> String { korean ? ko : en }
func days(_ n: Int) -> Date { Calendar.current.date(byAdding: .day, value: n, to: Date())! }
let displayLocale = korean ? Locale(identifier: "ko_KR") : Locale.current
func shortDate(_ d: Date) -> String {
  d.formatted(.dateTime.month(.abbreviated).day().year().locale(displayLocale))
}
func num(_ v: Double?) -> String { v?.formatted(.number.precision(.fractionLength(0...2))) ?? "—" }
let ink = Color.accentColor
let palette: [Color] = [ink, .indigo, .pink, .blue, .orange, .purple]
extension Metric {
  var label: String {
    [
      t("Heart rate", "심박수"), t("Weight", "체중"), t("Systolic", "수축기 혈압"), t("Diastolic", "이완기 혈압"),
      t("Temperature", "체온"), t("Oxygen", "산소포화도"), t("Glucose", "혈당"),
    ][Self.allCases.firstIndex(of: self)!]
  }
  var icon: String {
    [
      "heart.fill", "scalemass.fill", "waveform.path.ecg", "waveform.path.ecg",
      "thermometer.medium", "lungs.fill", "drop.fill",
    ][Self.allCases.firstIndex(of: self)!]
  }
  var color: Color {
    [
      .pink, ink,
      .indigo, .purple, .orange, .blue, .brown,
    ][Self.allCases.firstIndex(of: self)!]
  }
}
extension Kind {
  var label: String {
    [
      t("Visit", "진료"), t("Measurement", "측정"), t("Medication", "복약"), t("Allergy", "알레르기"),
      t("Condition", "건강 문제"), t("Follow-up", "후속 일정"), t("Imaging", "영상"), t("Report", "보고서"),
      t("Immunization", "예방접종"), t("Procedure", "시술"), t("Patient goal", "환자 목표"),
      t("Medical device", "의료기기"), t("Family history", "가족력"), t("Social history", "사회력"),
      t("Care team", "진료팀"), t("Advance directive", "사전의료의향 기록"),
    ][Self.allCases.firstIndex(of: self)!]
  }
  var icon: String {
    [
      "stethoscope", "waveform.path.ecg", "pills.fill", "exclamationmark.triangle.fill",
      "cross.case.fill", "calendar", "square.stack.3d.up.fill", "doc.text.fill",
      "syringe", "bandage", "target", "medical.thermometer", "person.2", "house",
      "person.3", "doc.text",
    ][Self.allCases.firstIndex(of: self)!]
  }
  var color: Color {
    [ink, .pink, .indigo, .orange, .blue, .purple, .blue, .brown,
     .green, .blue, .orange, .indigo, .purple, .teal, .cyan, .secondary][
      Self.allCases.firstIndex(of: self)!]
  }
}
enum SectionID: Int, CaseIterable {
  case overview, timeline, trends, care, imaging, visits
  var name: String {
    [
      t("Overview", "요약"), t("Timeline", "진료 이력"), t("Trends", "측정 추이"), t("Care plan", "관리 계획"),
      t("Imaging", "의료 영상"), t("Encounters", "진료실"),
    ][rawValue]
  }
  var icon: String {
    [
      "rectangle.grid.2x2", "clock.arrow.circlepath", "chart.xyaxis.line", "checklist",
      "square.stack.3d.up", "stethoscope",
    ][rawValue]
  }
}
enum Sheet: Identifiable {
  case member
  case profile(UUID)
  case edit(UUID, Kind, Entry?)
  case detail(UUID, Entry)
  case workflow(Workflow)
  case unlock
  case exchange(UUID)
  case integratedEMR(UUID)
  var id: String {
    switch self {
    case .member: return "member"
    case .profile(let id): return "profile-" + id.uuidString
    case .edit(let id, let k, let e):
      return "edit-" + id.uuidString + k.rawValue + (e?.id.uuidString ?? "")
    case .detail(let id, let e): return "detail-" + id.uuidString + e.id.uuidString
    case .workflow(let w): return w.id.uuidString
    case .unlock: return "unlock"
    case .exchange(let id): return "exchange-" + id.uuidString
    case .integratedEMR(let id): return "integrated-emr-" + id.uuidString
    }
  }
}
@MainActor @Observable final class EMRWorkspace {
  let integratedEMR = IntegratedEMRSession()
  var focusedVisitID: UUID?
  var workspace: Desk = .queue
  var workID: UUID?
  var desk: Desk? = .queue {
    didSet {
      if let desk, workspace != desk {
        workspace = desk
        workID = nil
        query = ""
      }
    }
  }
  var book = Household()
  var selected: UUID?
  var tab = SectionID.overview
  var chart: Member? { book[selected] }
  var query = ""
  var metric = Metric.pulse
  var sheet: Sheet?
  var banner: String?
  var demo = true
  var locked = false
  var vault: Vault?
  var session = UUID()
  var lastAction = Date()
  let storageURL: URL
  let previousURL: URL?
  var legacy: URL? {
    guard !FileManager.default.fileExists(atPath: storageURL.path), let previousURL,
      FileManager.default.fileExists(atPath: previousURL.path)
    else { return nil }
    return previousURL
  }
  var hasFile: Bool { FileManager.default.fileExists(atPath: storageURL.path) || legacy != nil }
  static var location: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("OpenHealthEMR/Records.emr")
  }
  private var screens: Bool {
    #if DEBUG
      return CommandLine.arguments.contains("--screens")
    #else
      return false
    #endif
  }
  init(storageURL: URL? = nil) {
    self.storageURL = storageURL ?? Self.location
    previousURL =
      storageURL == nil
      ? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("OpenHealthFamily/Family.emr") : nil
    if hasFile && !screens {
      demo = false
      locked = true
    } else {
      samples()
    }
  }
  func samples() {
    reset()
    demo = true
    locked = false
    book = Fixtures.make()
    focusedVisitID = nil
    selected = book.members.first?.id
  }
  func reset() {
    integratedEMR.clear()
    desk = .queue
    workID = nil
    sheet = nil
    session = UUID()
    banner = nil
    vault = nil
    focusedVisitID = nil
    selected = nil
    query = ""
    book = Household()
    tab = .overview
    metric = .pulse
  }
  func lock() {
    integratedEMR.clear()
    if case .integratedEMR = sheet { sheet = nil }
    // Invalidate pending unlock work even if a passphrase sheet was shown from the sample.
    if demo {
      if case .unlock = sheet {
        sheet = nil
        session = UUID()
      }
      return
    }
    reset()
    locked = true
  }
  func checkIdle(at now: Date) {
    guard now.timeIntervalSince(lastAction) >= 300 else { return }
    if !locked { lock() }
  }
  func open(_ store: Vault, _ data: Household, session ticket: UUID) {
    guard ticket == session else { return }
    if demo { guard case .unlock = sheet else { return } }
    reset()
    demo = false
    locked = false
    lastAction = Date()
    vault = store
    book = data
    focusedVisitID = nil
    selected = data.members.first?.id
  }
  func addMember(_ person: Member, registration: Registration = Registration()) throws {
    guard case .member = sheet else { throw Issue.conflict }
    try write {
      try $0.register(person)
      try $0.demographics(registration, for: person.id)
    }
    sheet = nil
    query = ""
    desk = .registry
    select(person.id)
  }
  func select(_ id: UUID) {
    guard !locked, sheet == nil, book[id] != nil else { return }
    if workspace == .registry { workID = id }
    desk = nil
    guard selected != id else { return }
    focusedVisitID = nil
    selected = id
    tab = .overview
    metric = .pulse
  }
  func write(_ action: (inout Household) throws -> Void) throws {
    guard !locked else { throw Issue.locked }
    var next = book
    try action(&next)
    guard next != book else { return }
    if !demo {
      guard let vault, !locked else { throw Issue.locked }
      try vault.save(next)
    }
    book = next
  }
  func viewer() {
    guard
      let url = NSWorkspace.shared.urlForApplication(
        withBundleIdentifier: "us.myong.openhealth.imaging-viewer")
    else {
      banner = t(
        "Install OpenHealth Imaging to open the DICOM viewer.", "OpenHealth Imaging 뷰어를 먼저 설치하세요.")
      return
    }
    NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, error in
      if error != nil {
        Task { @MainActor in self.banner = t("Could not launch Imaging.", "뷰어 실행 실패") }
      }
    }
  }
}
enum Fixtures {
  static func make() -> Household {
    var b = Household()
    let patients = [
      (t("Mina Park", "박민아"), t("Outpatient", "외래"), "1992-04-16"),
      (t("Daniel Kim", "김도윤"), t("Outpatient", "외래"), "1990-02-17"),
      (t("Hana Kim", "김하나"), t("Pediatrics", "소아"), "2018-09-21"),
      (t("Eun Park", "박은영"), t("Outpatient", "외래"), "1964-11-08"),
    ]
    for (i, v) in patients.enumerated() {
      let p = Member(v.0, v.1, birth: v.2, tint: i)
      do {
        try b.register(p)
        func add(_ e: Entry) throws { try b.save(e, for: p.id) }
        if i == 0 {
          try add(
            Entry(
              .allergy, t("Penicillin", "페니실린"), t("Rash · patient reported", "발진 · 자가 기록"),
              date: days(-240)))
          try add(Entry(.problem, t("Seasonal allergies", "계절성 알레르기"), date: days(-125)))
          try add(
            Entry(
              .medication, t("Cetirizine", "세티리진"),
              t("Allergy clinic · home list", "알레르기내과 · 자가 기록"), date: days(-25)))
          try add(
            Entry(
              .medication, t("Vitamin D", "비타민 D"), t("Supplement · home list", "영양제 · 자가 기록"),
              date: days(-50)))
          try add(
            Entry(
              .imaging, t("Chest CT", "흉부 CT"),
              t(
                "Radiology · 160 slices\nSynthetic chest series in OpenHealth Imaging.",
                "영상의학과 · 160장\nOpenHealth Imaging의 합성 흉부 영상입니다."), date: days(-11)))
          try add(
            Entry(
              .visit, t("Allergy consultation", "알레르기 상담"),
              t(
                "Willow Clinic · Outpatient\n\nDiscussed seasonal symptoms. Patient requested a copy of the visit summary.",
                "버드나무의원 · 외래\n\n계절성 증상 상담. 진료 요약 사본 요청."), date: days(-25)))
          try add(
            Entry(
              .report, t("Complete blood count", "일반 혈액 검사"),
              t("Maple Laboratory · Final", "단풍검사센터 · 최종 보고서"), date: days(-15)))
          try add(
            Entry(
              .followUp, t("Annual eye exam", "정기 안과 검진"), t("Lake Eye Center", "호수안과"),
              date: days(19)))
        }
        try add(
          Entry(
            .visit, t("Primary care visit", "가정의학과 진료"),
            t(
              "Maple Medical Center · Outpatient\n\nReviewed the health log and brought a copy of previous records.",
              "단풍의료원 · 외래\n\n환자가 작성한 건강 기록과 이전 검사 이력을 검토함."), date: days(-2 - i)))
        try add(
          Entry(
            .followUp, t("Review test results", "검사 결과 상담"), t("Maple Medical Center", "단풍의료원"),
            date: days(4 + i)))
        for (m, values) in [
          (Metric.pulse, [70.0, 73, 69, 72, 75, 74, 71, 72, 68, 70, 74, 72]),
          (.weight, [63.8, 63.2, 63.6, 63.4, 63.1, 63.3, 62.9, 63.2, 62.8, 62.6, 62.7, 62.5]),
          (.systolic, [112, 115, 120, 118, 114, 119, 115, 117, 116, 120, 117, 118]),
        ] {
          if i > 0 && m != .pulse { continue }
          for (j, value) in values.enumerated() {
            try add(
              Entry(
                .measurement, m.label, t("Home reading", "가정 측정"), date: days((j - 11) * 6 - 1),
                metric: m, value: value + Double(i * 3)))
          }
        }
      } catch { assertionFailure("Invalid fixture") }
    }
    do { try seedClinic(&b) } catch { assertionFailure("Invalid clinic fixture") }
    return b
  }
}
