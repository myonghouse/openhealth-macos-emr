import AppKit
import ImagingViewer
import ViewerKit
import XCTest

@testable import OpenHealthEMR

final class ClinicDICOMTests: XCTestCase {
  @MainActor func testEmbeddedStudyChecksCitedFrame() async throws {
    let bytes = try SecondaryCapture.encode(rgba: Data(repeating: 255, count: 4096), width: 32, height: 32)
    let fields = try await DICOMFiles.metadata(bytes)
    func uid(_ group: UInt16, _ element: UInt16) throws -> String {
      try XCTUnwrap(fields.first { $0.tag == [group, element] }?.value)
    }
    let study = try uid(32, 13), series = try uid(32, 14), sop = try uid(8, 24)
    try ClinicDICOM.verify(bytes, study: study, series: series, sop: sop)
    let item = try await WorkstationStudy.load(study: study, series: series, instances: [sop], frame: 1) { _ in bytes }
    XCTAssertEqual(item.studyUID, study)
    _ = EmbeddedImagingViewer(source: item)
    do {
      _ = try await WorkstationStudy.load(study: study, series: series, instances: [sop], frame: 2) { _ in bytes }
      XCTFail("Invalid frame accepted")
    } catch ViewerError.invalid {}
  }
  func testReferencesAndMultipart() throws {
    XCTAssertFalse(ClinicDICOM.validUID("1../test"))
    XCTAssertFalse(ClinicDICOM.validUID("1.02.3"))
    let row = #"{"0020000E":{"Value":["1.2.3.4"]}}"#
    XCTAssertEqual(try ClinicDICOM.ids(Data("[\(row)]".utf8), tag: "0020000E"), ["1.2.3.4"])
    XCTAssertThrowsError(try ClinicDICOM.ids(Data("[\(row),\(row)]".utf8), tag: "0020000E"))
    let type = "multipart/related; type=\"application/dicom\"; boundary=\"TEST\""
    let part = Data("--TEST\r\nContent-Type: application/dicom\r\n\r\nhello\r\n--TEST--\r\n".utf8)
    XCTAssertEqual(try ClinicDICOM.unwrap(part, type), Data("hello".utf8))
    XCTAssertThrowsError(try ClinicDICOM.unwrap(Data(part.dropLast(4)), type))
  }
  func testMismatchedStudyAndInstance() throws {
    var data = Data(repeating: 0, count: 128) + Data("DICM".utf8)
    func uid(_ g: UInt8, _ e: UInt8, _ value: String) {
      var raw = Data(value.utf8)
      if !raw.count.isMultiple(of: 2) { raw.append(0) }
      data.append(contentsOf: [g, 0, e, 0, 85, 73, UInt8(raw.count), 0])
      data.append(raw)
    }
    uid(2, 3, "1.2.3.4.5")
    uid(2, 16, "1.2.840.10008.1.2.1")
    uid(8, 24, "1.2.3.4.5")
    uid(32, 13, "1.2.3")
    uid(32, 14, "1.2.3.4")
    try ClinicDICOM.verify(data, study: "1.2.3", series: "1.2.3.4", sop: "1.2.3.4.5")
    for (study, series, sop) in [
      ("1.2", "1.2.3.4", "1.2.3.4.5"), ("1.2.3", "1.2.4", "1.2.3.4.5"),
      ("1.2.3", "1.2.3.4", "1.2.3.4.6"),
    ] {
      XCTAssertThrowsError(try ClinicDICOM.verify(data, study: study, series: series, sop: sop))
    }
    XCTAssertThrowsError(
      try ClinicDICOM.verify(
        Data(data.dropLast()), study: "1.2.3", series: "1.2.3.4", sop: "1.2.3.4.5"))
  }
  @MainActor func testLocalViewerHandoff() async throws {
    guard let value = ProcessInfo.processInfo.environment["OH_SYNTHETIC_DICOM_PORT"],
      let port = UInt16(value)
    else { throw XCTSkip("Opt-in local synthetic PACS and signed viewer required") }
    let rpc = ClinicRPC(origin: URL(string: "http://127.0.0.1:\(port)")!, token: "synthetic")
    let client = ClinicDICOM(rpc: rpc, study: "1.2.3")
    let list = try await client.series()
    XCTAssertEqual(list, ["1.2.3.4"])
    let one = try await client.download("1.2.3.4", instance: "1.2.3.4.2")
    defer { try? FileManager.default.removeItem(at: one) }
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: one.path).count, 1)
    let existing = Set(
      NSRunningApplication.runningApplications(
        withBundleIdentifier: "us.myong.openhealth.imaging-viewer"
      ).map(\.processIdentifier))
    let app = try await ViewerHandoff.shared.open(client, series: "1.2.3.4")
    guard !existing.contains(app.processIdentifier) else {
      return XCTFail("Expected dedicated viewer")
    }
    let folder = try XCTUnwrap(ViewerHandoff.shared.folders[app.processIdentifier])
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 3)
    try await Task.sleep(for: .seconds(3))
    XCTAssertTrue(app.isFinishedLaunching && !app.isTerminated)
    XCTAssertEqual(app.bundleIdentifier, "us.myong.openhealth.imaging-viewer")
    app.terminate()
    for _ in 0..<50 {
      if !FileManager.default.fileExists(atPath: folder.path) { break }
      try await Task.sleep(for: .milliseconds(100))
    }
    XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
  }
}
