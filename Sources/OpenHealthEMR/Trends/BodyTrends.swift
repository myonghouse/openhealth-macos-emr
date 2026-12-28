import Charts
import SwiftUI

struct PanelTargets {
  var weight = ""
  var weightChange = ""
  var fatChange = ""
  var muscleChange = ""
  init(_ source: OHBodyInput = OHBodyInput()) {
    weight = source.targetWeightKg
    weightChange = source.weightChangeKg
    fatChange = source.fatChangeKg
    muscleChange = source.muscleChangeKg
  }
  var valid: Bool {
    !weight.hasPrefix("-")
      && [weight, weightChange, fatChange, muscleChange].allSatisfy {
        $0.isEmpty
          || ($0.range(of: #"^-?[0-9]+(\.[0-9]+)?$"#, options: .regularExpression) != nil
            && Double($0)?.isFinite == true)
      }
  }
  func apply(to input: inout OHBodyInput) {
    if weight.isEmpty { input.clearTargetWeightKg() } else { input.targetWeightKg = weight }
    if weightChange.isEmpty {
      input.clearWeightChangeKg()
    } else {
      input.weightChangeKg = weightChange
    }
    if fatChange.isEmpty { input.clearFatChangeKg() } else { input.fatChangeKg = fatChange }
    if muscleChange.isEmpty {
      input.clearMuscleChangeKg()
    } else {
      input.muscleChangeKg = muscleChange
    }
  }
}
enum MeasurementTime {
  static func string(_ date: Date, zone: TimeZone = .current) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.timeZone = zone
    return formatter.string(from: date)
  }
}

struct BodyTrendPoint: Identifiable {
  let measuredAt: String
  let id: String
  let at: Date
  let value: Double
  let device: String
  let source: String
  static func points(_ panels: [OHBodyPanel], key: Int) -> [Self] {
    BodyHistorySnapshot(panels).series[key] ?? []
  }
  func delta(from old: Self) -> Double? {
    guard source == old.source, device == old.device, at > old.at else { return nil }
    return value - old.value
  }
}
struct BodyHistorySnapshot {
  let revision = UUID()
  let panels: [OHBodyPanel]
  let choices: [OHBodyValue]
  let series: [Int: [BodyTrendPoint]]
  init(_ panels: [OHBodyPanel]) {
    self.panels = panels
    let iso = ISO8601DateFormatter()
    let precise = ISO8601DateFormatter()
    precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let dated = panels.compactMap { p -> (Date, OHBodyPanel)? in
      guard !p.voided,
        let date = iso.date(from: p.input.measuredAt) ?? precise.date(from: p.input.measuredAt)
      else { return nil }
      return (date, p)
    }.sorted {
      $0.0 == $1.0 ? $0.1.panelID < $1.1.panelID : $0.0 < $1.0
    }
    var index = [Int: [BodyTrendPoint]]()
    for (date, p) in dated {
      for value in p.input.values {
        guard let n = Double(value.decimalValue), n.isFinite else { continue }
        index[PanelRules.key(value), default: []].append(
          BodyTrendPoint(
            measuredAt: p.input.measuredAt, id: p.panelID, at: date, value: n, device: p.input.deviceID, source: p.input.source))
      }
    }
    self.series = index
    self.choices = PanelRules.template.filter { index[PanelRules.key($0)] != nil }
  }
}
struct BodyTrends: View, Equatable {
  static func == (lhs: Self, rhs: Self) -> Bool { lhs.snapshot.revision == rhs.snapshot.revision }
  let snapshot: BodyHistorySnapshot
  nonisolated static func segments(_ rows: [BodyTrendPoint]) -> [Int] {
    var segment = 0
    return rows.indices.map { i in
      if i > 0 && rows[i].delta(from: rows[i - 1]) == nil { segment += 1 }
      return segment
    }
  }
  @State private var key = 10
  @State private var device: String?
  @State private var days = 0
  var body: some View {
    let choices = snapshot.choices
    if let first = choices.first {
      let selected = choices.first(where: { PanelRules.key($0) == key }) ?? first
      let all = snapshot.series[PanelRules.key(selected)] ?? []
      let devices = Set(all.map(\.device)).sorted()
      let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? Date()
      let currentDevice = device.flatMap { devices.contains($0) ? $0 : nil }
      let rows = all.filter {
        (currentDevice == nil || $0.device == currentDevice) && (days == 0 || $0.at >= cutoff)
      }
      Section(t("Trends", "측정 추세")) {
        Picker(
          t("Metric", "지표"),
          selection: Binding(
            get: { PanelRules.key(selected) },
            set: {
              key = $0
              device = nil
            })
        ) {
          ForEach(choices, id: \.self) { v in Text(PanelRules.label(v)).tag(PanelRules.key(v)) }
        }
        Picker(t("Device", "기기"), selection: Binding(get: { currentDevice }, set: { device = $0 }))
        {
          Text(t("All devices", "전체 기기")).tag(String?.none)
          ForEach(devices, id: \.self) { d in
            Text(d.isEmpty ? t("Unspecified", "기기 미지정") : d).tag(Optional(d))
          }
        }
        Picker(t("Period", "기간"), selection: $days) {
          Text(t("All", "전체")).tag(0)
          ForEach([30, 90, 365], id: \.self) { n in Text(String(n) + t(" days", "일")).tag(n) }
        }
        if rows.isEmpty {
          Text(t("No measurements", "측정값 없음"))
        } else {
          if let latest = rows.last {
            LabeledContent(t("Latest measurement", "최근 측정"), value: latest.measuredAt + " · " + latest.id)
          }
          let runs = Self.segments(rows)
          TrendPlot(points: rows.enumerated().map { i, row in
            TrendPlot<String>.Point(id: row.id, date: row.at, value: row.value,
              segment: runs[i], label: row.measuredAt + " · " + row.id)
          }, label: selected.unit, compact: false)
          .frame(height: 145)
          if rows.count > 1, let delta = rows[rows.count - 1].delta(from: rows[rows.count - 2]) {
            LabeledContent(
              t("Change", "전회 대비"),
              value: delta.formatted(
                .number.sign(strategy: .always()).precision(.fractionLength(0...3))) + " "
                + (selected.metric == .fatPercent ? "%p" : selected.unit))
          }
        }
      }
    }
  }
}
