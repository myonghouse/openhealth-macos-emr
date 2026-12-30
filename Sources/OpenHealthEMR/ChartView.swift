import ChartKit
import Charts
import SwiftUI

extension View {
  func card(_ pad: CGFloat = 14) -> some View {
    GroupBox {
      self.frame(maxWidth: .infinity, alignment: .leading).padding(max(0, pad - 8))
    }
  }
  @ViewBuilder func primaryActionStyle() -> some View {
    #if compiler(>=6.2)
      if #available(macOS 26, *) {
        self.buttonStyle(.glassProminent).tint(ink)
      } else {
        self.buttonStyle(.borderedProminent).tint(ink)
      }
    #else
      self.buttonStyle(.borderedProminent).tint(ink)
    #endif
  }
}
struct PatientChart: View {
  @Bindable var s: EMRWorkspace
  let p: Member
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 12) {
        PatientBanner(p: p)
        Button {
          s.sheet = .profile(p.id)
        } label: {
          Label(t("Edit patient", "환자 정보 수정"), systemImage: "pencil")
        }.labelStyle(.iconOnly)
        Button(t("New visit", "예약·접수")) { s.sheet = .workflow(Workflow(p, .book)) }
          .primaryActionStyle()
      }
      Picker(t("Chart section", "차트 메뉴"), selection: $s.tab) {
        ForEach(SectionID.allCases, id: \.self) { tab in Text(tab.name).tag(tab) }
      }.labelsHidden().pickerStyle(.segmented)
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          switch s.tab {
          case .visits: EncounterList(s: s, p: p)
          case .overview: Overview(s: s, p: p)
          case .timeline: Timeline(s: s, p: p)
          case .care: Care(s: s, p: p)
          case .trends: Trends(s: s, p: p)
          case .imaging: Imaging(s: s, p: p)
          }
        }.padding(.bottom, 24)
      }
    }.padding(.horizontal, 18).padding(.top, 16)
      .toolbar {
        ToolbarItem {
          Button {
            s.integratedEMR.clear()
            s.sheet = .integratedEMR(p.id)
          } label: {
            Label(t("EMR server", "EMR 서버"), systemImage: "server.rack")
          }
          .disabled(s.demo || s.locked)
          .help(t("Explicit non-FHIR server workflow", "명시적 비 FHIR 서버 작업"))
        }
      }
  }
}
struct Heading: View {
  let title: String
  var button: String?
  var action: (() -> Void)?
  init(_ title: String, _ button: String? = nil, action: (() -> Void)? = nil) {
    self.title = title
    self.button = button
    self.action = action
  }
  var body: some View {
    HStack {
      Text(title).font(.system(size: 17, weight: .semibold, design: .rounded))
      Spacer()
      if let button, let action {
        Button(button, action: action).buttonStyle(.link).font(.callout.weight(.medium))
      }
    }
  }
}
struct RecordRow: View {
  let row: Entry
  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: row.kind.icon).font(.system(size: 16, weight: .medium)).foregroundStyle(
        row.kind.color
      ).frame(width: 36, height: 36).background(
        row.kind.color.opacity(0.1), in: RoundedRectangle(cornerRadius: 11))
      VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 5) {
          Text(row.title).fontWeight(.medium).lineLimit(1)
          if row.source != nil { Text("FHIR").font(.caption2.bold()).foregroundStyle(ink) }
          if row.closed { Text(t("Closed", "종료")).font(.caption).foregroundStyle(.secondary) }
        }
        Text(
          (row.kind == .followUp && !row.closed ? t("Open · ", "예정 · ") : "")
            + (row.note.isEmpty
              ? row.kind.label : String(row.note.prefix(120).prefix { !$0.isNewline }))
        ).foregroundStyle(.secondary).font(.callout).lineLimit(1)
      }
      Spacer(minLength: 4)
      VStack(alignment: .trailing, spacing: 4) {
        if let m = row.metric {
          Text(num(row.value) + " " + m.unit).monospacedDigit().fontWeight(.medium)
        }
        Text(shortDate(row.date)).foregroundStyle(.secondary).font(.callout)
      }.fixedSize()
      Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
    }.padding(.vertical, 5).contentShape(Rectangle())
  }
}
struct Rows: View {
  let s: EMRWorkspace
  let p: Member
  let rows: [Entry]
  var body: some View {
    if rows.isEmpty {
      Text(t("No records here yet.", "아직 기록이 없습니다.")).foregroundStyle(.secondary).padding(
        .vertical, 14)
    }
    ForEach(rows) { row in
      if row.id != rows.first?.id { Divider() }
      Button {
        s.sheet = .detail(p.id, row)
      } label: {
        RecordRow(row: row)
      }.buttonStyle(.plain)
    }
  }
}
struct MetricTile: View {
  let metric: Metric
  let readings: [Entry]
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Label(metric.label, systemImage: metric.icon).foregroundStyle(metric.color).font(
          .body.weight(.semibold))
        Spacer()
        Image(systemName: "arrow.up.right").foregroundStyle(.tertiary)
      }
      HStack(alignment: .firstTextBaseline, spacing: 5) {
        Text(num(readings.last?.value)).font(.system(size: 29, weight: .bold, design: .rounded))
          .monospacedDigit()
        Text(metric.unit).foregroundStyle(.secondary).font(.callout)
      }
      if let last = readings.last {
        TrendChart(readings: Array(readings.suffix(12)), metric: metric, compact: true)
          .frame(height: 42).padding(.horizontal, 4)
        Text(shortDate(last.date)).font(.caption).foregroundStyle(.secondary)
      } else {
        Text(t("Add a reading", "측정값 추가")).foregroundStyle(.secondary).frame(height: 65)
      }
    }.card().accessibilityElement(children: .combine)
  }
}
struct Overview: View {
  let s: EMRWorkspace
  let p: Member
  var body: some View {
    let readings = Dictionary(grouping: p.active(.measurement), by: { $0.metric })
    let metrics =
      Metric.allCases.filter { readings[$0] != nil }
      + Metric.allCases.filter { readings[$0] == nil }
    HStack(spacing: 14) {
      ForEach(metrics.prefix(3), id: \.self) { m in
        Button {
          s.metric = m
          s.tab = .trends
        } label: {
          MetricTile(metric: m, readings: (readings[m] ?? []).reversed())
        }.buttonStyle(.plain)
      }
    }
    ViewThatFits(in: .horizontal) {
      overviewSections(horizontal: true)
      overviewSections(horizontal: false)
    }
  }
  func overviewSections(horizontal: Bool) -> some View {
    let layout =
      horizontal
      ? AnyLayout(HStackLayout(alignment: .top, spacing: 16))
      : AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
    return layout {
      VStack(alignment: .leading, spacing: 12) {
        Heading(t("Recent activity", "최근 기록"), t("All records", "전체 보기")) { s.tab = .timeline }
        Rows(
          s: s, p: p,
          rows: Array(
            p.entries.filter {
              !$0.closed && [.visit, .report, .imaging, .problem].contains($0.kind)
            }.prefix(6)))
      }.card().frame(minWidth: horizontal ? 320 : 0, maxWidth: .infinity)
      VStack(alignment: .leading, spacing: 16) {
        VStack(alignment: .leading, spacing: 12) {
          Heading(t("Up next", "다가오는 일정"), t("Care plan", "관리 계획")) { s.tab = .care }
          ForEach(p.active(.followUp).reversed().prefix(3)) { e in
            Button {
              s.sheet = .detail(p.id, e)
            } label: {
              HStack(spacing: 12) {
                VStack(spacing: 0) {
                  Text(e.date.formatted(.dateTime.month(.abbreviated).locale(displayLocale))).font(
                    .caption.bold())
                  Text(e.date.formatted(.dateTime.day().locale(displayLocale))).font(.title2.bold())
                }
                .foregroundStyle(e.date < Date() ? Color.orange : ink).frame(width: 46, height: 49)
                .background(ink.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 5) {
                  Text(e.title).fontWeight(.medium).lineLimit(1)
                  Text(e.date.formatted(.relative(presentation: .named).locale(displayLocale)))
                    .foregroundStyle(.secondary).font(.callout)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
              }.contentShape(Rectangle())
            }.buttonStyle(.plain)
          }
          if p.active(.followUp).isEmpty {
            Text(t("No open follow-ups", "예정된 일정 없음")).foregroundStyle(.secondary)
          }
        }.card()
        VStack(alignment: .leading, spacing: 11) {
          Heading(t("Medications", "복약 목록"), t("Manage", "관리")) { s.tab = .care }
          ForEach(p.active(.medication).prefix(4)) { e in
            Button {
              s.sheet = .detail(p.id, e)
            } label: {
              HStack {
                Image(systemName: "pills.fill").foregroundStyle(.indigo).frame(width: 28)
                VStack(alignment: .leading, spacing: 4) {
                  Text(e.title).fontWeight(.medium).lineLimit(1)
                  Text(e.note).foregroundStyle(.secondary).lineLimit(1).font(.callout)
                }
                Spacer()
              }.padding(.vertical, 3).contentShape(Rectangle())
            }.buttonStyle(.plain)
          }
          if p.active(.medication).isEmpty {
            Text(t("No medications recorded", "복약 기록 없음")).foregroundStyle(.secondary)
          }
        }.card()
      }.frame(minWidth: horizontal ? 265 : 0, maxWidth: horizontal ? 330 : .infinity)
    }
  }
}
struct Timeline: View {
  let s: EMRWorkspace
  let p: Member
  @State private var index: TimelineIndex?
  @State private var results: TimelineIndex.Results?
  @State private var offset = 0
  @State private var q = ""
  @State private var filter: Kind?
  private struct Search: Equatable {
    let revision: UUID?
    let text: String
    let kind: Kind?
  }
  var body: some View {
    let window = results?.window(at: offset)
    let search = Search(revision: index?.revision, text: q, kind: filter)
    VStack(alignment: .leading, spacing: 13) {
      HStack {
        Heading(t("All records", "전체 기록") + "  ·  \(window?.count ?? 0)")
        TextField(t("Search notes", "기록 검색"), text: $q).textFieldStyle(.roundedBorder).frame(
          width: 200)
        Picker(t("Record type", "기록 유형"), selection: $filter) {
          Text(t("All types", "모든 유형")).tag(Kind?.none)
          ForEach(Kind.allCases, id: \.self) { Text($0.label).tag(Optional($0)) }
        }.labelsHidden().frame(width: 145)
      }
      if let window {
        if window.count > TimelineIndex.Window.limit {
          HStack {
            Button(t("Previous records", "이전 기록")) {
              offset = window.offset - TimelineIndex.Window.limit
            }.disabled(window.offset == 0)
            Text("\(window.offset + 1)–\(min(window.offset + TimelineIndex.Window.limit, window.count)) / \(window.count)")
            Button(t("Next records", "다음 기록")) {
              offset = window.offset + TimelineIndex.Window.limit
            }.disabled(window.offset + TimelineIndex.Window.limit >= window.count)
          }
        }
        LazyVStack(alignment: .leading, spacing: 8) {
          if !window.upcoming.isEmpty {
            Text(t("Upcoming", "예정")).font(.headline).foregroundStyle(ink)
            Rows(s: s, p: p, rows: window.upcoming)
            if !window.past.isEmpty {
              Divider()
              Text(t("History", "지난 기록")).font(.headline)
            }
          }
          if !window.past.isEmpty || window.count == 0 {
            Rows(s: s, p: p, rows: window.past)
          }
        }
      } else {
        ProgressView()
      }
    }.card()
    .task(id: p.history) {
      index = nil
      results = nil
      let fresh = await TimelineIndex.build(p)
      if !Task.isCancelled { index = fresh }
    }
    .task(id: search) {
      guard let index else { return }
      results = nil
      do {
        if !search.text.isEmpty { try await Task.sleep(for: .milliseconds(120)) }
        let rows = try await index.search(search.text, kind: search.kind)
        try Task.checkCancellation()
        offset = 0
        results = rows
      } catch is CancellationError { return } catch { return }
    }
  }
}
struct Care: View {
  let s: EMRWorkspace
  let p: Member
  var body: some View {
    ForEach([Kind.allergy, .medication, .problem, .followUp], id: \.self) { kind in
      VStack(alignment: .leading, spacing: 10) {
        Heading(kind.label, t("Add", "추가")) { s.sheet = .edit(p.id, kind, nil) }
        Rows(
          s: s, p: p, rows: kind == .followUp ? Array(p.active(kind).reversed()) : p.active(kind))
      }.card()
    }
  }
}
struct Trends: View {
  @State private var range = 0
  @Bindable var s: EMRWorkspace
  let p: Member
  var body: some View {
    let cutoff = range == 0 ? Date.distantPast : days(-range)
    let rows = p.readings(s.metric).filter { $0.date >= cutoff }
    VStack(alignment: .leading, spacing: 18) {
      HStack {
        Picker(t("Measurement", "측정"), selection: $s.metric) {
          ForEach(Metric.allCases, id: \.self) { Text($0.label).tag($0) }
        }.labelsHidden().frame(width: 180)
        Spacer()
        Picker(t("Period", "기간"), selection: $range) {
          Text(t("30 days", "30일")).tag(30)
          Text(t("90 days", "90일")).tag(90)
          Text(t("All", "전체")).tag(0)
        }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 230)
        Button(t("Add reading", "측정값 추가")) { s.sheet = .edit(p.id, .measurement, nil) }
      }
      if let last = rows.last {
        HStack(alignment: .firstTextBaseline) {
          Text(num(last.value) + " " + s.metric.unit).font(.largeTitle.bold())
          Text(shortDate(last.date)).foregroundStyle(.secondary)
        }
        TrendChart(readings: rows, metric: s.metric)
          .chartXScale(range: .plotDimension(padding: 14)).chartYAxisLabel(
          s.metric.unit, position: .trailing, alignment: .center, spacing: 8
        ).chartYScale(domain: .automatic(includesZero: false)).foregroundStyle(s.metric.color)
          .frame(height: 205)
      }
    }.card()
    LazyVStack(alignment: .leading, spacing: 9) {
      Heading(t("Readings", "측정 이력"))
      Rows(s: s, p: p, rows: rows.reversed())
    }.card()
  }
}
struct Imaging: View {
  let s: EMRWorkspace
  let p: Member
  var body: some View {
    let installed =
      NSWorkspace.shared.urlForApplication(
        withBundleIdentifier: "us.myong.openhealth.imaging-viewer") != nil
    HStack(spacing: 20) {
      Image(systemName: "square.stack.3d.up.fill").font(.system(size: 38)).foregroundStyle(.blue)
      VStack(alignment: .leading, spacing: 8) {
        Heading("OpenHealth Imaging")
        Text(
          t(
            "Open the viewer, then choose your local DICOM study. Verify the patient there. No chart data is sent.",
            "뷰어에서 로컬 DICOM을 선택하고 환자를 확인하세요. 차트 정보는 전송하지 않습니다.")
        ).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        if !installed {
          Link(
            t("Get the viewer", "뷰어 다운로드"),
            destination: URL(
              string: "https://github.com/openhealth-fhir/openhealth-swift-imaging-viewer/releases")!)
        }
      }
      if installed {
        Button(t("Launch viewer", "뷰어 실행")) { s.viewer() }.controlSize(.large).primaryActionStyle()
      }
    }.card(24)
    VStack(alignment: .leading, spacing: 12) {
      Heading(t("Imaging studies", "영상 검사"), t("Record study", "검사 추가")) {
        s.sheet = .edit(p.id, .imaging, nil)
      }
      Text(
        t(
          "Select a record to review its notes. In Imaging, use ⌘O to choose a DICOM file or folder.",
          "기록을 선택해 메모를 확인하세요. 뷰어에서 ⌘O로 DICOM 파일이나 폴더를 여세요.")
      ).foregroundStyle(.secondary)
      Rows(s: s, p: p, rows: p.active(.imaging))
    }.card()

  }
}
