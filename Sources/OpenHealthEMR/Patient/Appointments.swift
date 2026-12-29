import SwiftUI

struct AppointmentPage {
  let offers: [OHMyBookingOffer]
  let rows: [OHMyAppointment]
  let links: ChartPageLinks?

  init(_ reply: OHMyAppointments, target: ChartPageTarget? = nil) throws {
    guard reply.hasPage, ClinicCollections.unique(reply.appointments, \.appointmentID)
    else { throw ClinicRPC.Failure.invalid }
    links = try ChartPageLinks.validate(reply.page, patient: reply.patientID,
      count: max(reply.appointments.count, reply.offers.count), target: target)
    let dates = PatientDates()
    for r in reply.appointments {
      guard r.patientID == reply.patientID, r.version > 0,
        !r.clinic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        !r.service.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        [.requested, .confirmed, .cancelled, .completed].contains(r.state),
        r.state == .completed || (!r.canRequestConfirmation && r.confirmationReference.isEmpty),
        r.confirmationReference.isEmpty || !r.confirmationReference.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        let start = dates.instant(r.startsAt), let end = dates.instant(r.endsAt), end > start
      else { throw ClinicRPC.Failure.invalid }
    }
    guard reply.offers.count <= 20, ClinicCollections.unique(reply.offers, \.offerID)
    else { throw ClinicRPC.Failure.invalid }
    for o in reply.offers {
      let old = reply.appointments.first { $0.appointmentID == o.appointmentID }
      guard o.patientID == reply.patientID, [.book, .move, .cancel].contains(o.action),
        !o.clinic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        !o.service.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        let start = dates.instant(o.startsAt), let end = dates.instant(o.endsAt), end > start
      else { throw ClinicRPC.Failure.invalid }
      if o.action == .book {
        guard o.appointmentID.isEmpty, o.appointmentVersion == 0 else { throw ClinicRPC.Failure.invalid }
      } else {
        guard let old, [.requested, .confirmed].contains(old.state), old.version == o.appointmentVersion,
          old.clinic == o.clinic, old.service == o.service else { throw ClinicRPC.Failure.invalid }
      }
      if o.action == .cancel {
        guard o.slotID.isEmpty, o.slotVersion == 0, old?.startsAt == o.startsAt,
          old?.endsAt == o.endsAt else { throw ClinicRPC.Failure.invalid }
      } else {
        guard !o.slotID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, o.slotVersion > 0,
          old.flatMap({ dates.instant($0.startsAt) }) != start else { throw ClinicRPC.Failure.invalid }
      }
    }
    offers = reply.offers
    rows = reply.appointments
  }
}

extension ClinicRPC {
  func appointmentPage(_ target: ChartPageTarget?) async throws -> AppointmentPage {
    var q = OHMyRecordsQuery()
    q.page = ChartPageLinks.request(target)
    let response = try await listMyAppointments(q)
    try Task.checkCancellation()
    return try AppointmentPage(response, target: target)
  }
}

struct MyAppointmentList: View {
  let page: AppointmentPage
  let change: (OHMyBookingOffer) -> Void
  @State private var choice: OHMyBookingOffer?
  let request: (OHMyAppointment) -> Void
  @State private var selected: OHMyAppointment?
  let go: (ChartPageTarget) -> Void
  private func summary(_ offer: OHMyBookingOffer) -> String {
    let previous = page.rows.first { $0.appointmentID == offer.appointmentID }
    let prefix = offer.action == .move ? (previous?.startsAt ?? "") + " → " : ""
    return "\(offer.clinic) · \(offer.service) · \(prefix)\(offer.startsAt) – \(offer.endsAt)"
  }

