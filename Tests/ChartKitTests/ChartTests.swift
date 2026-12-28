import XCTest

@testable import ChartKit

final class ChartTests: XCTestCase {
  let a = Member("Sample A", "Self", birth: "1992-04-16")
  let b = Member("Sample B", "Sibling", birth: "1992-04-16")
  func fixture() throws -> Household {
    var h = Household()
    try h.register(a)
    try h.register(b)
    return h
  }
  func testInvalidBirthAndEmptyName() throws {
    var h = try fixture()
    for day in ["", "2001-02-29", "2039-09-21", "1990", "1991-3-3"] {
      XCTAssertThrowsError(try h.register(Member("Name", "", birth: day)))
    }
    XCTAssertThrowsError(try h.register(Member(" ", "", birth: a.birth)))
    XCTAssertThrowsError(try h.register(a))
    XCTAssertEqual(h.members.count, 2)
  }
  func testExtendedHistoryRoundTrip() throws {
    var h = try fixture()
    let kinds: [Kind] = [.immunization, .procedure, .goal, .device, .familyHistory,
                         .socialHistory, .careTeam, .advanceDirective]
    for kind in kinds {
      try h.save(Entry(kind, kind.rawValue, "Synthetic note"), for: a.id)
    }
    let restored = try JSONDecoder().decode(Household.self, from: JSONEncoder().encode(h))
    for kind in kinds {
      XCTAssertEqual(restored[a.id]?.active(kind).first?.note, "Synthetic note")
      XCTAssertTrue(try XCTUnwrap(restored[b.id]).active(kind).isEmpty)
    }
  }
  func testSeparateMembers() throws {
    var h = try fixture()
    let visit = Entry(.visit, "Review")
    try h.save(visit, for: a.id)
    XCTAssertThrowsError(try h.save(visit, for: b.id))
    XCTAssertTrue(h[b.id]!.entries.isEmpty)
    XCTAssertThrowsError(try h.save(visit, for: UUID()))
  }
  func testNoOpAndStaleEdit() throws {
    var h = try fixture()
    try h.save(Entry(.visit, "A"), for: a.id)
    let old = try XCTUnwrap(h[a.id]?.entries.first)
    try h.save(old, for: a.id, expecting: old)
    XCTAssertEqual(h[a.id]?.history.count, 1)
    var e = old
    e.title = "B"
    try h.save(e, for: a.id, expecting: old)
    XCTAssertThrowsError(try h.save(old, for: a.id, expecting: old))
    XCTAssertEqual(h[a.id]?.entries.first?.title, "B")
    XCTAssertEqual(h[a.id]?.history.count, 2)
  }
  func testInvalidValues() throws {
    var h = try fixture()
    for v in [Double.infinity, Double.nan, 0, -11, 101] {
      XCTAssertThrowsError(
        try h.save(Entry(.measurement, "Sat", metric: .saturation, value: v), for: a.id))
    }
    XCTAssertThrowsError(try h.save(Entry(.measurement, "A"), for: a.id))
    XCTAssertThrowsError(try h.save(Entry(.visit, "A", metric: .pulse, value: 4), for: a.id))
  }
  func testMeasurementOrderingAndClosure() throws {
    var h = try fixture()
    for i in [1, 2, 4] {
      try h.save(
        Entry(
          .measurement, "A", date: Date().addingTimeInterval(-Double(i)), metric: .pulse,
          value: Double(i)), for: a.id)
    }
    XCTAssertEqual(h[a.id]?.readings(.pulse).compactMap(\.value), [4, 2, 1])
    let old = h[a.id]!.entries.first!
    var e = old
    e.closed = true
    try h.save(e, for: a.id, expecting: old)
    XCTAssertEqual(h[a.id]?.readings(.pulse).count, 2)
    XCTAssertEqual(h[a.id]?.history.count, 4)
  }
  func testFutureFollowUp() throws {
    var h = try fixture()
    let date = Date().addingTimeInterval(7200)
    XCTAssertThrowsError(try h.save(Entry(.visit, "Future", date: date), for: a.id))
    try h.save(Entry(.followUp, "Reminder", date: date), for: a.id)
  }
  func batch(_ p: Member, _ kind: String = "Observation") async throws -> ImportBatch {
    try await ImportBatch.fetch(
      for: p, patient: "demo-1042", resource: kind, endpoint: "", bearer: "", sample: true)
  }
  func testFHIRIdentity() async throws {
    var h = try fixture()
    let snapshot = try await batch(a)
    XCTAssertFalse(snapshot.events.isEmpty)
    XCTAssertThrowsError(try h.merge(snapshot, into: b.id, confirming: "demo-1042"))
    try h.merge(snapshot, into: a.id, confirming: "demo-1042")
    let other = try await batch(b)
    XCTAssertThrowsError(try h.merge(other, into: b.id, confirming: "demo-1042"))
    XCTAssertTrue(h[b.id]!.history.isEmpty)
  }
  func testFHIRReplayAndReadOnly() async throws {
    var h = try fixture()
    let first = try await batch(a)
    try h.merge(first, into: a.id, confirming: "demo-1042")
    let after = h
    XCTAssertThrowsError(try h.merge(first, into: a.id, confirming: "demo-1042"))
    let second = try await batch(h[a.id]!)
    try h.merge(second, into: a.id, confirming: "demo-1042")
    XCTAssertEqual(h, after)
    let e = h[a.id]!.entries.first!
    XCTAssertThrowsError(try h.save(e, for: a.id, expecting: e))
    XCTAssertEqual(h[a.id]?.readings(.pulse).count, 12)
  }
  func testStalePreview() async throws {
    var h = try fixture()
    let snap = try await batch(a)
    try h.save(Entry(.visit, "Later"), for: a.id)
    XCTAssertThrowsError(try h.merge(snap, into: a.id, confirming: "demo-1042"))
  }
  func testWrongBirthday() async throws {
    do {
      _ = try await batch(Member("Person", "", birth: "1991-01-01"))
      XCTFail()
    } catch Issue.patient {}
  }
  func testAllFHIRTypes() async throws {
    for k in ImportBatch.types {
      let snap = try await batch(a, k)
      XCTAssertTrue(snap.events.allSatisfy { $0.source?.hasPrefix(k + "/") == true })
      XCTAssertGreaterThan(snap.events.count + snap.skipped, 0, k)
    }
  }
  func testProfileLinkAndContact() async throws {
    var h = try fixture()
    let snap = try await batch(a)
    try h.merge(snap, into: a.id, confirming: "demo-1042")
    XCTAssertThrowsError(
      try h.update(id: a.id, name: "A", relation: "Self", birth: "1990-11-02", contact: "Test"))
    try h.update(id: a.id, name: "A", relation: "Self", birth: a.birth, contact: "Test")
    XCTAssertEqual(h[a.id]?.contact, "Test")
    XCTAssertEqual(h[b.id]?.contact, "")
  }
  func testVisitVersioning() throws {
    var h = try fixture()
    var e = Entry(.visit, "Review")
    var note = VisitNote()
    note.subjective = "Fictional example"
    note.plan = "Follow-up"
    e.visit = note
    try h.save(e, for: a.id)
    let decoded = try JSONDecoder().decode(Household.self, from: JSONEncoder().encode(h))
    XCTAssertEqual(decoded[a.id]?.entries.first?.visit?.plan, "Follow-up")
    var other = Entry(.problem, "Test")
    other.visit = note
    XCTAssertThrowsError(try h.save(other, for: a.id))
  }
  func testDates() {
    XCTAssertNotNil(ImportBatch.parsedDate("2024-02-29"))
    XCTAssertNil(ImportBatch.parsedDate("2024-02-30"))
    XCTAssertNotNil(ImportBatch.parsedDate("2025-04-01T12:31:02.111Z"))
  }
}
final class VaultTests: XCTestCase {
  let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  var file: URL { dir.appendingPathComponent("test.emr") }
  let pass = "synthetic-test-key"
  override func tearDown() { try? FileManager.default.removeItem(at: dir) }
  func testReadWriteAndBackup() throws {
    var family = Household()
    try family.register(Member("SyntheticName", "Self", birth: "1991-11-09"))
    do {
      let store = try Vault.create(file, password: pass)
      try store.save(family)
      XCTAssertNil(try Data(contentsOf: file).range(of: Data("SyntheticName".utf8)))
      XCTAssertThrowsError(try Vault.unlock(file, password: pass))
    }
    XCTAssertEqual(try Vault.unlock(file, password: pass).1, family)
    XCTAssertTrue(
      try Vault.unlock(file.appendingPathExtension("backup"), password: pass).1.members.isEmpty)
  }
  func testWrongPassphraseAndFileChange() throws {
    let store = try Vault.create(file, password: pass)
    XCTAssertThrowsError(try Vault.create(file, password: pass))
    var contents = try Data(contentsOf: file)
    contents[30] ^= 1
    try contents.write(to: file)
    XCTAssertThrowsError(try store.save(Household()))
    XCTAssertEqual(try Data(contentsOf: file), contents)
  }
  func testCantOpenWithWrongKey() throws {
    _ = try Vault.create(file, password: pass)
    XCTAssertThrowsError(try Vault.unlock(file, password: "incorrect"))
    XCTAssertNoThrow(try Vault.unlock(file, password: pass))
  }
  func testBadFile() throws {
    XCTAssertThrowsError(try Vault.create(file, password: "short"))
    _ = try Vault.create(file, password: pass)
    try Data([1, 2, 3]).write(to: file)
    XCTAssertThrowsError(try Vault.unlock(file, password: pass))
  }
}
