import Foundation

public struct DMNotificationPayload: Equatable, Sendable {
    public let id: String
    public let conversationID: String
    public let senderName: String
    public let messagePreview: String
    public let timestampText: String
    public let avatarSeed: String
    public let receivedAt: TimeInterval

    public init(
        id: String,
        conversationID: String,
        senderName: String,
        messagePreview: String,
        timestampText: String = "现在",
        avatarSeed: String = "default",
        receivedAt: TimeInterval
    ) {
        self.id = id
        self.conversationID = conversationID
        self.senderName = senderName
        self.messagePreview = messagePreview
        self.timestampText = timestampText
        self.avatarSeed = avatarSeed
        self.receivedAt = receivedAt
    }

    public func displayedPreview(showMessagePreview: Bool) -> String {
        showMessagePreview ? messagePreview : "收到一条新私信"
    }
}

public enum DMQueueState: Equatable, Sendable {
    case idle
    case showing(active: DMNotificationPayload, shownAt: TimeInterval)
    case suspendedForChat(activeConversationID: String)
    case pendingResume(head: DMNotificationPayload, resumeAt: TimeInterval)
}

public enum DMQueueAction: Equatable, Sendable {
    case presentNow(DMNotificationPayload)
    case collapseAndRebloomSameConversation(DMNotificationPayload)
    case enqueuedSilently(queueCount: Int)
    case transitionToNext(DMNotificationPayload)
    case scheduleResumeHead(DMNotificationPayload, delay: TimeInterval)
    case dismissCurrent
    case noop
}

/// Single-card foreground DM notification queue with short FIFO buffering and deterministic chat suspension.
public final class DMNotificationQueue: @unchecked Sendable {
    private let lock = NSLock()
    private var _state: DMQueueState = .idle
    private var _pendingFIFO: [DMNotificationPayload] = []
    private var _tuning: MotionTuningParameters

    public init(tuning: MotionTuningParameters = .m1InitialDefaults) {
        self._tuning = tuning.clamped()
    }

    public var state: DMQueueState {
        lock.lock()
        defer { lock.unlock() }
        return _state
    }

    public var pendingQueue: [DMNotificationPayload] {
        lock.lock()
        defer { lock.unlock() }
        return _pendingFIFO
    }

    public var tuning: MotionTuningParameters {
        lock.lock()
        defer { lock.unlock() }
        return _tuning
    }

    public func updateTuning(_ newTuning: MotionTuningParameters) {
        lock.lock()
        _tuning = newTuning.clamped()
        lock.unlock()
    }

    @discardableResult
    public func enqueue(_ payload: DMNotificationPayload, now: TimeInterval) -> DMQueueAction {
        lock.lock()
        defer { lock.unlock() }

        pruneExpiredLocked(now: now)

        switch _state {
        case .idle:
            _state = .showing(active: payload, shownAt: now)
            return .presentNow(payload)

        case .showing(let active, _):
            if payload.conversationID == active.conversationID {
                _state = .showing(active: payload, shownAt: now)
                return .collapseAndRebloomSameConversation(payload)
            } else {
                enqueueOrCoalesceLocked(payload)
                return .enqueuedSilently(queueCount: _pendingFIFO.count)
            }

        case .suspendedForChat(let activeChatID):
            if payload.conversationID == activeChatID {
                return .noop
            }
            enqueueOrCoalesceLocked(payload)
            return .enqueuedSilently(queueCount: _pendingFIFO.count)

        case .pendingResume(let head, let resumeAt):
            if payload.conversationID == head.conversationID {
                _state = .pendingResume(head: payload, resumeAt: resumeAt)
                return .enqueuedSilently(queueCount: _pendingFIFO.count)
            }
            enqueueOrCoalesceLocked(payload)
            return .enqueuedSilently(queueCount: _pendingFIFO.count)
        }
    }

