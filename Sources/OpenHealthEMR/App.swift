import AppKit
import ChartKit
import Combine
import SwiftUI

@main @MainActor struct EMRApp: App {
  @Environment(\.openWindow) private var openWindow
  @State private var state = EMRWorkspace()
  @NSApplicationDelegateAdaptor(Delegate.self) private var delegate
  var body: some Scene {
    Window("OpenHealth EMR", id: "chart") {
      Root(s: state).frame(minWidth: 1050, minHeight: 690)
        .environment(\.locale, displayLocale)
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
    }.defaultSize(width: 1330, height: 854).windowToolbarStyle(.unified)
      .commands {
        CommandGroup(replacing: .newItem) {
          Button(t("Reception queue", "기관 접수 대기열")) { openWindow(id: "reception-queue") }
            .disabled(state.locked || state.demo)
          Button(t("Facility follow-ups", "기관 재검 목록")) { openWindow(id: "follow-up-board") }
            .disabled(state.locked || state.demo)
          Button(t("My health records", "내 건강 기록")) { openWindow(id: "my-records") }
          Button(t("Register patient", "환자 등록")) { state.sheet = .member }.keyboardShortcut(
            "n", modifiers: [.command, .shift]
          ).disabled(state.locked || state.sheet != nil)
          Button(t("New visit note", "진료 기록 추가")) {
            if let id = state.selected { state.sheet = .edit(id, .visit, nil) }
          }.keyboardShortcut("n").disabled(
            state.chart == nil || state.desk != nil || state.sheet != nil)
          Button(t("Lock chart", "잠그기")) { state.lock() }.keyboardShortcut("l").disabled(
            state.demo || state.locked || state.sheet != nil)
        }
      }
    Window(t("Reception queue", "기관 접수 대기열"), id: "reception-queue") {
      if state.locked || state.demo {
        Text(t("Unlock a staff workspace to view the queue.", "직원 작업 공간을 잠금 해제하세요."))
      } else {
        ReceptionQueue().id(state.session).frame(minWidth: 480, minHeight: 420)
          .environment(\.locale, displayLocale)
      }
    }.defaultSize(width: 640, height: 700)
    Window(t("Facility follow-ups", "기관 재검 목록"), id: "follow-up-board") {
      if state.locked || state.demo {
        Text(t("Unlock a staff workspace to view follow-ups.", "직원 작업 공간을 잠금 해제하세요."))
      } else {
        FollowUpBoard().id(state.session).frame(minWidth: 480, minHeight: 420)
          .environment(\.locale, displayLocale)
      }
    }.defaultSize(width: 640, height: 700)
    Window(t("My health records", "내 건강 기록"), id: "my-records") {
      MyRecords().id(state.session).frame(minWidth: 480, minHeight: 420)
        .environment(\.locale, displayLocale)
    }.defaultSize(width: 640, height: 700)
  }
}
final class Delegate: NSObject, NSApplicationDelegate {
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
  func applicationShouldSaveApplicationState(_ app: NSApplication) -> Bool { false }
  func applicationShouldRestoreApplicationState(_ app: NSApplication) -> Bool { false }
}
struct Root: View {
  @Bindable var s: EMRWorkspace
  @Environment(\.scenePhase) var phase
  @State private var monitor: Any?
  private let clock = Timer.publish(every: 10, on: .main, in: .common).autoconnect()
  var body: some View {
    VStack(spacing: 0) {
      if s.locked {
        Unlock(s: s).id(s.session)
      } else {
        ClinicBoard(s: s).id(s.session)
      }
    }
    .sheet(item: $s.sheet) { sheet in
      switch sheet {
      case .workflow(let w): WorkflowSheet(s: s, request: w)
      case .unlock: Unlock(s: s)
      case .member: MemberForm(s: s)
      case .profile(let id): if let p = s.book[id] { MemberForm(s: s, prior: p) }
      case .edit(let id, let k, let old):
        if let p = s.book[id] { Editor(s: s, p: p, k: k, prior: old) }
      case .detail(let id, let entry): if let p = s.book[id] { Detail(s: s, p: p, e: entry) }
      case .exchange(let id): if let p = s.book[id] { Exchange(s: s, p: p) }
      case .integratedEMR(let id):
        if let patient = s.book[id] { IntegratedEMRSheet(workspace: s, patient: patient) }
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
#if DEBUG
  @MainActor func screenshots(_ s: EMRWorkspace) async {
    guard s.demo, let p = s.chart else { exit(1) }
    try? await Task.sleep(for: .milliseconds(1250))
    if let w = NSApp.windows.first(where: { $0.frame.width > 900 }) {
      let compact = CommandLine.arguments.contains("--compact")
      let screen = w.screen?.visibleFrame ?? w.frame
      w.setFrame(
        NSRect(
          origin: screen.origin,
          size: NSSize(
            width: min(screen.width, compact ? 1050 : 1330),
            height: min(screen.height, compact ? 740 : 900))), display: true)
      NSApp.activate()
      w.makeKeyAndOrderFront(nil)
      w.center()
      w.contentView?.layoutSubtreeIfNeeded()
    }

    let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
      .appendingPathComponent("docs")
    for (name, tab) in zip(
      [
        "queue", "registry", "orders", "billing", "recalls", "overview", "timeline", "trends",
        "care", "imaging", "encounters",
      ], Array(repeating: SectionID.overview, count: 5) + SectionID.allCases)
    {
      if CommandLine.arguments.contains("--short") && !["queue", "billing", "care"].contains(name) {
        continue
      }
      if let desk = Desk(rawValue: name) {
        s.desk = desk
      } else {
        s.desk = .registry
        s.select(p.id)
      }
      s.tab = tab
      try? await Task.sleep(for: .milliseconds(900))
      guard s.demo, s.selected == p.id,
        let w = NSApp.windows.first(where: { $0.contentView != nil && $0.frame.width > 900 }),
        let v = w.contentView?.superview, let b = v.bitmapImageRepForCachingDisplay(in: v.bounds)
      else { exit(2) }
      v.layoutSubtreeIfNeeded()
      v.displayIfNeeded()
      v.cacheDisplay(in: v.bounds, to: b)
      let suffix = (korean ? "-ko" : "") + (CommandLine.arguments.contains("--dark") ? "-dark" : "")
      guard let data = b.representation(using: .png, properties: [:]) else { exit(3) }
      do { try data.write(to: directory.appendingPathComponent(name + suffix + ".png")) } catch {
        exit(4)
      }
    }
    if CommandLine.arguments.contains("--short") { exit(0) }
    guard
      let examiner = s.book.members.first(where: {
        $0.records.encounters.first?.stage == .examining
      }), let ongoing = examiner.records.encounters.first, let done = p.records.encounters.first
    else { exit(9) }
    for (name, item) in [
      ("visit", Sheet.edit(p.id, .visit, nil)), ("fhir", Sheet.exchange(p.id)),
      ("vitals", .workflow(Workflow(p, .vitals))), ("appointment", .workflow(Workflow(p, .book))),
      ("ledger", .workflow(Workflow(p, .ledger, done))),
      ("soap", .workflow(Workflow(examiner, .document, ongoing))),
      ("rx", .workflow(Workflow(examiner, .rx, ongoing))),
    ] {
      if case .workflow(let request) = item {
        s.select(request.p.id)
        s.tab = .visits
      }
      s.sheet = item
      try? await Task.sleep(for: .milliseconds(1050))
      guard s.demo,
        let w = NSApp.windows.first(where: { $0.frame.width > 900 }), let sheet = w.attachedSheet,
        let v = sheet.contentView?.superview,
        let b = v.bitmapImageRepForCachingDisplay(in: v.bounds)
      else { exit(5) }
      v.layoutSubtreeIfNeeded()
      v.displayIfNeeded()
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
