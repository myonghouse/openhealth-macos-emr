import XCTest

@testable import ChartKit

final class ClinicalTests: XCTestCase {
  let p = Member("Example", "", birth: "1991-01-01"), q = Member("Another", "", birth: "1981-01-01")
  var h = Household()
  let now = Date().addingTimeInterval(-600)
  override func setUpWithError() throws {
    try h.register(p)
    try h.register(q)
  }
  var visit: Encounter { h[p.id]!.records.encounters[0] }
  func schedule(_ id: UUID, offset: Double = 0, doctor: String = "A", walk: Bool = false) throws {
    try h.book(
      for: id, at: now.addingTimeInterval(offset), minutes: 20, clinician: doctor,
      department: "Dept", reason: "Reason", walkIn: walk, now: now)
  }
  func apply(_ a: ClinicalAction) throws {
    let old = visit
    try h.apply(a, to: old, for: p.id)
  }
  func start() throws {
    try schedule(p.id, walk: true)
    try apply(.start)
  }
  func finish() throws {
    var note = VisitNote()
    note.plan = "follow-up"
    try apply(.document(note, "ABC", "Description", final: true))
  }
  func testIndependentPatientNumbers() throws {
    var r = Registration()
    r.number = " m-123 "
    try h.demographics(r, for: p.id)
    XCTAssertEqual(h[p.id]?.mrn, "M-123")
    r.number = "M-123"
    XCTAssertThrowsError(try h.demographics(r, for: q.id))
    XCTAssertNotEqual(h[q.id]?.mrn, r.number)
  }
  func testSlots() throws {
    try schedule(p.id)
    XCTAssertThrowsError(try schedule(q.id, offset: 100, doctor: " a "))
    XCTAssertThrowsError(try schedule(p.id, doctor: "B"))
    try schedule(q.id, offset: 1200)
    let before = h
    XCTAssertThrowsError(try apply(.reschedule(now.addingTimeInterval(200))))
    XCTAssertEqual(before, h)
    try apply(.cancel("Changed plans"))
    try schedule(p.id)
  }
  func testWalkInOrderIndependence() throws {
    try schedule(p.id, walk: true)
    try schedule(q.id)
    XCTAssertThrowsError(try schedule(p.id, walk: true))
    try apply(.cancel("Moved"))
    try schedule(p.id, walk: true)
  }
  func testNoShow() throws {
    try schedule(p.id, offset: 60000)
    XCTAssertThrowsError(try apply(.noShow))
    try apply(.reschedule(now))
    try apply(.noShow)
    XCTAssertThrowsError(try apply(.arrive))
  }
  func testStaleAndWrongPatientAreAtomic() throws {
    try schedule(p.id)
    let saved = visit
    XCTAssertThrowsError(try apply(.start))
    XCTAssertThrowsError(try h.apply(.arrive, to: saved, for: q.id))
    try apply(.arrive)
    XCTAssertThrowsError(try h.apply(.start, to: saved, for: p.id))
    XCTAssertEqual(visit.stage, .waiting)
    XCTAssertTrue(h[q.id]!.records.encounters.isEmpty)
  }
  func testNoteRequiresDiagnosisAndBecomesImmutable() throws {
    try start()
    try apply(.document(VisitNote(), "", "", final: false))
    XCTAssertThrowsError(try apply(.document(VisitNote(), "", "Test", final: true)))
    try finish()
    let note = visit.note
    XCTAssertThrowsError(try apply(.document(VisitNote(), "", "", final: false)))
    let linked = try XCTUnwrap(h[p.id]?.entries.first)
    var edited = linked
    edited.title = "Overwritten"
    XCTAssertThrowsError(try h.save(edited, for: p.id, expecting: linked))
    try apply(.addendum("Additional note"))
    XCTAssertEqual(visit.note, note)
    XCTAssertEqual(h[p.id]?.active(.visit).count, 2)
    XCTAssertEqual(visit.addenda.first?.detail, "Additional note")
  }
  func testPostVisitResults() throws {
    try start()
    try apply(.request(.imaging, "Study", "", nil, allergiesChecked: false))
    let id = visit.orders[0].id
    try finish()
    XCTAssertThrowsError(try apply(.review(id)))
    try apply(.result(id, "Report", flag: true))
    XCTAssertThrowsError(try apply(.result(id, "Overwritten", flag: false)))
    XCTAssertEqual(visit.pendingOrders.first?.flagged, true)
    try apply(.review(id))
    XCTAssertTrue(visit.pendingOrders.isEmpty)
    try apply(.withdraw(id, "Amended"))
    XCTAssertTrue(h[p.id]!.active(.imaging).isEmpty)
    XCTAssertThrowsError(try apply(.review(id)))
    XCTAssertEqual(try JSONDecoder().decode(Household.self, from: JSONEncoder().encode(h)), h)
  }
  func testPrescriptionRequiresReviewAndWithdrawalClosesMedication() throws {
    try start()
    var r = Prescription()
    func write(_ ok: Bool) throws {
      try apply(.request(.prescription, "Demo", "", r, allergiesChecked: ok))
    }
    XCTAssertThrowsError(try write(true))
    r.dose = "A"
    r.route = "B"
    r.duration = "C"
    r.frequency = "D"
    XCTAssertThrowsError(try write(false))
    try write(true)
    XCTAssertEqual(h[p.id]?.active(.medication).count, 1)
    try apply(.withdraw(visit.orders[0].id, "Stopped"))
    XCTAssertTrue(h[p.id]!.active(.medication).isEmpty)
    XCTAssertEqual(h[p.id]?.history.count, 2)
  }
  func testLedgerRollback() throws {
    try start()
    XCTAssertThrowsError(try apply(.charge("Test", Int.max)))
    try apply(.charge("Lab", 4000))
    let id = visit.lines[0].id
    try apply(.pay("Card", 2000))
    let before = h
    XCTAssertThrowsError(try apply(.refund("Credit", 2001)))
    XCTAssertThrowsError(try apply(.pay("Card", 2001)))
    XCTAssertThrowsError(try apply(.voidCharge(id, "Error")))
    XCTAssertEqual(h, before)
    try apply(.refund("Credit", 2000))
    try apply(.voidCharge(id, "Error"))
    XCTAssertThrowsError(try apply(.voidCharge(id, "Error")))
    XCTAssertEqual(visit.paid, 0)
    XCTAssertEqual(visit.due, 0)
    XCTAssertEqual(visit.lines.count, 4)
  }
  func testLegacyMigration() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("v1")
    let out = root.appendingPathComponent("v2")
    let password = UUID().uuidString
    let fixture = Data(
      """
      {"members":[{"id":"\(p.id)","name":"Demo","birth":"1991-01-01","relation":"Self","contact":"","tint":0,"history":[{"id":"\(UUID())","kind":"visit","title":"Visit","note":"Old","date":100,"recorded":100,"closed":false}]}]}
      """.utf8)
    let original = try JSONDecoder().decode(Household.self, from: fixture)
    do {
      let store = try Vault.create(url, password: password)
      try store.save(original)
    }
    let bytes = try Data(contentsOf: url)
    XCTAssertThrowsError(try Vault.migrate(from: url, to: out, password: "unrelated password"))
    XCTAssertFalse(FileManager.default.fileExists(atPath: out.path))
    do {
      let (store, migrated) = try Vault.migrate(from: url, to: out, password: password)
      XCTAssertEqual(migrated, original)
      var copy = migrated
      try copy.register(q)
      try store.save(copy)
    }
    XCTAssertThrowsError(try Vault.migrate(from: url, to: out, password: password))
    XCTAssertEqual(try Data(contentsOf: url), bytes)
    XCTAssertEqual(try Vault.unlock(out, password: password).1.members.count, 2)
    XCTAssertEqual(try Vault.unlock(url, password: password).1, original)
  }

  func testCorrectedResultKeepsOriginalAndResetsReview() throws {
    try start()
    try apply(.request(.laboratory, "Demo", "", nil, allergiesChecked: false))
    let id = visit.orders[0].id
    try apply(.result(id, "Original", flag: false))
    try apply(.review(id))
    try finish()
    XCTAssertThrowsError(try apply(.amend(id, "Updated", "", flag: true)))
    try apply(.amend(id, "Updated", "Correction", flag: true))
    XCTAssertEqual(visit.pendingOrders.first?.result, "Updated")
    XCTAssertNil(visit.orders[0].reviewedAt)
    XCTAssertEqual(h[p.id]?.history.filter { $0.id == id }.map(\.note), ["Original", "Updated"])
    XCTAssertEqual(h[p.id]?.active(.report).count, 1)
    try apply(.review(id))
    XCTAssertTrue(visit.pendingOrders.isEmpty)
  }
  func testQueueReturnOnlyForEmptyVisits() throws {
    try start()
    try apply(.returnToQueue)
    XCTAssertEqual(visit.stage, .waiting)
    try apply(.start)
    try apply(.charge("Test", 300))
    XCTAssertThrowsError(try apply(.returnToQueue))
  }
}
