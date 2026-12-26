import AppKit
import ChartKit
import Combine
import SwiftUI

@main @MainActor struct FamilyApp: App {
  @State private var state = FamilyWorkspace()
  @NSApplicationDelegateAdaptor(Delegate.self) private var delegate
  var body: some Scene {
    Window("OpenHealth Family", id: "chart") {
      Root(s: state).frame(minWidth: 1050, minHeight: 690)
        .tint(ink).environment(\.locale, displayLocale)
        #if DEBUG
          .preferredColorScheme(
            CommandLine.arguments.contains("--screens")
              ? (CommandLine.arguments.contains("--dark") ? .dark : .light) : nil)
        #endif
        .task {
          #if DEBUG
            if CommandLine.arguments.contains("--screens") { await screenshots(state) }
          #endif
        }
    }.defaultSize(width: 1330, height: 854)
      .commands {
        CommandGroup(replacing: .newItem) {
          Button(t("Add member", "가족 추가")) { state.sheet = .member }.keyboardShortcut(
            "n", modifiers: [.command, .shift]
          ).disabled(state.locked || state.sheet != nil)
          Button(t("New visit", "진료 기록")) {
            if let id = state.selected { state.sheet = .edit(id, .visit, nil) }
          }.keyboardShortcut("n").disabled(state.chart == nil || state.sheet != nil)
          Button(t("Lock chart", "잠그기")) { state.lock() }.keyboardShortcut("l").disabled(
            state.demo || state.locked || state.sheet != nil)
        }
      }
  }
}
final class Delegate: NSObject, NSApplicationDelegate {
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
  func applicationShouldSaveApplicationState(_ app: NSApplication) -> Bool { false }
  func applicationShouldRestoreApplicationState(_ app: NSApplication) -> Bool { false }
}
struct Root: View {
  @Bindable var s: FamilyWorkspace
  @Environment(\.scenePhase) var phase
  @State private var monitor: Any?
  private let clock = Timer.publish(every: 10, on: .main, in: .common).autoconnect()
  var body: some View {
    VStack(spacing: 0) {
      if s.locked {
        Unlock(s: s).id(s.session)
      } else {
        NavigationSplitView {
          Sidebar(s: s).navigationSplitViewColumnWidth(min: 216, ideal: 238, max: 300)
        } detail: {
          Group {
            if let p = s.chart {
              PatientChart(s: s, p: p).id(p.id)
            } else {
              VStack(spacing: 18) {
                ContentUnavailableView(
                  t("Your family", "우리 가족"), systemImage: "person.2",
                  description: Text(
                    t("Create a separate chart for each person.", "가족마다 별도의 차트를 만드세요."))
                ).fixedSize()
                Button(t("Add member", "가족 추가")) { s.sheet = .member }.buttonStyle(
                  .borderedProminent)
              }
            }
          }
          .navigationTitle(t("Family records", "가족 건강 기록"))
          .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
              if let id = s.chart?.id {
                Button {
                  s.sheet = .exchange(id)
                } label: {
                  Label("FHIR", systemImage: "arrow.down.doc")
                }.accessibilityLabel(t("Import from FHIR", "FHIR 가져오기")).help(
                  t("Import from FHIR", "FHIR 가져오기"))
                Menu {
                  ForEach(Kind.allCases, id: \.self) { k in
                    Button {
                      s.sheet = .edit(id, k, nil)
                    } label: {
                      Label(k.label, systemImage: k.icon)
                    }
                  }
                } label: {
                  Label(t("Add record", "기록 추가"), systemImage: "plus")
                }.labelStyle(.titleAndIcon).help(t("Add record", "기록 추가"))
              }
              if !s.demo {
                Button {
                  s.lock()
                } label: {
                  Label(t("Lock", "잠그기"), systemImage: "lock")
                }.help(t("Lock chart", "차트 잠금"))
              }
            }
          }
        }
      }
    }
    .sheet(item: $s.sheet) { sheet in
      switch sheet {
      case .unlock: Unlock(s: s)
      case .member: MemberForm(s: s)
      case .profile(let id): if let p = s.book[id] { MemberForm(s: s, prior: p) }
      case .edit(let id, let k, let old):
        if let p = s.book[id] { Editor(s: s, p: p, k: k, prior: old) }
      case .detail(let id, let entry): if let p = s.book[id] { Detail(s: s, p: p, e: entry) }
      case .exchange(let id): if let p = s.book[id] { Exchange(s: s, p: p) }
      }
    }
    .alert(
      "OpenHealth",
      isPresented: Binding(get: { s.banner != nil }, set: { if !$0 { s.banner = nil } })
    ) {
      Button("OK") { s.banner = nil }
    } message: {
      Text(s.banner ?? "")
    }
    .onAppear {
      if monitor == nil {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [
          .keyDown, .leftMouseDown, .scrollWheel,
        ]) { e in
          s.lastAction = Date()
          return e
        }
      }
    }
    .onDisappear {
      if let monitor {
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
      }
    }
    .onReceive(clock) { now in s.checkIdle(at: now) }
    .onReceive(
      NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidSleepNotification)
    ) { _ in s.lock() }
    .onReceive(
      NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)
    ) { _ in s.lock() }
    .onReceive(
      NSWorkspace.shared.notificationCenter.publisher(
        for: NSWorkspace.sessionDidResignActiveNotification)
    ) { _ in s.lock() }
    .onChange(of: phase) { _, phase in if phase == .background { s.lock() } }
  }
}
struct Avatar: View {
  let p: Member
  var size: CGFloat = 34
  var body: some View {
    let color = palette[max(0, p.tint) % palette.count]
    let parts = p.name.split(separator: " ")
    let name =
      parts.count > 1
      ? parts.prefix(2).map { String($0.prefix(1)) }.joined() : String(p.name.suffix(2))
    Text(name.uppercased()).font(.system(size: size * 0.38, weight: .semibold, design: .rounded))
      .foregroundStyle(.white)
      .frame(width: size, height: size).background(color.gradient, in: Circle())
      .accessibilityHidden(true)
  }
}
struct Sidebar: View {
  @Bindable var s: FamilyWorkspace
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 9) {
        Image(systemName: "cross.case.fill").font(.title).foregroundStyle(ink)
        Text("OpenHealth").font(.system(size: 19, weight: .bold, design: .rounded))
      }.padding(.top, 22)
      VStack(alignment: .leading, spacing: 9) {
        Label(
          s.demo ? t("Sample family", "샘플 가족") : t("Private family", "개인 기록"),
          systemImage: s.demo ? "person.2.fill" : "lock.shield.fill"
        ).font(.headline).foregroundStyle(s.demo ? Color.orange : ink)
        Text(
          s.demo
            ? t(
              "Fictional records. Changes disappear when you leave.",
              "가상 기록입니다. 종료하거나 전환하면 변경 사항이 사라집니다.")
            : t(
              "Encrypted on this Mac. Locks after 5 minutes of inactivity.",
              "이 Mac에 암호화해 저장합니다. 5분간 사용하지 않으면 잠깁니다.")
        ).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        Button {
          if s.demo { s.sheet = .unlock } else { s.lock() }
        } label: {
          Label(
            s.demo ? t("Personal workspace", "개인 공간") : t("Lock records", "기록 잠금"),
            systemImage: s.demo ? "lock.open" : "lock"
          ).frame(maxWidth: .infinity)
        }.controlSize(.large).padding(.bottom, 2)
      }.padding(12).background(.quaternary.opacity(0.38), in: RoundedRectangle(cornerRadius: 14))
      HStack {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField(t("Search family", "가족 검색"), text: $s.query).textFieldStyle(.plain)
        if !s.query.isEmpty {
          Button {
            s.query = ""
          } label: {
            Image(systemName: "xmark.circle.fill")
          }.buttonStyle(.plain).accessibilityLabel(t("Clear search", "검색 지우기"))
        }
      }.padding(9).background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
      HStack {
        Text(t("Family", "가족")).font(.headline)
        Spacer()
        Button {
          s.sheet = .member
        } label: {
          Image(systemName: "person.badge.plus")
        }.buttonStyle(.plain).accessibilityLabel(t("Add member", "가족 추가"))
      }.padding(.top, 9)
      ScrollView {
        VStack(spacing: 5) {
          let people = s.book.members.filter {
            $0.id == s.selected || s.query.isEmpty
              || ($0.name + " " + $0.relation).localizedCaseInsensitiveContains(s.query)
          }
          if s.book.members.isEmpty {
            Text(t("Add a family member to begin.", "가족을 추가해 시작하세요.")).foregroundStyle(.secondary)
          } else if !s.query.isEmpty
            && !people.contains(where: {
              ($0.name + " " + $0.relation).localizedCaseInsensitiveContains(s.query)
            })
          {
            Text(t("No matches · active chart stays visible", "일치 항목 없음 · 현재 차트 표시 중"))
              .foregroundStyle(.secondary)
          }
          ForEach(people) { p in
            Button {
              s.select(p.id)
            } label: {
              HStack(spacing: 11) {
                Avatar(p: p)
                VStack(alignment: .leading, spacing: 4) {
                  Text(p.name).font(.body.weight(.semibold)).lineLimit(1)
                  Text(p.relation).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if s.selected == p.id {
                  Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(ink)
                }
              }.padding(10).contentShape(Rectangle()).background(
                s.selected == p.id ? ink.opacity(0.14) : .clear,
                in: RoundedRectangle(cornerRadius: 13))
            }.buttonStyle(.plain).accessibilityAddTraits(s.selected == p.id ? .isSelected : [])
          }
        }
      }
    }.padding(.horizontal, 16).padding(.bottom, 26)
  }
}
#if DEBUG
  @MainActor func screenshots(_ s: FamilyWorkspace) async {
    guard s.demo, let p = s.chart else { exit(1) }
    try? await Task.sleep(for: .milliseconds(1250))
    if let w = NSApp.windows.first(where: { $0.frame.width > 900 }) {
      w.setContentSize(NSSize(width: 1329, height: 900))
      try? await Task.sleep(for: .milliseconds(250))
      w.setContentSize(NSSize(width: 1330, height: 930))
      w.center()
      w.contentView?.layoutSubtreeIfNeeded()
    }

    let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
      .appendingPathComponent("docs")
    for (name, tab) in zip(
      ["overview", "timeline", "trends", "care", "imaging"], SectionID.allCases)
    {
      s.tab = tab
      try? await Task.sleep(for: .milliseconds(900))
      guard s.demo, s.selected == p.id,
        let w = NSApp.windows.first(where: { $0.contentView != nil && $0.frame.width > 900 }),
        let v = w.contentView?.superview, let b = v.bitmapImageRepForCachingDisplay(in: v.bounds)
      else { exit(2) }
      v.cacheDisplay(in: v.bounds, to: b)
      let suffix = (korean ? "-ko" : "") + (CommandLine.arguments.contains("--dark") ? "-dark" : "")
      guard let data = b.representation(using: .png, properties: [:]) else { exit(3) }
      do { try data.write(to: directory.appendingPathComponent(name + suffix + ".png")) } catch {
        exit(4)
      }
    }
    for (name, item) in [("visit", Sheet.edit(p.id, .visit, nil)), ("fhir", Sheet.exchange(p.id))] {
      s.sheet = item
      try? await Task.sleep(for: .milliseconds(1050))
      guard s.demo, s.selected == p.id,
        let w = NSApp.windows.first(where: { $0.frame.width > 900 }), let sheet = w.attachedSheet,
        let v = sheet.contentView?.superview,
        let b = v.bitmapImageRepForCachingDisplay(in: v.bounds)
      else { exit(5) }
      v.cacheDisplay(in: v.bounds, to: b)
      let suffix = (korean ? "-ko" : "") + (CommandLine.arguments.contains("--dark") ? "-dark" : "")
      guard let data = b.representation(using: .png, properties: [:]) else { exit(6) }
      do { try data.write(to: directory.appendingPathComponent(name + suffix + ".png")) } catch {
        exit(7)
      }
      s.sheet = nil
      try? await Task.sleep(for: .milliseconds(350))
    }
    exit(0)
  }
#endif
