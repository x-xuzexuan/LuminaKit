import Foundation

/// Explicit 6-Scope router isolating Home, Messages, Chat Room, Self Profile, Others' Profile, and passthrough scenes.
/// Allows custom user wallpapers across Home, Messages, Chat Room, Self Profile, AND Others' Profile,
/// while keeping Self Profile chrome customization strictly isolated from Others' Profile.
public enum SceneScope: String, Codable, Equatable, CaseIterable, Sendable {
    case homeFeed
    case messages
    case chatRoom
    case profileSelf
    case profileOther
    case other
}

public struct SceneContextState: Equatable, Sendable {
    public let scope: SceneScope
    public let activeConversationID: String?
    public let updatedAt: Date

    public init(scope: SceneScope, activeConversationID: String? = nil, updatedAt: Date = Date()) {
        self.scope = scope
        self.activeConversationID = scope == .chatRoom ? activeConversationID : nil
        self.updatedAt = updatedAt
    }
}

public final class SceneContextRouter: @unchecked Sendable {
    private let lock = NSLock()
    private var _state: SceneContextState
    private var observers: [UUID: @Sendable (SceneContextState) -> Void] = [:]

    public init(initialScope: SceneScope = .other, activeConversationID: String? = nil) {
        self._state = SceneContextState(
            scope: initialScope,
            activeConversationID: activeConversationID
        )
    }

    public var currentState: SceneContextState {
        lock.lock()
        defer { lock.unlock() }
        return _state
    }

    public var currentScope: SceneScope {
        currentState.scope
    }

    @discardableResult
    public func update(
        scope: SceneScope,
        conversationID: String? = nil,
        at timestamp: Date = Date()
    ) -> SceneContextState {
        let next = SceneContextState(
            scope: scope,
            activeConversationID: conversationID,
            updatedAt: timestamp
        )
        let snapshotObservers: [@Sendable (SceneContextState) -> Void]
        lock.lock()
        _state = next
        snapshotObservers = Array(observers.values)
        lock.unlock()

        for observer in snapshotObservers {
            observer(next)
        }
        return next
    }

    public func isViewingConversation(_ conversationID: String) -> Bool {
        let state = currentState
        return state.scope == .chatRoom && state.activeConversationID == conversationID
    }

    @discardableResult
    public func addObserver(_ handler: @escaping @Sendable (SceneContextState) -> Void) -> UUID {
        let id = UUID()
        lock.lock()
        observers[id] = handler
        lock.unlock()
        return id
    }

    public func removeObserver(_ id: UUID) {
        lock.lock()
        observers.removeValue(forKey: id)
        lock.unlock()
    }
}
