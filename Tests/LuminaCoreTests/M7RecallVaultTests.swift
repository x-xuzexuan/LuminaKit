import XCTest
@testable import LuminaCore
@testable import HostBridge
@testable import LocalRecallVault

final class M7RecallVaultTests: XCTestCase {

    private func makeTempStorageURL() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LuminaKit-M7Tests-\(UUID().uuidString)", isDirectory: true)
        return dir.appendingPathComponent("recall_vault.json")
    }

    func testDisabledByDefaultAndDisabledProviderReturnsNil() {
        let disabledProvider = DisabledRecallBadgeProvider()
        XCTAssertFalse(disabledProvider.isEnabled)
        XCTAssertNil(disabledProvider.badgeInfo(forMessageID: "msg-1"))

        let vault = LKLocalRecallVault(storageURL: makeTempStorageURL())
        XCTAssertFalse(vault.isEnabled)
        XCTAssertFalse(vault.recordSnapshot(
            messageID: "msg-1",
            conversationID: "conv-1",
            senderName: "Alice",
            originalText: "hello"
        ))
        XCTAssertEqual(vault.storedCount, 0)
        XCTAssertNil(vault.badgeInfo(forMessageID: "msg-1"))
    }

    func testRecordMarkRecalledAndBadgeLookupWhenEnabled() {
        let url = makeTempStorageURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let now = Date(timeIntervalSince1970: 1_760_000_000)
        let vault = LKLocalRecallVault(storageURL: url, isEnabled: true)

        // Master switch off -> MUST NOT record
        XCTAssertFalse(vault.recordSnapshot(
            masterEnabled: false,
            messageID: "msg-0",
            conversationID: "conv-1",
            senderName: "Bob",
            originalText: "blocked",
            sentTimestamp: now
        ))

        // Valid snapshot -> stored, but badgeInfo returns nil until recalled
        XCTAssertTrue(vault.recordSnapshot(
            messageID: "msg-1",
            conversationID: "conv-1",
            senderName: "Alice",
            originalText: "  这是一条原文  ",
            sentTimestamp: now
        ))
        XCTAssertEqual(vault.storedCount, 1)
        XCTAssertNil(vault.badgeInfo(forMessageID: "msg-1"))

        // Mark recalled -> badgeInfo exposed & persisted across reload
        let recalled = vault.markRecalled(messageID: "msg-1", at: now.addingTimeInterval(15))
        XCTAssertNotNil(recalled)
        XCTAssertEqual(vault.recalledCount, 1)

        let badge = vault.badgeInfo(forMessageID: "msg-1")
        XCTAssertEqual(badge?.originalText, "这是一条原文")
        XCTAssertEqual(badge?.senderName, "Alice")

        let reloaded = LKLocalRecallVault(storageURL: url, isEnabled: true)
        XCTAssertEqual(reloaded.badgeInfo(forMessageID: "msg-1")?.originalText, "这是一条原文")
        XCTAssertEqual(reloaded.recalledEntries(conversationID: "conv-1").count, 1)
        XCTAssertEqual(reloaded.recalledEntries(conversationID: "conv-other").count, 0)

        // Turning off hides badgeInfo immediately
        reloaded.setEnabled(false)
        XCTAssertNil(reloaded.badgeInfo(forMessageID: "msg-1"))

        // Clearing removes memory and disk file
        reloaded.clearAll()
        XCTAssertEqual(reloaded.storedCount, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testSanitizerRetentionExpirationAndFIFOCapacity() {
        XCTAssertNil(LKRecallEntrySanitizer.sanitizeText("   \n  "))
        XCTAssertNil(LKRecallEntrySanitizer.sanitizeIdentifier(""))
        let huge = String(repeating: "a", count: LKRecallVaultPolicy.maxOriginalTextLength + 50)
        XCTAssertEqual(LKRecallEntrySanitizer.sanitizeText(huge)?.count, LKRecallVaultPolicy.maxOriginalTextLength)
        XCTAssertEqual(LKRecallEntrySanitizer.sanitizeSender("  "), "未知联系人")

        let base = Date(timeIntervalSince1970: 1_760_000_000)
        let settings = RecallVaultSettings(retentionDays: 1, maxEntries: 50)
        let vault = LKLocalRecallVault(storageURL: nil, isEnabled: true, settings: settings)

        for i in 0..<60 {
            XCTAssertTrue(vault.recordSnapshot(
                messageID: "m-\(i)",
                conversationID: "c",
                senderName: "S",
                originalText: "text-\(i)",
                sentTimestamp: base.addingTimeInterval(Double(i))
            ))
        }
        // Capacity clamped to 50 -> oldest 10 evicted
        XCTAssertEqual(vault.storedCount, 50)

        // Purge after 2 days removes everything
        let removed = vault.purgeExpired(now: base.addingTimeInterval(2 * 86_400 + 100))
        XCTAssertEqual(removed, 50)
        XCTAssertEqual(vault.storedCount, 0)
    }

    func testConfigBackwardsCompatibilityClampingAndDiagnostics() throws {
        // Older v2 JSON missing `recallVault` decodes safely with feature OFF.
        let decoded = try JSONDecoder().decode(LuminaConfig.self, from: Data("{\"schemaVersion\":2}".utf8))
        XCTAssertFalse(decoded.recallVaultEnabled)
        XCTAssertEqual(decoded.recallVault, .default)

        var cfg = LuminaConfig.default
        cfg.recallVault.retentionDays = 999
        cfg.recallVault.maxEntries = 1
        let clamped = cfg.clamped()
        XCTAssertEqual(clamped.recallVault.retentionDays, RecallVaultSettings.maxRetentionDays)
        XCTAssertEqual(clamped.recallVault.maxEntries, RecallVaultSettings.minMaxEntries)

        // Empty recall summary stays hidden from default diagnostic report
        let cleanDiag = LKHostDiagnosticSnapshot(activeScope: .messages)
        XCTAssertFalse(cleanDiag.formattedReport().contains("本地防撤回:"))

        let enabledDiag = LKHostDiagnosticSnapshot(
            activeScope: .chatRoom,
            recallVaultSummary: "recall-vault=ON(stored=3,recalled=1,days=7,max=500)"
        )
        XCTAssertTrue(enabledDiag.formattedReport().contains("本地防撤回: recall-vault=ON"))
    }
}
