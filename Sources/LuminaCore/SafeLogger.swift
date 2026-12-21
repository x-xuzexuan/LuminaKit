import Foundation

public enum SafeLogLevel: String, Codable, Equatable, Sendable {
    case debug
    case info
    case warning
    case error
}

public struct SafeLogEntry: Equatable, Sendable {
    public let timestamp: Date
    public let level: SafeLogLevel
    public let category: String
    public let message: String

    public init(timestamp: Date, level: SafeLogLevel, category: String, message: String) {
        self.timestamp = timestamp
        self.level = level
        self.category = category
        self.message = message
    }
}

/// In-memory ring-buffer diagnostic logger. Never transmits over network, never logs raw message content.
public final class SafeLogger: @unchecked Sendable {
    public static let shared = SafeLogger(capacity: 200)

    private let lock = NSLock()
    private let capacity: Int
    private var entries: [SafeLogEntry] = []

    public init(capacity: Int = 200) {
        self.capacity = max(16, capacity)
    }

    public func log(
        _ level: SafeLogLevel,
        category: String,
        _ message: String,
        timestamp: Date = Date()
    ) {
        lock.lock()
        entries.append(SafeLogEntry(timestamp: timestamp, level: level, category: category, message: message))
        if entries.count > capacity {
            entries.removeFirst(entries.count - capacity)
        }
        lock.unlock()
    }

    public func recentEntries(limit: Int? = nil) -> [SafeLogEntry] {
        lock.lock()
        defer { lock.unlock() }
        guard let limit, limit < entries.count else {
            return entries
        }
        return Array(entries.suffix(limit))
    }

    public func clear() {
        lock.lock()
        entries.removeAll()
        lock.unlock()
    }
}
