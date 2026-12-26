import ChartKit
import Foundation

extension Household {
  mutating func recordVitals(_ readings: [Metric: String], for id: UUID, at date: Date = Date())
    throws
  {
    var copy = self
    var saved = false
    for metric in Metric.allCases {
      let value = (readings[metric] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      if value.isEmpty { continue }
      guard let n = Double(value), n.isFinite else { throw Issue.invalid }
      try copy.save(
        Entry(.measurement, metric.label, date: date, metric: metric, value: n), for: id)
      saved = true
    }
    guard saved else { throw ClinicalError.required }
    self = copy
  }
}
