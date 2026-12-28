import ChartKit
import Charts
import SwiftUI

// Shared by summary tiles and the full measurement history. Missing values
// are never rendered as zero. Equal instants start a new line segment.
struct TrendChart: View {
  let readings: [Entry]
  let metric: Metric
  var compact = false

  typealias Point = TrendPlot<UUID>.Point
  static func points(_ readings: [Entry]) -> [Point] {
    var segment = 0
    var previous: Date?
    return readings.compactMap { reading in
      guard let value = reading.value, value.isFinite else {
        segment += 1
        return nil
      }
      if let previous, previous >= reading.date { segment += 1 }
      previous = reading.date
      return Point(id: reading.id, date: reading.date, value: value, segment: segment)
    }
  }
  var body: some View {
    TrendPlot(points: Self.points(readings), label: metric.label, compact: compact)
      .foregroundStyle(metric.color)
  }
}

struct TrendPlot<ID: Hashable>: View {
  struct Point: Identifiable {
    let id: ID
    let date: Date
    let value: Double
    let segment: Int
    var label: String = ""
  }
  let points: [Point]
  let label: String
  let compact: Bool
  var body: some View {
    Chart(points) { p in
      LineMark(x: .value("Date", p.date), y: .value(label, p.value),
               series: .value("Segment", p.segment))
      if !compact || p.id == points.last?.id {
        PointMark(x: .value("Date", p.date), y: .value(label, p.value))
          .accessibilityLabel(Text(p.label.isEmpty ? shortDate(p.date) : p.label))
      }
    }
    .chartXAxis(compact ? .hidden : .automatic)
    .chartYAxis(compact ? .hidden : .automatic)
    .chartYScale(domain: .automatic(includesZero: false))
  }
}
