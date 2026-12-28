import SwiftUI

struct EvidencePreview {
  let row: OHFramePreview
  let image: CGImage

  static func query(patient: String, study: String, frame: OHFrame) throws -> OHFramePreviewQuery {
    guard !patient.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      ClinicDICOM.validUID(study), ClinicDICOM.validUID(frame.seriesUid),
      ClinicDICOM.validUID(frame.sopUid), frame.frameNumber > 0 else { throw ClinicRPC.Failure.invalid }
    var query = OHFramePreviewQuery()
    query.patientID = patient
    query.studyUid = study
    query.frame = frame
    return query
  }

  init(_ r: OHFramePreview, for q: OHFramePreviewQuery) throws {
    func filled(_ s: String) -> Bool { !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    let w = Int(r.width), h = Int(r.height)
    guard r.hasIdentity, r.identity == q, q.frame.frameNumber > 0, q.frame.frameNumber <= r.frameCount,
      filled(r.gridFingerprint), (1...1024).contains(w), (1...1024).contains(h),
      r.gray8.count == w * h, r.points.count <= 256 else { throw ClinicRPC.Failure.invalid }
    var ids = Set<String>()
    for point in r.points {
      let a = point.annotation
      guard a.patientID == q.patientID, filled(a.annotationID), ids.insert(a.annotationID).inserted,
        a.version > 0, a.input.studyUid == q.studyUid, a.input.frame == q.frame,
        a.input.gridFingerprint == r.gridFingerprint, filled(a.input.label),
        point.hasX, point.hasY, point.x < r.width, point.y < r.height
      else { throw ClinicRPC.Failure.invalid }
    }
    guard let provider = CGDataProvider(data: r.gray8 as CFData),
      let gray = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8,
        bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [],
        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    else { throw ClinicRPC.Failure.invalid }
    row = r
    image = gray
  }
}

struct EvidencePreviewView: View {
  let preview: EvidencePreview
  let close: () -> Void

  var body: some View {
    let row = preview.row
    let frame = row.identity.frame
    VStack(alignment: .leading) {
      Text(t("Reference preview", "참고용 미리보기") + " · \(frame.sopUid) #\(frame.frameNumber)/\(row.frameCount)")
      Image(decorative: preview.image, scale: 1)
        .resizable().interpolation(.none).scaledToFit()
        .overlay {
          GeometryReader { size in
            ForEach(row.points.indices, id: \.self) { i in
              let p = row.points[i]
              Text(String(i + 1)).font(.caption2).foregroundStyle(.white).padding(3)
                .background(.black, in: Circle()).overlay(Circle().stroke(.white))
                .position(x: (CGFloat(p.x) + 0.5) * size.size.width / CGFloat(row.width),
                          y: (CGFloat(p.y) + 0.5) * size.size.height / CGFloat(row.height))
                .accessibilityHidden(true)
            }
          }
        }
        .frame(maxWidth: CGFloat(row.width))
      ForEach(row.points.indices, id: \.self) { i in
        let p = row.points[i]
        Text("\(i + 1) · \(p.annotation.input.label) · (\(p.x), \(p.y))")
      }
      Button(t("Close preview", "미리보기 닫기"), action: close)
    }
  }
}
