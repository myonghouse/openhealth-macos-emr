import Foundation
import Observation

@MainActor @Observable public final class Workspace {
  public private(set) var client: FHIRClient
  public var query = ""
  public var field: SearchField = .name
  public private(set) var patients: [Patient] = []
  public private(set) var total: Int?
  public private(set) var selectedID: String?
  public private(set) var current: Patient?
  public private(set) var kinds: [RecordKind] = []
  public private(set) var kind: RecordKind?
  public private(set) var records: [ClinicalRecord] = []
  public private(set) var finding = false
  public private(set) var reading = false
  public private(set) var loadingRecords = false
  public private(set) var failure: FHIRFailure?
  public private(set) var recordsFailure: FHIRFailure?
  public private(set) var nextPage: URL?
  public private(set) var nextRecords: URL?
  @ObservationIgnored private var searchTask: Task<Void, Never>?
  @ObservationIgnored private var detailTask: Task<Void, Never>?
  @ObservationIgnored private var recordTask: Task<Void, Never>?
  @ObservationIgnored private var metadataTask: Task<Void, Never>?
  @ObservationIgnored private var searchTerm = ""
  @ObservationIgnored private var searchField: SearchField = .name
  @ObservationIgnored private var pageHistory = Set<URL>()
  @ObservationIgnored private var recordHistory = Set<URL>()

  public init(client: FHIRClient = .demo) { self.client = client }
  public func connect(_ source: FHIRClient) {
    reset()
    client = source
    query = ""
    field = .name
    metadataTask = Task {
      do {
        let supported = try await source.capabilities()
        guard !Task.isCancelled else { return }
        kinds = supported
        if current != nil, let first = supported.first { show(first) }
      } catch {
        // Some Patient-only deployments do not expose a capability statement.
      }
    }
    search()
  }
  private func clearSelection() {
    detailTask?.cancel()
    recordTask?.cancel()
    selectedID = nil
    current = nil
    reading = false
    kind = nil
    records = []
    recordsFailure = nil
    loadingRecords = false
    nextRecords = nil
    recordHistory = []
  }
  private func reset() {
    searchTask?.cancel()
    metadataTask?.cancel()
    clearSelection()
    patients = []
    total = nil
    kinds = []
    finding = false
    failure = nil
    nextPage = nil
    pageHistory = []
  }
  private func handle(_ error: Error, recordsOnly: Bool = false) {
    let issue = error as? FHIRFailure ?? .transport
    if issue == .denied {
      reset()
      query = ""
      searchTerm = ""
    } else if recordsOnly {
      recordsFailure = issue
      return
    }
    failure = issue
  }
  public func search(more: Bool = false) {
    let cursor = more ? nextPage : nil
    if more && (cursor == nil || finding) { return }
    searchTask?.cancel()
    if !more {
      clearSelection()
      patients = []
      total = nil
      nextPage = nil
      pageHistory = []
      searchTerm = query
      searchField = field
    }
    finding = true
    failure = nil
    searchTask = Task { [client, searchTerm, searchField] in
      do {
        let page = try await client.search(searchTerm, by: searchField, next: cursor)
        guard !Task.isCancelled else { return }
        if let url = page.requestURL { pageHistory.insert(url) }
        var ids = Set(patients.map(\.id))
        patients += page.items.filter { ids.insert($0.id).inserted }
        total = page.total ?? total
        nextPage = page.next.flatMap { pageHistory.contains($0) ? nil : $0 }
        finding = false
        if selectedID == nil, let first = patients.first {
          if searchField == .id && page.requestURL == nil {
            selectedID = first.id
            current = first
            if let type = kinds.first { show(type) }
          } else {
            select(first.id)
          }
        }
      } catch {
        guard !Task.isCancelled else { return }
        finding = false
        handle(error)
      }
    }
  }
  public func select(_ id: String) {
    guard patients.contains(where: { $0.id == id }) else { return }
    clearSelection()
    selectedID = id
    failure = nil
    reading = true
    detailTask = Task { [client] in
      do {
        let detail = try await client.patient(id)
        guard !Task.isCancelled, selectedID == id else { return }
        current = detail
        reading = false
        if let first = kinds.first { show(first) }
      } catch {
        guard !Task.isCancelled else { return }
        reading = false
        handle(error)
      }
    }
  }
  public func show(_ type: RecordKind, more: Bool = false) {
    guard let patientID = current?.id, kinds.contains(type) else { return }
    let cursor = more ? nextRecords : nil
    if more && (cursor == nil || kind != type || loadingRecords) { return }
    recordTask?.cancel()
    if !more {
      records = []
      nextRecords = nil
      recordHistory = []
    }
    kind = type
    loadingRecords = true
    recordsFailure = nil
    recordTask = Task { [client] in
      do {
        let page = try await client.records(type, for: patientID, next: cursor)
        guard !Task.isCancelled, current?.id == patientID, kind == type else { return }
        if let url = page.requestURL { recordHistory.insert(url) }
        var ids = Set(records.map(\.id))
        records += page.items.filter { ids.insert($0.id).inserted }
        records.sort { ($0.date ?? "") > ($1.date ?? "") }
        nextRecords = page.next.flatMap { recordHistory.contains($0) ? nil : $0 }
        loadingRecords = false
      } catch {
        guard !Task.isCancelled else { return }
        loadingRecords = false
        handle(error, recordsOnly: true)
      }
    }
  }
}
