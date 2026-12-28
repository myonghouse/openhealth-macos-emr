import SwiftUI

struct ReportFindings: View {
  @Binding var items: [OHFinding]
  let frames: [OHFrame]
  static func valid(_ items: [OHFinding]) -> Bool {
    !items.isEmpty
      && items.allSatisfy { f in
        !f.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
          && ((f.size.isEmpty && f.unit.isEmpty)
            || (["mm", "cm", "mm2", "cm2", "mm3", "cm3", "mL"].contains(f.unit)
              && f.size.range(of: #"^[0-9]+(\.[0-9]+)?$"#, options: .regularExpression) != nil
              && (Double(f.size) ?? 0) > 0 && Double(f.size)?.isFinite == true))
      }
  }
  var body: some View {
    ForEach(items.indices, id: \.self) { i in
      TextField(
        i == 0 ? t("Findings", "소견") : t("Finding", "소견") + " \(i+1)", text: $items[i].text,
        axis: .vertical)
      DisclosureGroup(t("Location, size and evidence", "위치·크기·근거 영상")) {
        TextField(t("Location", "부위"), text: $items[i].location)
        TextField(t("Side", "좌우"), text: $items[i].side)
        TextField(t("Size", "크기"), text: $items[i].size)
        Picker(t("Unit", "단위"), selection: $items[i].unit) {
          ForEach(["", "mm", "cm", "mm2", "cm2", "mm3", "cm3", "mL"], id: \.self) { u in
            Text(u.isEmpty ? "—" : u).tag(u)
          }
        }
        ForEach(items[i].frames, id: \.self) { f in
          HStack {
            Text("\(f.sopUid) #\(f.frameNumber)")
            if items[i].annotationID.isEmpty {
              Button(t("Unlink", "연결 해제")) { items[i].frames.removeAll { $0 == f } }
            }
          }
        }
        if items[i].annotationID.isEmpty {
          ForEach(frames.filter { !items[i].frames.contains($0) && $0.frameNumber > 0 }, id: \.self)
          { f in
            Button(t("Link frame", "근거 연결") + " · \(f.sopUid) #\(f.frameNumber)") {
              items[i].frames.append(f)
            }
          }
        }
      }
      if items.count > 1 {
        Button(t("Remove finding", "소견 삭제"), role: .destructive) { items.remove(at: i) }
      }
    }
    Button(t("Add finding", "소견 추가")) { items.append(OHFinding()) }
  }
}