    @discardableResult
    public func tick(now: TimeInterval) -> DMQueueAction {
        lock.lock()
        defer { lock.unlock() }

        pruneExpiredLocked(now: now)

        switch _state {
        case .idle, .suspendedForChat:
            return .noop

        case .pendingResume(let head, let resumeAt):
            if now - head.receivedAt > _tuning.queueTTL {
                if let next = _pendingFIFO.isEmpty ? nil : _pendingFIFO.removeFirst() {
                    _state = .showing(active: next, shownAt: now)
                    return .presentNow(next)
                } else {
                    _state = .idle
                    return .noop
                }
            }
            if now >= resumeAt {
                _state = .showing(active: head, shownAt: now)
                return .presentNow(head)
            }
            return .noop

        case .showing(_, let shownAt):
            let elapsed = now - shownAt
            if !_pendingFIFO.isEmpty && elapsed >= _tuning.minReadableDwell {
                let next = _pendingFIFO.removeFirst()
                _state = .showing(active: next, shownAt: now)
                return .transitionToNext(next)
            }
            if _pendingFIFO.isEmpty && elapsed >= _tuning.autoDismissDuration {
                _state = .idle
                return .dismissCurrent
            }
            return .noop
        }
    }

    /// Dismisses the currently displayed banner (e.g. swipe up or user dismiss button).
    /// When `advanceQueue` is true, immediately promotes the next non-expired queued conversation if present.
    @discardableResult
    public func dismissActive(now: TimeInterval, advanceQueue: Bool = true) -> DMQueueAction {
        lock.lock()
        defer { lock.unlock() }

        pruneExpiredLocked(now: now)

        guard case .showing = _state else {
            return .noop
        }

        if advanceQueue && !_pendingFIFO.isEmpty {
            let next = _pendingFIFO.removeFirst()
            _state = .showing(active: next, shownAt: now)
            return .transitionToNext(next)
        } else {
            _state = .idle
            return .dismissCurrent
        }
    }

    /// Tapping active banner A to expand floating chat explicitly suspends the queue.
    public func suspendForFloatingChat(conversationID: String) {
        lock.lock()
        defer { lock.unlock() }
        _state = .suspendedForChat(activeConversationID: conversationID)
    }

    /// Called once the floating chat window has finished collapsing back to the host UI.
    /// Purges TTL-expired items; if back on a confirmed safe allowlist scene, schedules only the head
    /// non-expired item after `chatExitResumeDelay` (default 0.25s). Non-allowlist exit discards queue.
    @discardableResult
    public func resumeAfterFloatingChatExit(
        now: TimeInterval,
        isSafeAllowlistScene: Bool
    ) -> DMQueueAction {
        lock.lock()
        defer { lock.unlock() }

        guard case .suspendedForChat = _state else {
            return .noop
        }

        pruneExpiredLocked(now: now)

        guard isSafeAllowlistScene else {
            _pendingFIFO.removeAll()
            _state = .idle
            return .noop
        }

        guard !_pendingFIFO.isEmpty else {
            _state = .idle
            return .noop
        }

        let head = _pendingFIFO.removeFirst()
        let delay = _tuning.chatExitResumeDelay
        _state = .pendingResume(head: head, resumeAt: now + delay)
        return .scheduleResumeHead(head, delay: delay)
    }

    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        _state = .idle
        _pendingFIFO.removeAll()
    }

    private func enqueueOrCoalesceLocked(_ payload: DMNotificationPayload) {
        if let existingIndex = _pendingFIFO.firstIndex(where: { $0.conversationID == payload.conversationID }) {
            _pendingFIFO[existingIndex] = payload
            return
        }
        _pendingFIFO.append(payload)
        let cap = max(1, _tuning.maxQueuedConversations)
        while _pendingFIFO.count > cap {
            _pendingFIFO.removeFirst()
        }
    }

    private func pruneExpiredLocked(now: TimeInterval) {
        let ttl = _tuning.queueTTL
        _pendingFIFO.removeAll { item in
            (now - item.receivedAt) > ttl
        }
    }
}
