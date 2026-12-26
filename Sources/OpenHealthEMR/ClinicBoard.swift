import ChartKit
import SwiftUI

func won(_ n: Int) -> String { "₩" + n.formatted(.number.grouping(.automatic)) }
func moment(_ d: Date) -> String {
  d.formatted(.dateTime.year().month().day().hour().minute().locale(displayLocale))
}
func hour(_ d: Date) -> String {
  String(
    format: "%02d:%02d", Calendar.current.component(.hour, from: d),
    Calendar.current.component(.minute, from: d))
}
enum Desk: String, CaseIterable {
  case queue, registry, orders, billing, recalls
  var label: String {
    switch self {
    case .queue: return t("Schedule", "예약·접수")
    case .registry: return t("Patients", "환자 관리")
    case .orders: return t("Orders & results", "오더·결과")
    case .recalls: return t("Follow-ups", "후속 일정")
    case .billing: return t("Billing", "수납 관리")
    }
  }
  var icon: String {
    switch self {
    case .queue: return "calendar"
    case .registry: return "person.2"
    case .orders: return "list.clipboard"
    case .billing: return "creditcard"
    case .recalls: return "calendar.badge.clock"
    }
  }
}
extension VisitStage {
  var label: String {
    [
      t("Scheduled", "예약"), t("Waiting", "대기"), t("In visit", "진료 중"), t("Completed", "완료"),
      t("Cancelled", "취소"), t("No-show", "미방문"),
    ][Self.allCases.firstIndex(of: self)!]
  }
  var color: Color {
    [.blue, .orange, ink, .indigo, .secondary, .secondary][Self.allCases.firstIndex(of: self)!]
  }
}
extension Service {
  var label: String {
    [
      t("Lab", "검사"), t("Imaging", "영상"), t("Procedure", "처치"), t("Prescription", "처방"),
      t("Referral", "의뢰"),
    ][Self.allCases.firstIndex(of: self)!]
  }
  var icon: String {
    ["testtube.2", "square.stack.3d.up", "bandage", "pills", "arrowshape.turn.up.right"][
      Self.allCases.firstIndex(of: self)!]
  }
}
extension OrderStage {
  var label: String {
    switch self {
    case .requested: return t("Requested", "의뢰됨")
    case .reported: return t("Needs review", "확인 대기")
    case .reviewed: return t("Reviewed", "확인됨")
    case .cancelled: return t("Withdrawn", "철회")
    }
  }
}
extension TransactionLine.Action {
  var label: String {
    switch self {
    case .charge: return t("Charge", "비용")
    case .payment: return t("Payment", "수납")
    case .refund: return t("Refund", "환불")
    case .void: return t("Void charge", "비용 취소")
    }
  }
}
struct Badge: View {
  let text: String
  let color: Color
  var body: some View {
    Text(text).font(.callout.weight(.semibold)).foregroundStyle(color).padding(.horizontal, 10)
      .padding(.vertical, 5).background(color.opacity(0.11), in: Capsule()).fixedSize()
  }
}
