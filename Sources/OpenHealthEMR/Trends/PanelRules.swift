import Foundation

enum PanelRules {
  static let units = [
    "", "kg", "kg/m2", "%", "kg", "kg", "kg", "L", "L", "L", "1", "kg", "kg", "kcal/day", "level",
    "score", "1",
  ]
  static let names = [
    "", "체중", "BMI", "체지방률", "체지방량", "골격근량", "제지방량", "총수분", "세포내수분", "세포외수분", "세포외수분비", "단백질",
    "무기질", "기초대사량", "내장지방 수준", "점수", "허리엉덩이비",
  ]
  static let template: [OHBodyValue] = (1...16).flatMap { m in
    (0...([4, 5].contains(m) ? 5 : 0)).map { r in
      var value = OHBodyValue()
      value.metric = .init(rawValue: m)!
      value.region = .init(rawValue: r)!
      value.unit = units[m]
      return value
    }
  }
  static func key(_ v: OHBodyValue) -> Int { v.metric.rawValue * 10 + v.region.rawValue }
  static func label(_ v: OHBodyValue) -> String {
    let r = v.region.rawValue
    let part =
      korean
      ? ["", "오른팔", "왼팔", "몸통", "오른다리", "왼다리"][r] : r == 0 ? "" : String(describing: v.region)
    return part + " " + (korean ? names[v.metric.rawValue] : String(describing: v.metric)) + " ("
      + v.unit + ")"
  }
  static func valid(_ values: [OHBodyValue]) -> Bool {
    guard !values.isEmpty, values.count <= template.count else { return false }
    var seen = Set<Int>()
    return values.allSatisfy { v in
      guard
        template.contains(where: {
          $0.metric == v.metric && $0.region == v.region && $0.unit == v.unit
        }),
        seen.insert(key(v)).inserted,
        v.decimalValue.range(of: #"^[0-9]+(\.[0-9]+)?$"#, options: .regularExpression) != nil,
        let n = Double(v.decimalValue), n.isFinite
      else { return false }
      return (v.metric != .fatPercent || n <= 100)
        && (v.metric != .extracellularWaterRatio || n <= 1)
    }
  }
  static func valid(_ panel: OHBodyPanel, patient: String) -> Bool {
    panel.patientID == patient && !panel.panelID.isEmpty && panel.version > 0 && panel.hasInput
      && valid(panel.input.values)
  }
}
