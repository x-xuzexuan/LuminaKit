import Foundation

/// Decoupled read-only badge contract reserved for M7 optional local anti-recall vault.
/// When M7 is disabled or compiled out (`ENABLE_RECALL_VAULT` unset), UI modules rely on
/// `DisabledRecallBadgeProvider` with zero coupling to storage or host hooks.
public struct RecallBadgeInfo: Equatable, Sendable {
    public let messageID: String
    public let originalText: String
    public let senderName: String
    public let sentTimestamp: Date

    public init(messageID: String, originalText: String, senderName: String, sentTimestamp: Date) {
        self.messageID = messageID
        self.originalText = originalText
        self.senderName = senderName
        self.sentTimestamp = sentTimestamp
    }
}

public protocol RecallBadgeProviding: Sendable {
    var isEnabled: Bool { get }
    func badgeInfo(forMessageID messageID: String) -> RecallBadgeInfo?
}

public struct DisabledRecallBadgeProvider: RecallBadgeProviding {
    public let isEnabled: Bool = false

    public init() {}

    public func badgeInfo(forMessageID messageID: String) -> RecallBadgeInfo? {
        nil
    }
}
