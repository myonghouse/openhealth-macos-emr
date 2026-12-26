import PDFKit
import XCTest

@testable import ChartKit

final class PrintoutTests: XCTestCase {
  func testMultipageWrappingPreservesFinalLineAndRepeatedHeader() throws {
    let lines =
      (0..<160).map {
        "Synthetic row \($0): " + String(repeating: "English 한국어 합성 자료 wrapping text. ", count: 4)
      } + ["FINAL-SYNTHETIC-LINE 마지막 합성 줄"]
    let data = try Printout.pdf(
      title: "Synthetic report / 합성 보고서", patient: "SYNTHETIC-042", lines: lines)
    let document = try XCTUnwrap(PDFDocument(data: data))
    XCTAssertGreaterThan(document.pageCount, 2)
    XCTAssertLessThan(document.pageCount, 100)
    for index in 0..<document.pageCount {
      let page = try XCTUnwrap(document.page(at: index))
      let text = try XCTUnwrap(page.string)
      XCTAssertTrue(text.contains("SYNTHETIC-042"))
      XCTAssertTrue(text.contains("OpenHealth EMR"))
      XCTAssertTrue(text.contains("Page \(index + 1)"))
      XCTAssertEqual(page.bounds(for: .mediaBox).width, 595.276, accuracy: 0.01)
      XCTAssertEqual(page.bounds(for: .mediaBox).height, 841.89, accuracy: 0.01)
    }
    let last = try XCTUnwrap(document.page(at: document.pageCount - 1)?.string)
    XCTAssertTrue(last.contains("FINAL-SYNTHETIC-LINE"))
    XCTAssertTrue(last.contains("마지막 합성 줄"))
  }

  func testEmptyBodyStillHasOnePageAndHeader() throws {
    let document = try XCTUnwrap(
      PDFDocument(
        data: Printout.pdf(
          title: "Synthetic empty", patient: "SYNTHETIC-EMPTY", lines: [])))
    XCTAssertEqual(document.pageCount, 1)
    XCTAssertTrue(try XCTUnwrap(document.page(at: 0)?.string).contains("SYNTHETIC-EMPTY"))
  }

  func testOversizedHeadersAndInputFailRatherThanTruncate() {
    XCTAssertThrowsError(
      try Printout.pdf(
        title: String(repeating: "Long synthetic heading ", count: 100), patient: "Synthetic",
        lines: []))
    XCTAssertThrowsError(
      try Printout.pdf(
        title: "Synthetic", patient: String(repeating: "Patient ", count: 100), lines: []))
    XCTAssertThrowsError(
      try Printout.pdf(
        title: "Synthetic", patient: "Synthetic", lines: [String(repeating: "x", count: 1_000_001)])
    )
  }

  func testUnrenderableControlFails() {
    XCTAssertThrowsError(
      try Printout.pdf(
        title: "Synthetic", patient: "Synthetic", lines: ["invalid\u{0000}control"]))
  }
}
