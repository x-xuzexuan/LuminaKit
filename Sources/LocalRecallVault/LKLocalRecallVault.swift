import Foundation
import LuminaCore

/// Thread-safe, sandbox-only M7 local recall vault implementing `RecallBadgeProviding`.
///
/// Privacy & safety invariants:
/// - **OFF by default** (`isEnabled == false`) and **compile-time removable** via `enableRecallVault` in `Package.swift`.
/// - **Zero network, zero iCloud backup (`isExcludedFromBackup = true`), zero audio, zero global swizzles**.
/// - Bounded FIFO eviction & retention-window expiration enforced on every insert and load.
/// - Cleanly decoupled from UI via `RecallBadgeProviding` (`DisabledRecallBadgeProvider` when compiled out).
public final class LKLocalRecallVault: RecallBadgeProviding, @unchecked Sendable {
    public static let shared = LKLocalRecallVault(storageURL: LKLocalRecallVault.defaultStorageURL())

    private let lock = NSLock()
    private let storageURL: URL?
    private var _isEnabled: Bool
    private var _settings: RecallVaultSettings
    private var _recordsByID: [String: LKRecallRecord] = [:]
    private var _insertionOrder: [String] = []

    public init(
        storageURL: URL? = nil,
        isEnabled: Bool = false,
        settings: RecallVaultSettings = .default
    ) {
        self.storageURL = storageURL
        self._isEnabled = isEnabled
        self._settings = settings.clamped()
        loadFromDiskLocked()
        purgeExpiredLocked(now: Date())
    }

