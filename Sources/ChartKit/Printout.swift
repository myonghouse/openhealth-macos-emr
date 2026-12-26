import AppKit
import CoreGraphics
import CoreText

public enum Printout {
  public enum RenderingError: Error {
    case oversizedInput
    case unrenderableText
    case cannotCreatePDF
  }

  /// Produces an A4 document. Limits are explicit errors, never silent truncation.
  public static func pdf(title: String, patient: String, lines: [String]) throws -> Data {
    let maximumCharacters = 1_000_000
    var count = 0
    for text in [title, patient] + lines {
      let size = text.utf16.count
      guard size <= maximumCharacters - count else { throw RenderingError.oversizedInput }
      count += size
      guard
        !text.unicodeScalars.contains(where: {
          CharacterSet.controlCharacters.contains($0) && $0 != "\n" && $0 != "\r" && $0 != "\t"
        })
      else { throw RenderingError.unrenderableText }
    }
    guard lines.count <= maximumCharacters - count else { throw RenderingError.oversizedInput }

    let paper = CGRect(x: 0, y: 0, width: 595.276, height: 841.89)
    let teal = NSColor(srgbRed: 0.02, green: 0.39, blue: 0.40, alpha: 1)
    func attributed(_ text: String, size: CGFloat, heading: Bool = false) -> NSAttributedString {
      let paragraph = NSMutableParagraphStyle()
      paragraph.lineBreakMode = .byWordWrapping
      paragraph.lineSpacing = 3
      return NSAttributedString(
        string: text,
        attributes: [
          .font: NSFont.systemFont(ofSize: size, weight: heading ? .semibold : .regular),
          .foregroundColor: heading ? teal : NSColor.black,
          .paragraphStyle: paragraph,
        ])
    }
    func frame(_ text: NSAttributedString, rect: CGRect, start: Int = 0) -> CTFrame {
      CTFramesetterCreateFrame(
        CTFramesetterCreateWithAttributedString(text),
        CFRange(location: start, length: 0),
        CGPath(rect: rect, transform: nil), nil)
    }
    func validate(_ frame: CTFrame) throws {
      for line in CTFrameGetLines(frame) as! [CTLine] {
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
          let length = CTRunGetGlyphCount(run)
          var glyphs = [CGGlyph](repeating: 0, count: length)
          CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
          if glyphs.contains(0) { throw RenderingError.unrenderableText }
        }
      }
    }
    let brand = attributed("OpenHealth EMR", size: 10, heading: true)
    let titleText = attributed(title, size: 18, heading: true)
    let patientText = attributed("Patient / 환자: \(patient)", size: 11)
    let headers = [
      frame(brand, rect: CGRect(x: 44, y: 780, width: 507, height: 20)),
      frame(titleText, rect: CGRect(x: 44, y: 725, width: 507, height: 52)),
      frame(patientText, rect: CGRect(x: 44, y: 681, width: 507, height: 40)),
    ]
    for (header, text) in zip(headers, [brand, titleText, patientText]) {
      guard CTFrameGetVisibleStringRange(header).length == text.length else {
        throw RenderingError.oversizedInput
      }
      try validate(header)
    }
    let body = attributed(lines.joined(separator: "\n"), size: 11)
    let bodyRect = CGRect(x: 44, y: 55, width: 507, height: 610)
    let bodySetter = CTFramesetterCreateWithAttributedString(body)
    let bodyPath = CGPath(rect: bodyRect, transform: nil)
    let output = NSMutableData()
    guard let consumer = CGDataConsumer(data: output) else { throw RenderingError.cannotCreatePDF }
    var mediaBox = paper
    guard let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
      throw RenderingError.cannotCreatePDF
    }
    var position = 0
    var page = 0
    repeat {
      page += 1
      guard page <= 1_000 else { throw RenderingError.oversizedInput }
      let content = CTFramesetterCreateFrame(
        bodySetter, CFRange(location: position, length: 0), bodyPath, nil)
      let visible = CTFrameGetVisibleStringRange(content)
      guard position == body.length || (visible.location == position && visible.length > 0) else {
        throw RenderingError.unrenderableText
      }
      try validate(content)
      context.beginPDFPage(nil)
      context.textMatrix = .identity
      for header in headers { CTFrameDraw(header, context) }
      context.setStrokeColor(teal.cgColor)
      context.setLineWidth(0.7)
      context.move(to: CGPoint(x: 44, y: 674))
      context.addLine(to: CGPoint(x: 551, y: 674))
      context.strokePath()
      CTFrameDraw(content, context)
      let footer = CTLineCreateWithAttributedString(
        attributed("OpenHealth EMR · Page \(page)", size: 9))
      context.textPosition = CGPoint(x: 44, y: 30)
      CTLineDraw(footer, context)
      context.endPDFPage()
      position += visible.length
    } while position < body.length
    context.closePDF()
    return output as Data
  }
}
