import ChartKit
import Foundation

// Rebuild only when the member's underlying revision history changes.
// The sorted input is newest first. Upcoming items are shown nearest first.
struct TimelineIndex: Sendable {
  let entries: [Entry]
  let revision = UUID()

  static func build(_ member: Member) async -> Self {
    Self(entries: member.entries)
  }

  struct Window: Sendable {
    let count: Int
    let offset: Int
    let upcoming: [Entry]
    let past: [Entry]
    static let limit = 100
  }
  struct Results: Sendable {
    let upcoming: [Entry]
    let past: [Entry]

    func window(at requested: Int) -> Window {
      let count = upcoming.count + past.count
      let limit = Window.limit
      let start = min(max(0, requested), max(0, count - 1) / limit * limit)
      let end = min(count, start + limit)
      let future = upcoming[min(start, upcoming.count)..<min(end, upcoming.count)]
      let prior = past[max(0, start - upcoming.count)..<max(0, end - upcoming.count)]
      return Window(count: count, offset: start, upcoming: Array(future), past: Array(prior))
    }
  }

  func search(_ text: String, kind: Kind?, now: Date = Date()) async throws -> Results {
    let term = text.trimmingCharacters(in: .whitespacesAndNewlines)
    var upcoming = [Entry]()
    var past = [Entry]()
    for (i, entry) in entries.enumerated() {
      if i.isMultiple(of: 128) { try Task.checkCancellation() }
      guard kind == nil || entry.kind == kind, term.isEmpty || entry.matches(term) else { continue }
      if entry.date > now { upcoming.append(entry) } else { past.append(entry) }
    }
    return Results(upcoming: upcoming.reversed(), past: past)
  }
}
