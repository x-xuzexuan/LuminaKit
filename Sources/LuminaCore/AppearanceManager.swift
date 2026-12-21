import Foundation

public enum ResolvedInterfaceStyle: String, Codable, Equatable, CaseIterable, Sendable {
    case light
    case dark
}

public final class AppearanceManager: @unchecked Sendable {
    private let lock = NSLock()
    private var _mode: AppearanceMode
    private var _systemStyle: ResolvedInterfaceStyle
    private var observers: [UUID: @Sendable (ResolvedInterfaceStyle) -> Void] = [:]

    public init(
        mode: AppearanceMode = .system,
        systemStyle: ResolvedInterfaceStyle = .dark
    ) {
        self._mode = mode
        self._systemStyle = systemStyle
    }

    public var mode: AppearanceMode {
        lock.lock()
        defer { lock.unlock() }
        return _mode
    }

    public var systemStyle: ResolvedInterfaceStyle {
        lock.lock()
        defer { lock.unlock() }
        return _systemStyle
    }

    public var resolvedStyle: ResolvedInterfaceStyle {
        lock.lock()
        defer { lock.unlock() }
        return Self.resolve(mode: _mode, systemStyle: _systemStyle)
    }

    public static func resolve(
        mode: AppearanceMode,
        systemStyle: ResolvedInterfaceStyle
    ) -> ResolvedInterfaceStyle {
        switch mode {
        case .system:
            return systemStyle
        case .light:
            return .light
        case .dark:
            return .dark
        }
    }

    public func updateMode(_ newMode: AppearanceMode) {
        let newResolved: ResolvedInterfaceStyle?
        let snapshotObservers: [@Sendable (ResolvedInterfaceStyle) -> Void]
        lock.lock()
        let oldResolved = Self.resolve(mode: _mode, systemStyle: _systemStyle)
        _mode = newMode
        let candidate = Self.resolve(mode: _mode, systemStyle: _systemStyle)
        newResolved = (candidate != oldResolved) ? candidate : nil
        snapshotObservers = Array(observers.values)
        lock.unlock()

        if let resolved = newResolved {
            for observer in snapshotObservers {
                observer(resolved)
            }
        }
    }

    public func updateSystemStyle(_ newSystemStyle: ResolvedInterfaceStyle) {
        let newResolved: ResolvedInterfaceStyle?
        let snapshotObservers: [@Sendable (ResolvedInterfaceStyle) -> Void]
        lock.lock()
        let oldResolved = Self.resolve(mode: _mode, systemStyle: _systemStyle)
        _systemStyle = newSystemStyle
        let candidate = Self.resolve(mode: _mode, systemStyle: _systemStyle)
        newResolved = (candidate != oldResolved) ? candidate : nil
        snapshotObservers = Array(observers.values)
        lock.unlock()

        if let resolved = newResolved {
            for observer in snapshotObservers {
                observer(resolved)
            }
        }
    }

    @discardableResult
    public func addObserver(_ handler: @escaping @Sendable (ResolvedInterfaceStyle) -> Void) -> UUID {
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