    public var isEnabled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isEnabled
    }

    public var settings: RecallVaultSettings {
        lock.lock()
        defer { lock.unlock() }
        return _settings
    }

    public var storedCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _recordsByID.count
    }

    public var recalledCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _recordsByID.values.filter(\.isRecalled).count
    }

    public var diagnosticSummary: String {
        lock.lock()
        defer { lock.unlock() }
        return "recall-vault=\(_isEnabled ? "ON" : "OFF")(stored=\(_recordsByID.count),recalled=\(_recordsByID.values.filter(\.isRecalled).count),days=\(_settings.retentionDays),max=\(_settings.maxEntries))"
    }

    public func configure(isEnabled: Bool, settings: RecallVaultSettings) {
        lock.lock()
        _isEnabled = isEnabled
        _settings = settings.clamped()
        purgeExpiredLocked(now: Date())
        enforceCapacityLocked()
        let snapshot = Array(_recordsByID.values)
        lock.unlock()
        if isEnabled || !snapshot.isEmpty {
            persist(snapshot)
        }
    }

    public func setEnabled(_ enabled: Bool) {
        lock.lock()
        _isEnabled = enabled
        lock.unlock()
    }

    /// Saves a text message snapshot locally when enabled and policy allows.
    /// Returns `true` if persisted/updated in the vault.
    @discardableResult
    public func recordSnapshot(
        masterEnabled: Bool = true,
        messageID: String,
        conversationID: String,
        senderName: String,
        originalText: String,
        sentTimestamp: Date = Date()
    ) -> Bool {
        lock.lock()
        guard LKRecallVaultPolicy.shouldRecord(
            masterEnabled: masterEnabled,
            recallVaultEnabled: _isEnabled,
            messageID: messageID,
            originalText: originalText
        ),
              let cleanID = LKRecallEntrySanitizer.sanitizeIdentifier(messageID),
              let cleanConv = LKRecallEntrySanitizer.sanitizeIdentifier(conversationID),
              let cleanText = LKRecallEntrySanitizer.sanitizeText(originalText) else {
            lock.unlock()
            return false
        }

        let cleanSender = LKRecallEntrySanitizer.sanitizeSender(senderName)
        let existingRecallDate = _recordsByID[cleanID]?.recalledTimestamp
        let record = LKRecallRecord(
            messageID: cleanID,
            conversationID: cleanConv,
            senderName: cleanSender,
            originalText: cleanText,
            sentTimestamp: sentTimestamp,
            recalledTimestamp: existingRecallDate
        )

        if _recordsByID[cleanID] == nil {
            _insertionOrder.append(cleanID)
        }
        _recordsByID[cleanID] = record
        purgeExpiredLocked(now: sentTimestamp)
        enforceCapacityLocked()
        let snapshot = orderedRecordsLocked()
        lock.unlock()

        persist(snapshot)
        return true
    }

    /// Marks an existing local snapshot as recalled. Returns the updated record if found.
    @discardableResult
    public func markRecalled(messageID: String, at recalledAt: Date = Date()) -> LKRecallRecord? {
        lock.lock()
        guard _isEnabled,
              let cleanID = LKRecallEntrySanitizer.sanitizeIdentifier(messageID),
              var record = _recordsByID[cleanID] else {
            lock.unlock()
            return nil
        }
        record.recalledTimestamp = recalledAt
        _recordsByID[cleanID] = record
        let snapshot = orderedRecordsLocked()
        lock.unlock()

        persist(snapshot)
        return record
    }

    /// `RecallBadgeProviding` read-only lookup: returns badge info strictly when enabled AND recalled.
    public func badgeInfo(forMessageID messageID: String) -> RecallBadgeInfo? {
        lock.lock()
        defer { lock.unlock() }
        guard _isEnabled,
              let record = _recordsByID[messageID],
              record.isRecalled else {
            return nil
        }
        return record.asBadgeInfo()
    }

    public func recalledEntries(conversationID: String? = nil) -> [LKRecallRecord] {
        lock.lock()
        defer { lock.unlock() }
        let ordered = orderedRecordsLocked().filter(\.isRecalled)
        guard let conversationID, !conversationID.isEmpty else {
            return ordered
        }
        return ordered.filter { $0.conversationID == conversationID }
    }

    @discardableResult
    public func purgeExpired(now: Date = Date()) -> Int {
        lock.lock()
        let removed = purgeExpiredLocked(now: now)
        let snapshot = orderedRecordsLocked()
        lock.unlock()
        if removed > 0 {
            persist(snapshot)
        }
        return removed
    }

    /// Deletes all in-memory and on-disk recall vault entries immediately.
    public func clearAll() {
        lock.lock()
        _recordsByID.removeAll()
        _insertionOrder.removeAll()
        let url = storageURL
        lock.unlock()
        if let url {
            try? FileManager.default.removeItem(at: url)
        }
    }

    // MARK: - Internal Locked Helpers

    private func orderedRecordsLocked() -> [LKRecallRecord] {
        _insertionOrder.compactMap { _recordsByID[$0] }
    }

    @discardableResult
    private func purgeExpiredLocked(now: Date) -> Int {
        let cutoff = now.addingTimeInterval(-Double(_settings.retentionDays) * 86_400.0)
        var keptOrder: [String] = []
        keptOrder.reserveCapacity(_insertionOrder.count)
        var removed = 0
        for id in _insertionOrder {
            guard let rec = _recordsByID[id] else { continue }
            let refDate = rec.recalledTimestamp ?? rec.sentTimestamp
            if refDate < cutoff {
                _recordsByID.removeValue(forKey: id)
                removed += 1
            } else {
                keptOrder.append(id)
            }
        }
        _insertionOrder = keptOrder
        return removed
    }

    private func enforceCapacityLocked() {
        let cap = _settings.maxEntries
        while _insertionOrder.count > cap {
            let evictedID = _insertionOrder.removeFirst()
            _recordsByID.removeValue(forKey: evictedID)
        }
    }

    private func loadFromDiskLocked() {
        guard let url = storageURL,
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([LKRecallRecord].self, from: data) else {
            return
        }
        for rec in decoded {
            if _recordsByID[rec.messageID] == nil {
                _insertionOrder.append(rec.messageID)
            }
            _recordsByID[rec.messageID] = rec
        }
        enforceCapacityLocked()
    }

    private func persist(_ records: [LKRecallRecord]) {
        guard let url = storageURL else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(records) else { return }
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var mutableDir = dir
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutableDir.setResourceValues(values)
        #if os(iOS)
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try? data.write(to: url, options: .atomic)
        #endif
    }

    private static func defaultStorageURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let dir = appSupport.appendingPathComponent("LuminaKit", isDirectory: true)
        return dir.appendingPathComponent("recall_vault.json")
    }
}
