import ChartKit
import XCTest

@testable import FamilyEMR

final class WorkspaceTests: XCTestCase {
  let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  var file: URL { dir.appendingPathComponent("family.emr") }
  override func tearDown() { try? FileManager.default.removeItem(at: dir) }
  @MainActor func testNewMemberBecomesActiveAndReselectPreservesTab() async throws {
    let app = FamilyWorkspace(storageURL: file)
    let p = Member("Added member", "Sibling", birth: "1981-06-01")
    app.sheet = .member
    try app.addMember(p)
    XCTAssertEqual(app.selected, p.id)
    XCTAssertNil(app.sheet)
    app.tab = .trends
    app.metric = .weight
    app.select(p.id)
    XCTAssertTrue(app.tab == .trends)
    XCTAssertEqual(app.metric, .weight)
  }
  @MainActor func testSamplesNeverPersist() async throws {
    let app = FamilyWorkspace(storageURL: file)
    XCTAssertTrue(app.demo)
    let id = try XCTUnwrap(app.selected)
    try app.write { try $0.save(Entry(.visit, "Synthetic"), for: id) }
    XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    app.samples()
    XCTAssertNil(app.book[id])
  }
  @MainActor func testSelectionCannotRetargetOpenEditor() async throws {
    let app = FamilyWorkspace(storageURL: file)
    let first = try XCTUnwrap(app.selected)
    let second = app.book.members[1].id
    app.sheet = .edit(first, .visit, nil)
    app.select(second)
    XCTAssertEqual(app.selected, first)
    app.sheet = nil
    app.select(second)
    XCTAssertEqual(app.selected, second)
  }
  @MainActor func testDelayedUnlockAfterSleepIgnored() async throws {
    let app = FamilyWorkspace(storageURL: file)
    app.sheet = .unlock
    let ticket = app.session
    let v = try Vault.create(file, password: "synthetic-test-only")
    app.lock()
    app.open(v, Household(), session: ticket)
    XCTAssertNotEqual(app.session, ticket)
    XCTAssertNil(app.vault)
    XCTAssertNil(app.sheet)
    XCTAssertTrue(app.demo)
  }
  @MainActor func testLockedUnlockInvalidated() async throws {
    let v = try Vault.create(file, password: "synthetic-test-only")
    let app = FamilyWorkspace(storageURL: file)
    XCTAssertTrue(app.locked)
    let ticket = app.session
    app.lock()
    app.open(v, Household(), session: ticket)
    XCTAssertTrue(app.locked)
    XCTAssertNil(app.vault)
    XCTAssertThrowsError(try app.write { try $0.register(Member("Test", "", birth: "1991-01-01")) })
  }
  @MainActor func testIdleClearsAllAndNoOpPreservesBackup() async throws {
    let v = try Vault.create(file, password: "synthetic-test-only")
    let app = FamilyWorkspace(storageURL: file)
    app.open(v, Household(), session: app.session)
    let p = Member("Test", "", birth: "1991-01-01")
    try app.write { try $0.register(p) }
    app.select(p.id)
    app.query = "Sample"
    let bytes = try Data(contentsOf: file)
    try app.write { _ in }
    XCTAssertEqual(try Data(contentsOf: file), bytes)
    app.sheet = .member
    app.checkIdle(at: app.lastAction.addingTimeInterval(299))
    XCTAssertFalse(app.locked)
    app.checkIdle(at: app.lastAction.addingTimeInterval(300))
    XCTAssertTrue(app.locked)
    XCTAssertTrue(app.book.members.isEmpty)
    XCTAssertNil(app.vault)
    XCTAssertNil(app.sheet)
    XCTAssertNil(app.selected)
    XCTAssertEqual(app.query, "")
  }
}
