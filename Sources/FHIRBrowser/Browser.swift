import AppKit
import FHIRKit
import SwiftUI

@MainActor public struct FHIRBrowserView: View {
  @State private var model = Workspace()
  @State private var settings = false
  @Environment(\.dismiss) private var dismiss

  public init() {}

  public var body: some View {
    VStack(spacing: 0) {
      HStack {
        Label(t("FHIR • Read only", "FHIR • 읽기 전용"), systemImage: "server.rack")
        Spacer()
        Button(t("Connection…", "연결 설정…")) { settings = true }.keyboardShortcut(",")
        Button(t("Refresh", "새로 고침")) { model.search() }.keyboardShortcut("r")
        Button(t("Done", "완료")) { dismiss() }.keyboardShortcut(.cancelAction)
      }.padding()
      Divider()
      WorkspaceView(model: model, settings: $settings)
    }
    .frame(minWidth: 965, idealWidth: 1100, minHeight: 660, idealHeight: 740)
    .task { model.connect(.demo) }
  }
}

struct WorkspaceView: View {
  @Bindable var model: Workspace
  @Binding var settings: Bool
  @FocusState private var focused: Bool
  var body: some View {
    HSplitView {
      sidebar.frame(minWidth: 257, idealWidth: 284, maxWidth: 354)
      Group {
        if let patient = model.current {
          PatientDetail(model: model, patient: patient).id(patient.id)
        } else if model.reading || model.finding {
          ProgressView().controlSize(.large)
        } else {
          ContentUnavailableView(
            model.failure?.message ?? t("Select a patient", "환자를 선택하세요"),
            systemImage: "person.text.rectangle")
        }
      }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.canvas)
    }

    .sheet(isPresented: $settings) { ConnectionView(model: model) }
    .background(Button("") { focused = true }.keyboardShortcut("f").hidden())
  }

  private var sidebar: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 10) {
        Logo()
        Text("OpenHealth").font(.system(size: 20, weight: .bold, design: .rounded))
        Spacer()
        Button {
          model.search()
        } label: {
          Image(systemName: "arrow.clockwise")
        }.help(t("Refresh", "새로 고침")).buttonStyle(.borderless)
      }.padding(.horizontal, 19).padding(.top, 21)
      HStack(spacing: 7) {
        Menu {
          Picker(t("Search by", "검색 조건"), selection: $model.field) {
            ForEach(SearchField.allCases, id: \.self) { field in Text(field.label).tag(field) }
          }
        } label: {
          Image(systemName: "magnifyingglass")
        }.menuStyle(.borderlessButton).fixedSize().help(t("Search by", "검색 조건"))
        TextField(t("Search by ", "검색 · ") + model.field.label, text: $model.query)
          .textFieldStyle(.plain).focused($focused).onSubmit { model.search() }
        if !model.query.isEmpty {
          Button {
            model.query = ""
            model.search()
          } label: {
            Image(systemName: "xmark.circle.fill")
          }.buttonStyle(.plain).foregroundStyle(.secondary)
          Button {
            model.search()
          } label: {
            Image(systemName: "arrow.right.circle.fill")
          }.buttonStyle(.plain).foregroundStyle(Color.ocean).help(t("Search", "검색"))
        } else {
          Text("⌘F").font(.caption).foregroundStyle(.secondary)
        }
      }.padding(.horizontal, 10).frame(height: 35).background(
        Color.panel, in: RoundedRectangle(cornerRadius: 8)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 8).strokeBorder(
          focused ? Color.ocean : Color.primary.opacity(0.12), lineWidth: focused ? 2 : 1)
      )
      .padding(.horizontal, 16).padding(.vertical, 18)
      HStack {
        Text(t("Patients", "환자 목록")).font(.headline)
        Spacer()
        if model.finding { ProgressView().controlSize(.small) }
        Text(model.total.map { "\(model.patients.count) / \($0)" } ?? String(model.patients.count))
          .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
      }.padding(.horizontal, 20).padding(.bottom, 10)
      if let error = model.failure {
        VStack(alignment: .leading, spacing: 8) {
          Text(error.message).foregroundStyle(.secondary).fixedSize(
            horizontal: false, vertical: true)
          Button(t("Connection…", "연결 설정…")) { settings = true }
        }.padding(14)
      }
      if model.patients.isEmpty && model.failure == nil && !model.finding {
        Text(t("No matching patients", "검색 결과가 없습니다.")).foregroundStyle(.secondary).padding()
      }
      ScrollViewReader { proxy in
        ScrollView {
          LazyVStack(spacing: 3) {
            ForEach(model.patients) { p in
              Button {
                model.select(p.id)
              } label: {
                HStack(spacing: 11) {
                  Avatar(patient: p)
                  VStack(alignment: .leading, spacing: 4) {
                    Text(p.name).font(.body.weight(.semibold)).lineLimit(1)
                    Text(p.identifiers.first ?? p.id).font(.caption.monospacedDigit())
                      .foregroundStyle(.secondary).lineLimit(1)
                  }
                  Spacer()
                  if p.id == model.selectedID {
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(
                      Color.ocean)
                  }
                }.padding(.horizontal, 11).frame(height: 57).contentShape(Rectangle())
                  .background(
                    p.id == model.selectedID ? Color.ocean.opacity(0.14) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 10))
              }.buttonStyle(.plain).id(p.id)
            }
            if model.nextPage != nil {
              Button(t("Load more", "더 불러오기")) { model.search(more: true) }.disabled(model.finding)
                .padding(6)
            }
          }.padding(.horizontal, 10)
        }.onChange(of: model.patients.first?.id) { _, id in
          if let id { proxy.scrollTo(id, anchor: .top) }
        }
      }
      Divider()
      Button {
        settings = true
      } label: {
        HStack(spacing: 10) {
          Image(systemName: model.client.isDemo ? "shippingbox" : "server.rack").foregroundStyle(
            Color.ocean)
          VStack(alignment: .leading, spacing: 3) {
            Text(
              model.client.isDemo ? t("Sample data", "샘플 데이터") : model.client.base.host ?? "FHIR"
            ).fontWeight(.medium).lineLimit(1)
            Text(model.client.isDemo ? t("Offline · Fictional records", "오프라인 · 가상 기록") : "FHIR R4")
              .font(.caption).foregroundStyle(.secondary)
          }
          Spacer()
          Image(systemName: "gearshape").foregroundStyle(.secondary)
        }.padding(.horizontal, 20).frame(height: 63).contentShape(Rectangle())
      }.buttonStyle(.plain).help(t("Connection settings", "연결 설정"))
    }.background(.regularMaterial)
  }
}
