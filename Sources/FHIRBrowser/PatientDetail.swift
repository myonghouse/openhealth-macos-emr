import Charts
import FHIRKit
import SwiftUI

struct PatientDetail: View {
  @Bindable var model: Workspace
  let patient: Patient
  @State private var raw = false
  @State private var selected: ClinicalRecord?
  @State private var filter = ""
  private var metrics: [ClinicalRecord] {
    var output = [ClinicalRecord]()
    for item in model.records where item.quantity != nil && item.code != nil && item.date != nil {
      if output.contains(where: { $0.series == item.series }) { continue }
      output.append(item)
      if output.count == 3 { break }
    }
    return output
  }
  private var rows: [ClinicalRecord] {
    if filter.isEmpty { return model.records }
    return model.records.filter {
      [$0.title, $0.code ?? "", $0.value ?? ""].joined(separator: " ")
        .localizedCaseInsensitiveContains(filter)
    }
  }
  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 14) {
        Avatar(patient: patient, size: 54)
        VStack(alignment: .leading, spacing: 6) {
          HStack {
            Text(patient.name).font(.system(size: 25, weight: .bold, design: .rounded)).lineLimit(1)
            if let active = patient.active {
              StatusDot(
                label: active ? t("Active", "활성") : t("Inactive", "비활성"),
                color: active ? .ocean : .gray)
            }
          }
          Text(
            [patient.genderLabel, patient.birthDate, patient.identifiers.first ?? patient.id]
              .compactMap { $0 }.joined(separator: "   ·   ")
          )
          .foregroundStyle(.secondary).lineLimit(1).textSelection(.enabled)
        }
        Spacer()
        Button {
          model.select(patient.id)
        } label: {
          Image(systemName: "arrow.clockwise")
        }.buttonStyle(.borderless).help(t("Reload patient", "환자 다시 불러오기"))
        Picker("", selection: $raw) {
          Text(t("Overview", "개요")).tag(false)
          Text("FHIR JSON").tag(true)
        }.pickerStyle(.segmented).labelsHidden().frame(width: 177)
      }.padding(.horizontal, 28).padding(.vertical, 21)
      Divider()
      if raw {
        JSONView(text: patient.json).padding(22)
      } else {
        ScrollView {
          VStack(alignment: .leading, spacing: 20) {
            contacts
            if !model.kinds.isEmpty {
              clinical
            } else {
              Text(
                t(
                  "This connection provides patient demographics only. Additional records require a supported server capability statement.",
                  "현재 연결에서는 환자 기본 정보를 표시합니다. 추가 기록은 서버가 지원 기능을 제공할 때 표시됩니다.")
              ).foregroundStyle(.secondary).padding()
            }
          }.padding(.horizontal, 27).padding(.vertical, 22)
        }
      }
    }
    .onChange(of: model.kind) { _, _ in filter = "" }
    .sheet(item: $selected) { r in
      VStack(alignment: .leading, spacing: 14) {
        HStack {
          Label(r.title, systemImage: r.kind.symbol).font(.title3.bold())
          Spacer()
          Button(t("Done", "완료")) { selected = nil }.keyboardShortcut(.defaultAction)
        }
        Text(r.kind.rawValue + " / " + r.id).foregroundStyle(.secondary).textSelection(.enabled)
        JSONView(text: r.json)
      }.padding(22).frame(minWidth: 650, minHeight: 500)
    }
  }
  private var contacts: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Label(t("Patient information", "환자 정보"), systemImage: "person.text.rectangle").font(
          .headline)
        Spacer()
        Text("Patient / " + patient.id).font(.caption.monospaced()).foregroundStyle(.secondary)
          .textSelection(.enabled)
      }
      Divider()
      HStack(alignment: .top, spacing: 16) {
        field(t("Phone", "전화번호"), patient.phone)
        field(t("Email", "이메일"), patient.email)
        field(t("Address", "주소"), patient.address)
      }
    }.padding(18).panel()
  }
  private func field(_ label: String, _ value: String?) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(label).font(.caption).foregroundStyle(.secondary)
      Text(value ?? "—").font(.body.weight(.medium)).lineLimit(2).textSelection(.enabled).help(
        value ?? "")
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
  @ViewBuilder private var clinical: some View {
    HStack {
      Menu {
        ForEach(model.kinds, id: \.self) { kind in
          Button {
            model.show(kind)
          } label: {
            Label(kind.label, systemImage: kind.symbol)
          }
        }
      } label: {
        HStack(spacing: 6) {
          Text(model.kind?.label ?? t("Records", "진료 기록")).font(.title3.bold())
          Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(.secondary)
        }
      }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
      if model.loadingRecords { ProgressView().controlSize(.small) }
      Spacer()
      if let kind = model.kind {
        Text(kind.rawValue).font(.caption.monospaced()).foregroundStyle(.secondary)
      }
    }
    if let error = model.recordsFailure {
      HStack {
        Text(error.message)
        Spacer()
        Button(t("Retry", "다시 시도")) { if let k = model.kind { model.show(k) } }
      }.padding().panel()
    }
    if model.kind == .observation && !metrics.isEmpty {
      HStack(spacing: 13) {
        ForEach(Array(metrics.enumerated()), id: \.element.id) { index, item in
          let history = model.records.filter {
            $0.series == item.series && $0.quantity != nil && $0.date != nil
          }.prefix(20)
          Button {
            selected = item
          } label: {
            MetricView(item: item, history: Array(history.reversed()), index: index)
          }.buttonStyle(.plain)
        }
      }
    }
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Text(t("Records", "기록")).font(.headline)
        Text(String(rows.count)).font(.caption.weight(.medium)).foregroundStyle(.secondary)
        Spacer()
        TextField(t("Filter loaded records", "기록 필터"), text: $filter).textFieldStyle(.roundedBorder)
          .frame(width: 180)
      }.padding(.horizontal, 17).padding(.vertical, 12)
      Divider()
      if rows.isEmpty && !model.loadingRecords {
        Text(t("No matching records", "일치하는 기록이 없습니다.")).foregroundStyle(.secondary).frame(
          maxWidth: .infinity
        ).padding(30)
      }
      LazyVStack(spacing: 0) {
        ForEach(rows) { r in
          Button {
            selected = r
          } label: {
            HStack(spacing: 13) {
              Image(systemName: r.kind.symbol).foregroundStyle(Color.ocean).frame(
                width: 26, height: 26
              ).background(Color.ocean.opacity(0.09), in: RoundedRectangle(cornerRadius: 7))
              Text(r.title).fontWeight(.medium).lineLimit(1).frame(
                maxWidth: .infinity, alignment: .leading)
              Text(r.value ?? "—").monospacedDigit().lineLimit(1).frame(
                maxWidth: 146, alignment: .leading)
              Text(r.status ?? "—").foregroundStyle(.secondary).lineLimit(1).frame(
                width: 85, alignment: .leading)
              Text(String((r.date ?? "—").prefix(10))).monospacedDigit().foregroundStyle(.secondary)
                .frame(width: 98, alignment: .trailing)
              Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }.padding(.horizontal, 17).frame(height: 46).contentShape(Rectangle())
          }.buttonStyle(.plain)
          Divider().padding(.leading, 16)
        }
      }
      if model.nextRecords != nil, let kind = model.kind {
        Button(t("Load more", "더 불러오기")) { model.show(kind, more: true) }.disabled(
          model.loadingRecords
        ).padding()
      }
    }.panel()
  }
}

