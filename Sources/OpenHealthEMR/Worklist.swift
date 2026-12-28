import FHIRBrowser
import ChartKit
import SwiftUI

struct WorkItem: Identifiable {
  let patient: Member
  var visit: Encounter? = nil
  var reminder: Entry? = nil
  var id: UUID { visit?.id ?? reminder?.id ?? patient.id }
  var date: Date { visit?.start ?? reminder?.date ?? .distantPast }
}
extension WorkItem {
  static func selection(in rows: [WorkItem], id: UUID?, scope: Desk) -> WorkItem? {
    if let id { return rows.first { $0.id == id } }
    if scope == .billing { return rows.max { ($0.visit?.due ?? 0) < ($1.visit?.due ?? 0) } }
    return rows.first
  }
}
struct WorkFilter: Equatable {
  var date = Date()
  var all = false
  var outstanding = true
  var stage: VisitStage?
  var flagged = false
  func rows(in book: Household, desk: Desk, query: String) -> [WorkItem] {
    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
    var results = [WorkItem]()
    let interval = Calendar.current.dateInterval(of: .day, for: date)
    for p in book.members
    where term.isEmpty
      || [p.name, p.birth, p.contact, p.mrn].contains(where: {
        $0.localizedCaseInsensitiveContains(term)
      })
    {
      switch desk {
      case .registry: results.append(WorkItem(patient: p))
      case .recalls:
        for item in p.active(.followUp) where all || item.date < (interval?.end ?? date) {
          results.append(WorkItem(patient: p, reminder: item))
        }
      default:
        for v in p.records.encounters {
          switch desk {
          case .queue:
            guard
              all || (v.start >= (interval?.start ?? date) && v.start < (interval?.end ?? date)),
              stage == nil || stage == v.stage
            else { continue }
          case .billing:
            guard [.examining, .completed].contains(v.stage), !outstanding || v.due > 0 else {
              continue
            }
          case .orders:
            guard
              v.orders.contains(where: {
                (!flagged || $0.flagged)
                  && (!outstanding || [.reported, .requested].contains($0.stage))
              })
            else { continue }
          default: continue
          }
          results.append(WorkItem(patient: p, visit: v))
        }
      }
    }
    if desk == .registry {
      return results.sorted {
        $0.patient.name.localizedStandardCompare($1.patient.name) == .orderedAscending
      }
    }
    let ascending = desk == .queue || desk == .recalls
    return results.sorted { ascending ? $0.date < $1.date : $0.date > $1.date }
  }
}
struct ClinicBoard: View {
  @State private var browsing = false
  @Bindable var s: EMRWorkspace
  @State private var visibility = NavigationSplitViewVisibility.all
  @State private var filters = [Desk: WorkFilter]()
  var scope: Desk { s.workspace }
  @State private var defaultFilter = WorkFilter()
  var filter: WorkFilter { filters[scope] ?? defaultFilter }
  func change(_ update: (inout WorkFilter) -> Void) {
    var f = filter
    update(&f)
    filters[scope] = f
    s.desk = scope
  }
  var body: some View {
    let rows = filter.rows(in: s.book, desk: scope, query: s.query)
    let selected = WorkItem.selection(in: rows, id: s.workID, scope: scope)
    GeometryReader { geometry in
      NavigationSplitView(columnVisibility: $visibility) {
        sidebar.navigationSplitViewColumnWidth(min: 170, ideal: 193, max: 235)
      } content: {
        worklist(rows, selected).navigationSplitViewColumnWidth(min: 236, ideal: 282, max: 355)
      } detail: {
        detail(selected)
          .navigationTitle(scope.label)
          .sheet(isPresented: $browsing) { FHIRBrowserView() }
          .toolbar {
            ToolbarItem {
              Button { browsing = true } label: {
                Label(t("Browse FHIR", "FHIR 조회"), systemImage: "server.rack")
              }.help(t("Browse FHIR", "FHIR 조회")).keyboardShortcut("b", modifiers: [.command, .shift])
            }
            ToolbarItemGroup(placement: .primaryAction) {
              if scope == .queue, let selected, s.desk != nil {
                Button {
                  s.sheet = .workflow(Workflow(selected.patient, .book))
                } label: {
                  Label(t("New visit", "예약·접수"), systemImage: "calendar.badge.plus")
                }.help(t("Book for ", "예약·접수 · ") + selected.patient.name)
              }
              Button {
                s.sheet = .member
              } label: {
                Label(t("Register patient", "환자 등록"), systemImage: "person.badge.plus")
              }.help(t("Register patient", "환자 등록"))
              if s.desk == nil, let p = s.chart {
                Button {
                  s.sheet = .exchange(p.id)
                } label: {
                  Label("FHIR", systemImage: "arrow.down.doc")
                }.help(t("Import FHIR", "FHIR 가져오기"))
                Menu {
                  Button(t("Record vitals", "활력징후 일괄 입력")) {
                    s.sheet = .workflow(Workflow(p, .vitals))
                  }
                  Divider()
                  ForEach(Kind.allCases, id: \.self) { k in
                    Button {
                      s.sheet = .edit(p.id, k, nil)
                    } label: {
                      Label(k.label, systemImage: k.icon)
                    }
                  }
                } label: {
                  Label(t("Add record", "기록 추가"), systemImage: "plus")
                }.help(t("Add record", "기록 추가"))
              }
              Button {
                if s.demo { s.sheet = .unlock } else { s.lock() }
              } label: {
                Label(
                  s.demo ? t("Open records", "진료 공간") : t("Lock", "잠금"),
                  systemImage: s.demo ? "lock.open" : "lock")
              }.help(s.demo ? t("Open encrypted records", "진료 공간 열기") : t("Lock", "잠금"))
            }
          }
      }.navigationSplitViewStyle(.balanced)
        .onChange(of: selected?.id, initial: true) { _, id in
          if s.workID == nil, let id { s.workID = id }
        }
        .onChange(of: geometry.size.width < 1120, initial: true) { _, narrow in
          visibility = narrow ? .doubleColumn : .all
        }
        .frame(width: geometry.size.width, height: geometry.size.height)
    }
  }
  var sidebar: some View {
    VStack(spacing: 0) {
      List(selection: Binding<Desk?>(get: { scope }, set: { if let desk = $0 { s.desk = desk } })) {
        Section(t("Workspace", "진료 업무")) {
          ForEach(Desk.allCases, id: \.self) { item in
            Label {
              Text(item.label)
            } icon: {
              Image(systemName: item.icon).foregroundStyle(.secondary)
            }.tag(item).padding(.vertical, 4)
          }
        }
      }.listStyle(.sidebar)
      VStack(alignment: .leading, spacing: 9) {
        Divider()
        Label(
          s.demo ? t("Demo clinic", "데모 클리닉") : t("Local records", "로컬 기록"),
          systemImage: s.demo ? "person.2" : "lock.shield"
        ).font(.headline)
        Text(
          s.demo
            ? t("Fictional records. Changes are temporary.", "가상 기록입니다. 변경 사항은 저장되지 않습니다.")
            : t("Locks after 5 minutes idle.", "5분간 사용하지 않으면 잠깁니다.")
        ).foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
        if s.demo {
          Button(t("Open records", "진료 공간 열기")) { s.sheet = .unlock }.frame(maxWidth: .infinity)
        }
      }.padding(14)
    }
  }
  @ViewBuilder func detail(_ selected: WorkItem?) -> some View {
    if s.desk == nil, let p = s.chart {
      VStack(spacing: 0) {
        if scope != .registry {
          HStack {
            Button {
              s.desk = scope
            } label: {
              Label(scope.label, systemImage: "chevron.left")
            }.buttonStyle(.link)
            Spacer()
          }.padding(.horizontal, 20).padding(.top, 10)
        }
        PatientChart(s: s, p: p).id(p.id)
      }
    } else if let selected {
      WorkDetail(s: s, item: selected, scope: scope).id(selected.id)
    } else {
      ContentUnavailableView {
        Label(t("Select a record", "기록을 선택하세요"), systemImage: "tray")
      } description: {
        Text(
          t(
            "Select a row or change your filters. A completed item may have left the list.",
            "목록에서 항목을 선택하거나 필터를 변경하세요. 완료된 항목은 목록에서 제외될 수 있습니다."))
      } actions: {
        Button(t("Patients", "환자 관리")) { s.desk = .registry }
        Button(t("Register patient", "환자 등록")) { s.sheet = .member }
      }
    }
  }
  func worklist(_ rows: [WorkItem], _ selected: WorkItem?) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          Text(scope.label).font(.title2.weight(.semibold))
          Spacer()
          Text("\(rows.count)").font(.body.monospacedDigit()).foregroundStyle(.secondary)
        }
        controls
      }.padding(13)
      Divider()
      List(
        rows,
        selection: Binding<UUID?>(
          get: { selected?.id },
          set: { id in
            guard let row = rows.first(where: { $0.id == id }) else { return }
            let query = s.query
            s.desk = scope
            s.query = query
            s.workID = row.id
          })
      ) { item in
        WorkRow(item: item, scope: scope).tag(item.id)
      }.listStyle(.inset)
        .overlay {
          if rows.isEmpty { Text(t("No matches", "일치 항목 없음")).foregroundStyle(.secondary) }
        }
        .searchable(
          text: $s.query, placement: .toolbar, prompt: t("Name, MRN or phone", "이름·환자번호·전화")
        )
        .onChange(of: s.query) { _, new in
          if !new.isEmpty && s.desk == nil {
            s.desk = scope
            s.query = new
          }
        }
      if scope == .billing {
        Divider()
        VStack(alignment: .leading, spacing: 6) {
          Text(t("Filtered totals", "조회 합계")).font(.caption).foregroundStyle(.secondary).frame(
            maxWidth: .infinity, alignment: .leading)
          HStack {
            Text(t("Charges", "진료비"))
            Spacer()
            Text(won(rows.reduce(0) { $0 + ($1.visit?.billed ?? 0) }))
          }
          HStack {
            Text(t("Paid", "수납"))
            Spacer()
            Text(won(rows.reduce(0) { $0 + ($1.visit?.paid ?? 0) }))
          }
          HStack {
            Text(t("Due", "미수금"))
            Spacer()
            Text(won(rows.reduce(0) { $0 + ($1.visit?.due ?? 0) }))
          }.fontWeight(.semibold)
        }.monospacedDigit().padding(14)
      }
    }
  }
  @ViewBuilder var controls: some View {
    switch scope {
    case .queue, .recalls:
      HStack(spacing: 5) {
        Button {
          change {
            $0.date = Date()
            $0.all = false
          }
        } label: {
          Image(systemName: "calendar")
        }.help(t("Today", "오늘"))
        DatePicker(
          "",
          selection: Binding(
            get: { filter.date },
            set: { new in
              change {
                $0.date = new
                $0.all = false
              }
            }), displayedComponents: .date
        ).labelsHidden().disabled(filter.all)
        Spacer()
        Toggle(
          t("All", "전체"),
          isOn: Binding(get: { filter.all }, set: { new in change { $0.all = new } })
        ).toggleStyle(.button)
      }
      if scope == .queue {
        Picker(
          t("Status", "상태"),
          selection: Binding(get: { filter.stage }, set: { new in change { $0.stage = new } })
        ) {
          Text(t("All statuses", "전체 상태")).tag(VisitStage?.none)
          ForEach(VisitStage.allCases, id: \.self) { Text($0.label).tag(Optional($0)) }
        }.labelsHidden()
      } else {
        Text(t("Open through selected day", "선택일까지 남은 일정")).font(.caption).foregroundStyle(
          .secondary)
      }
    case .orders, .billing:
      Picker(
        "",
        selection: Binding(
          get: { filter.outstanding }, set: { new in change { $0.outstanding = new } })
      ) {
        Text(scope == .billing ? t("Unpaid", "미수") : t("Pending", "미확인")).tag(true)
        Text(t("All", "전체")).tag(false)
      }.pickerStyle(.segmented).labelsHidden()
      if scope == .orders {
        Toggle(
          t("Flagged only", "주의 항목만"),
          isOn: Binding(get: { filter.flagged }, set: { new in change { $0.flagged = new } }))
      }
    case .registry: EmptyView()
    }
  }
}
struct WorkRow: View {
  let item: WorkItem, scope: Desk
  var body: some View {
    HStack(spacing: 9) {
      if scope == .registry { Avatar(p: item.patient, size: 32) }
      VStack(alignment: .leading, spacing: 4) {
        HStack {
          if scope == .queue { Text(hour(item.date)).monospacedDigit().font(.callout) }
          Text(item.patient.name).fontWeight(.semibold)
          Spacer()
          if let visit = item.visit {
            switch scope {
            case .billing: Text(won(visit.due)).monospacedDigit()
            case .orders:
              if visit.pendingOrders.contains(where: { $0.flagged }) {
                Image(systemName: "flag.fill")
              }
            case .queue:
              Circle().fill(visit.stage.color).frame(width: 6, height: 6)
              Text(visit.stage.label).font(.caption.weight(.medium))
            default: EmptyView()
            }
          }
        }
        HStack {
          Text(item.patient.mrn)
          Text(item.reminder?.title ?? item.visit?.reason ?? item.patient.birth).truncationMode(
            .tail)
        }.font(.callout).foregroundStyle(.secondary)
        if scope != .registry {
          Text(shortDate(item.date)).font(.caption).foregroundStyle(.secondary)
        }
      }.lineLimit(1)
    }.padding(.vertical, 5).contentShape(Rectangle())
  }
}
