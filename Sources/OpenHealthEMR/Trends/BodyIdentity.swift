import Foundation

enum BodyIdentity {
  static func sameMeasurement(_ lhs: OHBodyInput, _ rhs: OHBodyInput) -> Bool {
    func ordered(_ input: OHBodyInput) -> OHBodyInput {
      var copy = input
      copy.values.sort { PanelRules.key($0) < PanelRules.key($1) }
      return copy
    }
    return ordered(lhs) == ordered(rhs)
  }

  static func resolve(_ reply: OHBodyRecordResult, for command: OHBodyChange) throws -> OHBodyPanel {
    let saved = reply.panel
    let sent = command.input
    let revision = command.revision
    guard !revision.requestID.isEmpty, !revision.patientID.isEmpty, reply.requestID == revision.requestID,
      PanelRules.valid(saved, patient: revision.patientID), !saved.input.measuredAt.isEmpty,
      [sent.source, sent.deviceID, sent.testID].allSatisfy({
        !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      }), saved.input.source == sent.source, saved.input.deviceID == sent.deviceID,
      saved.input.testID == sent.testID else { throw ClinicRPC.Failure.invalid }
    switch reply.outcome {
    case .created:
      guard !saved.voided, sameMeasurement(saved.input, sent) else { throw ClinicRPC.Failure.invalid }
    case .existing: break
    default: throw ClinicRPC.Failure.invalid
    }
    return saved
  }
}