struct MetricView: View {
  let item: ClinicalRecord
  let history: [ClinicalRecord]
  let index: Int
  var body: some View {
    let color = [Color.ocean, .indigo, .orange][index]
    let values = history.compactMap(\.quantity)
    let lo = values.min() ?? 0
    let hi = values.max() ?? 1
    let pad = max((hi - lo) * 0.25, 0.1)
    VStack(alignment: .leading, spacing: 7) {
      Text(item.title).font(.subheadline.weight(.medium)).foregroundStyle(.secondary).lineLimit(1)
      Text(item.value ?? "—").font(.system(size: 22, weight: .semibold, design: .rounded))
        .monospacedDigit().lineLimit(1)
      if history.count > 1 {
        Chart(Array(history.enumerated()), id: \.element.id) { i, r in
          if let n = r.quantity {
            AreaMark(
              x: .value("Index", i), yStart: .value("Base", lo - pad), yEnd: .value("Value", n)
            )
            .foregroundStyle(
              LinearGradient(
                colors: [color.opacity(0.21), color.opacity(0.01)], startPoint: .top,
                endPoint: .bottom))
            LineMark(x: .value("Index", i), y: .value("Value", n)).foregroundStyle(color).lineStyle(
              StrokeStyle(lineWidth: 2, lineJoin: .round))
          }
        }.chartXAxis(.hidden).chartYAxis(.hidden).chartYScale(domain: (lo - pad)...(hi + pad))
          .frame(height: 42)
          .accessibilityLabel(t("Readings in sequence", "측정 순서별 수치"))
      } else {
        Spacer(minLength: 5)
      }
      Text(String((item.date ?? "—").prefix(10))).font(.caption2).foregroundStyle(.secondary)
    }.frame(maxWidth: .infinity, alignment: .leading).frame(height: 118).padding(15).panel()
  }
}

struct JSONView: View {
  let text: String
  var body: some View {
    ScrollView([.horizontal, .vertical]) {
      Text(text).font(.system(.body, design: .monospaced)).textSelection(.enabled).padding(18)
    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).panel()
  }
}
