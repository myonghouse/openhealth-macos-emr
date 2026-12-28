import Foundation

extension OHNotification {
  var completeContact: Bool {
    contentVersion > 0 && [recipient, channel, sentAt, requestID].allSatisfy {
      !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
  }
}

extension OHReport {
  var hasCurrentNotification: Bool {
    contentVersion <= version && notifications.contains {
      $0.contentVersion == contentVersion && $0.completeContact
    }
  }

  func preservesNotifications(of saved: OHReport, sent: OHNotification?) -> Bool {
    guard let sent else { return notifications == saved.notifications }
    return version > saved.version && sent.completeContact && sent.contentVersion == saved.contentVersion
      && !saved.notifications.contains { $0.requestID == sent.requestID }
      && notifications.count == saved.notifications.count + 1
      && notifications.starts(with: saved.notifications) && notifications.last == sent
      && acknowledgedVersion == saved.acknowledgedVersion && acknowledgedBy == saved.acknowledgedBy
      && acknowledgedAt == saved.acknowledgedAt
  }
}
