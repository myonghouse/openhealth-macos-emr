import ChartKit
import Foundation

extension Fixtures {
  static func seedClinic(_ b: inout Household) throws {
    let now = Date()
    let today = Calendar.current.startOfDay(for: now)
    let reasons = [
      t("Follow-up consultation", "경과 상담"), t("Annual check-up", "정기 검진"),
      t("Growth review", "성장 상담"), t("New consultation", "초진 상담"),
    ]
    for (i, p) in b.members.enumerated() {
      var demographics = Registration()
      demographics.number = "OH-\(1042+i)"
      demographics.coverage = t("Self-pay", "일반")
      try b.demographics(demographics, for: p.id)
      let date = today.addingTimeInterval(Double(9 * 60 + i * 25) * 60)
      let stamp = min(now, date)
      let id = try b.book(
        for: p.id, at: date, minutes: 20,
        clinician: i == 2 ? t("J. Lee", "이서진") : t("S. Han", "한수현"),
        department: i == 2 ? t("Pediatrics", "소아청소년과") : t("General practice", "일반진료"),
        reason: reasons[i], now: today)
      func visit() throws -> Encounter {
        guard let v = b[p.id]?.records.encounters.first(where: { $0.id == id }) else {
          throw Issue.invalid
        }
        return v
      }
      func apply(_ action: ClinicalAction) throws {
        let v = try visit()
        try b.apply(action, to: v, for: p.id, now: stamp)
      }
      if i == 1 {
        try b.save(
          Entry(.followUp, t("Call to confirm visit", "방문 확인 연락"), date: days(-1)), for: p.id)
      }
      if i == 3 { continue }
      try apply(.arrive)
      if i == 1 { continue }
      try apply(.start)
      try apply(.charge(t("Consultation", "진찰료"), i == 2 ? 18000 : 24000))
      if i == 2 {
        try apply(.request(.laboratory, t("Blood test", "혈액 검사"), "", nil, allergiesChecked: false))
        continue
      }
      try apply(
        .request(
          .laboratory, t("Complete blood count", "일반 혈액 검사"), t("Maple Laboratory", "단풍검사센터"), nil,
          allergiesChecked: false))
      guard let lab = try visit().orders.first else { throw Issue.invalid }
      try apply(
        .result(
          lab.id, t("Synthetic report received. Review requested.", "합성 결과 수신. 담당자 검토 요청."),
          flag: true))
      try apply(
        .request(
          .imaging, t("Chest radiograph", "흉부 X선"), t("Radiology", "영상의학과"), nil,
          allergiesChecked: false))
      try apply(.charge(t("Laboratory services", "검사료"), 38000))
      try apply(.pay(t("Card", "카드"), 40000))
      var note = VisitNote()
      note.subjective = t("Follow-up on seasonal symptoms.", "계절성 증상 경과 상담.")
      note.objective = t("Home measurements reviewed.", "자가 측정 기록 확인.")
      note.assessment = t("History reviewed with patient.", "환자와 이전 진료 이력 검토.")
      note.plan = t("Follow up when reports are available.", "결과 수신 후 재상담.")
      try apply(.document(note, "", t("Seasonal allergies", "계절성 알레르기"), final: true))
    }
  }
}
