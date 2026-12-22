import Foundation
import LuminaCore

/// Pure-Swift gating policy for M7 `LocalRecallVault`.
/// Strictly disabled by default (`masterEnabled && recallVaultEnabled`).
public enum LKRecallVaultPolicy {
    public static let maxOriginalTextLength = 2_000
    public static let maxIdentifierLength = 128

    public static func shouldRecord(
        masterEnabled: Bool,
        recallVaultEnabled: Bool,
        messageID: String,
        originalText: String
    ) -> Bool {
        guard masterEnabled, recallVaultEnabled else { return false }
        let trimmedID = messageID.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedText = originalText.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmedID.isEmpty && !trimmedText.isEmpty
    }
}

/// Sanitizer enforcing bounded local storage size and rejecting empty identifiers or text.
public enum LKRecallEntrySanitizer {
    public static func sanitizeText(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.count <= LKRecallVaultPolicy.maxOriginalTextLength {
            return trimmed
        }
        return String(trimmed.prefix(LKRecallVaultPolicy.maxOriginalTextLength))
    }

    public static func sanitizeIdentifier(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= LKRecallVaultPolicy.maxIdentifierLength else {
            return nil
        }
        return trimmed
    }

    public static func sanitizeSender(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "未知联系人" }
        return String(trimmed.prefix(64))
    }
}

/// Local-only snapshot of a text message saved strictly inside the app sandbox (never synced or uploaded).
public struct LKRecallRecord: Codable, Equatable, Sendable {
    public let messageID: String
    public let conversationID: String
    public let senderName: String
    public let originalText: String
    public let sentTimestamp: Date
    public var recalledTimestamp: Date?

    public init(
        messageID: String,
        conversationID: String,
        senderName: String,
        originalText: String,
        sentTimestamp: Date,
        recalledTimestamp: Date? = nil
    ) {
        self.messageID = messageID
        self.conversationID = conversationID
        self.senderName = senderName
        self.originalText = originalText
        self.sentTimestamp = sentTimestamp
        self.recalledTimestamp = recalledTimestamp
    }

    public var isRecalled: Bool {
        recalledTimestamp != nil
    }

    public func asBadgeInfo() -> RecallBadgeInfo {
        RecallBadgeInfo(
            messageID: messageID,
            originalText: originalText,
            senderName: senderName,
            sentTimestamp: sentTimestamp
        )
    }
}
