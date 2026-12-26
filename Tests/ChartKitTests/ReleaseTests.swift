import XCTest

@testable import ChartKit

final class ReleaseChartTests: XCTestCase {
  func testSOAPSearch() {
    var e = Entry(.visit, "Review", "clinic")
    var n = VisitNote()
    n.subjective = "one"
    n.objective = "two"
    n.assessment = "three"
    n.plan = "four"
    e.visit = n
    for word in ["  ", "One", "TWO", "three", "four", "clinic", "review"] {
      XCTAssertTrue(e.matches(word))
    }
    XCTAssertFalse(e.matches("absent"))
  }
  func testInvalidTimeAndColor() {
    let p = Member("A", "", birth: "1990-01-01", tint: -1)
    XCTAssertEqual(p.tint, 0)
    XCTAssertThrowsError(
      try Entry(.followUp, "Future", date: Date(timeIntervalSinceReferenceDate: .infinity))
        .validated())
  }
  func testEditedProfileInvalidatesPreview() async throws {
    var h = try fixture()
    let b = try await batch(a)
    try h.update(id: a.id, name: "Different", relation: "", birth: a.birth, contact: "")
    XCTAssertThrowsError(try h.merge(b, into: a.id, confirming: "demo-1042"))
    XCTAssertTrue(h[a.id]!.entries.isEmpty)
  }
  func testNameMismatchNeedsExactIdentifier() async throws {
    var h = try fixture()
    let b = try await batch(a)
    XCTAssertTrue(b.nameMismatch)
    XCTAssertThrowsError(try h.merge(b, into: a.id))
    XCTAssertThrowsError(try h.merge(b, into: a.id, confirming: "demo-1043"))
    try h.merge(b, into: a.id, confirming: "demo-1042")
    XCTAssertFalse(h[a.id]!.entries.isEmpty)
  }
  func testAtomicBatchRejectsDuplicateSource() async throws {
    var h = try fixture()
    let b = try await batch(a)
    let e = try XCTUnwrap(b.events.first)
    let invalid = ImportBatch(
      name: b.name, birth: a.birth, member: a.id, key: b.key, events: [e, e], skipped: 0,
      baseline: a)
    XCTAssertThrowsError(try h.merge(invalid, into: a.id, confirming: "demo-1042"))
    XCTAssertEqual(h[a.id], a)
  }
  let a = Member("Sandbox patient", "", birth: "1992-04-16")
  func fixture() throws -> Household {
    var h = Household()
    try h.register(a)
    return h
  }
  func batch(_ p: Member) async throws -> ImportBatch {
    try await ImportBatch.fetch(
      for: p, patient: "demo-1042", resource: "Observation", endpoint: "", bearer: "", sample: true)
  }
}
final class ExchangeReviewTests: XCTestCase {
  func testPulseAlias() {
    XCTAssertTrue(
      ImportBatch.matchesUnit(
        .pulse, unit: "/min",
        json: #"{"valueQuantity":{"code":"/min","system":"http://unitsofmeasure.org"}}"#))
  }
  func testPressureAlias() {
    XCTAssertTrue(
      ImportBatch.matchesUnit(
        .systolic, unit: "mm[Hg]", json: #"{"valueQuantity":{"code":"mm[Hg]"}}"#))
  }
  func testConflictingUnit() {
    XCTAssertFalse(
      ImportBatch.matchesUnit(.weight, unit: "kg", json: #"{"valueQuantity":{"code":"lb"}}"#))
    XCTAssertFalse(
      ImportBatch.matchesUnit(
        .weight, unit: "kg", json: #"{"valueQuantity":{"system":"urn:other"}}"#))
  }
  func testDatePrecision() {
    for d in [
      "2026-01", "2026", "2026-02-31T00:00:00Z", "2026-01-01T12:01:02Zextra", "2026-11-01T12:00:00",
    ] { XCTAssertNil(ImportBatch.parsedDate(d), d) }
    XCTAssertNotNil(ImportBatch.parsedDate("2026-01-01T12:01:00+09:00"))
  }
  func testWithdrawalRemovesActivePoint() throws {
    let a = Member("Test", "", birth: "1994-05-01")
    var h = Household()
    try h.register(a)
    var row = Entry(.measurement, "Pulse", metric: .pulse, value: 70)
    row.source = "Observation/1"
    func snapshot(_ person: Member, _ e: Entry) -> ImportBatch {
      ImportBatch(
        name: a.name, birth: a.birth, member: a.id, key: "https://demo.invalid/fhir/Patient/a",
        events: [e], skipped: 0, baseline: person)
    }
    try h.merge(snapshot(a, row), into: a.id)
    XCTAssertEqual(h[a.id]?.readings(.pulse).count, 1)
    let revoked = ImportBatch.closure(row, status: "entered-in-error")
    let b = snapshot(h[a.id]!, revoked)
    try h.merge(b, into: a.id)
    XCTAssertEqual(h[a.id]?.readings(.pulse).count, 0)
    XCTAssertEqual(h[a.id]?.history.count, 2)
    XCTAssertTrue(h[a.id]!.entries.first!.closed)
  }
}
final class StorageReviewTests: XCTestCase {
  let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  var file: URL { dir.appendingPathComponent("store.emr") }
  let password = "test-only-fixture"
  override func tearDown() { try? FileManager.default.removeItem(at: dir) }
  func testCannotOverwriteOnCreate() throws {
    _ = try Vault.create(file, password: password)
    let original = try Data(contentsOf: file)
    XCTAssertThrowsError(try Vault.create(file, password: password))
    XCTAssertEqual(original, try Data(contentsOf: file))
  }
  func testFailedBackupLeavesPrimary() throws {
    let v = try Vault.create(file, password: password)
    let before = try Data(contentsOf: file)
    try FileManager.default.createDirectory(
      at: file.appendingPathExtension("backup"), withIntermediateDirectories: false)
    XCTAssertThrowsError(try v.save(Household()))
    XCTAssertEqual(try Data(contentsOf: file), before)
  }
  func testSaveDoesNotRecreateRemovedStore() throws {
    let v = try Vault.create(file, password: password)
    try FileManager.default.moveItem(at: file, to: dir.appendingPathComponent("moved.emr"))
    XCTAssertThrowsError(try v.save(Household()))
    XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
  }
  func testPriorGenerationRestores() throws {
    let v = try Vault.create(file, password: password)
    var h = Household()
    let p = Member("Sample", "", birth: "1997-02-10")
    try h.register(p)
    try v.save(h)
    let before = h
    try h.save(Entry(.visit, "One"), for: p.id)
    try v.save(h)
    let backup = try Vault.unlock(file.appendingPathExtension("backup"), password: password).1
    XCTAssertEqual(backup, before)
  }
  func testRejectedUnlockReleasesWriter() throws {
    _ = try Vault.create(file, password: password)
    XCTAssertThrowsError(try Vault.unlock(file, password: "wrong"))
    let store = try Vault.unlock(file, password: password).0
    XCTAssertNoThrow(try store.save(Household()))
  }
}