  private func label(_ state: OHMyAppointment.State) -> String {
    switch state {
    case .requested: t("Requested", "신청")
    case .confirmed: t("Confirmed", "확정")
    case .cancelled: t("Cancelled", "취소")
    case .completed: t("Completed", "완료")
    default: t("Unknown", "미확인")
    }
  }
  var body: some View {
    Section(t("My appointments", "내 예약")) {
      ChartPager(links: page.links, listLabel: t("Appointment pages", "예약 페이지"), go: go)
      ForEach(page.offers, id: \.offerID) { offer in
        VStack(alignment: .leading) {
          Text(summary(offer))
          Button(offer.label, role: offer.action == .cancel ? .destructive : nil) { choice = offer }
        }
      }
      if page.rows.isEmpty { Text(t("No appointments", "예약 없음")) }
      ForEach(page.rows, id: \.appointmentID) { r in
        VStack(alignment: .leading) {
          Text("\(r.clinic) · \(r.service) · \(label(r.state))").font(.headline)
          Text("\(r.startsAt) – \(r.endsAt)")
          if !r.location.isEmpty { Text(r.location) }
          if !r.confirmationReference.isEmpty {
            Text(t("Request reference", "신청 접수번호") + " · " + r.confirmationReference)
          } else if r.canRequestVisit {
            Button(t("Request visit confirmation", "진료확인서 신청")) { selected = r }
          }
        }
      }
    }
    .confirmationDialog(t("Confirm appointment change", "예약 처리 확인"),
      isPresented: Binding(get: { choice != nil }, set: { if !$0 { choice = nil } }),
      titleVisibility: .visible, presenting: choice) { offer in
        Button(offer.label, role: offer.action == .cancel ? .destructive : nil) { change(offer) }
        Button(t("Go back", "돌아가기"), role: .cancel) {}
      } message: { offer in Text(summary(offer)) }
    .confirmationDialog(t("Request visit confirmation?", "진료확인서를 신청할까요?"),
      isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } }),
      titleVisibility: .visible, presenting: selected) { row in
        Button(t("Request", "신청")) { request(row) }
        Button(t("Cancel", "취소"), role: .cancel) {}
      } message: { row in Text(row.clinic + " · " + row.startsAt) }
  }
}

extension OHMyAppointment {
  var canRequestVisit: Bool {
    state == .completed && canRequestConfirmation && confirmationReference.isEmpty &&
      !patientID.isEmpty && !appointmentID.isEmpty && version > 0
  }

  func visitRequest() throws -> OHVisitConfirmationRequest {
    guard canRequestVisit else { throw ClinicRPC.Failure.invalid }
    var q = OHVisitConfirmationRequest()
    q.appointmentID = appointmentID
    q.expectedVersion = version
    q.requestID = UUID().uuidString
    return q
  }

  func visitReference(_ reply: OHVisitConfirmationReceipt, for q: OHVisitConfirmationRequest) throws -> String {
    guard canRequestVisit, reply.patientID == patientID, q.appointmentID == appointmentID,
      q.expectedVersion == version, !q.requestID.isEmpty, reply.hasRequest, reply.request == q,
      !reply.reference.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      PatientDates().instant(reply.receivedAt) != nil else { throw ClinicRPC.Failure.invalid }
    return reply.reference
  }
}

extension OHMyBookingOffer {
  var label: String {
    switch action {
    case .book: t("Book", "예약 신청")
    case .move: t("Reschedule", "예약 변경")
    case .cancel: t("Cancel appointment", "예약 취소")
    default: t("Unavailable", "이용 불가")
    }
  }

  func command(id: String = UUID().uuidString) -> OHMyBookingRequest {
    var q = OHMyBookingRequest()
    q.offerID = offerID
    q.action = action
    q.appointmentID = appointmentID
    q.appointmentVersion = appointmentVersion
    q.slotID = slotID
    q.slotVersion = slotVersion
    q.requestID = id
    return q
  }

  func result(_ reply: OHMyBookingReceipt, for q: OHMyBookingRequest) throws -> OHMyAppointment {
    let a = reply.appointment
    guard !q.requestID.isEmpty, q == command(id: q.requestID), reply.hasRequest, reply.request == q,
      reply.patientID == patientID, reply.hasAppointment, a.patientID == patientID,
      !a.appointmentID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      appointmentID.isEmpty || appointmentID == a.appointmentID,
      a.version > appointmentVersion, a.clinic == clinic, a.service == service,
      a.startsAt == startsAt, a.endsAt == endsAt,
      (action == .cancel ? a.state == .cancelled : [.requested, .confirmed].contains(a.state))
    else { throw ClinicRPC.Failure.invalid }
    return a
  }
}
