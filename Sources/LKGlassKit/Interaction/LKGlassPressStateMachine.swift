import Foundation

public enum LKGlassPressPhase: String, Equatable, Sendable {
    case idle
    case pressedInside
    case pressedDraggedOutside
}

public enum LKGlassPressEvent: String, Equatable, Sendable {
    case touchDown
    case touchDragExit
    case touchDragEnter
    case touchUpInside
    case touchUpOutside
    case touchCancel
}

public enum LKPressVisualEffect: String, Equatable, Sendable {
    case none
    case swell
    case reboundCancel
    case reboundCommit
}

public struct LKGlassPressEffectCommand: Equatable, Sendable {
    public let visualEffect: LKPressVisualEffect
    public let shouldFireAction: Bool
    /// Strictly false when `tier == .nativeTier1` to eliminate double animations.
    public let useTier2Animator: Bool
    public let transactionID: UInt64

    public init(
        visualEffect: LKPressVisualEffect,
        shouldFireAction: Bool,
        useTier2Animator: Bool,
        transactionID: UInt64
    ) {
        self.visualEffect = visualEffect
        self.shouldFireAction = shouldFireAction
        self.useTier2Animator = useTier2Animator
        self.transactionID = transactionID
    }
}

/// Deterministic, single-fire button press state machine shared across all clickable Liquid Glass controls.
/// Strictly enforces:
/// - TouchDown responds immediately (never waits for touchUp).
/// - DragExit / TouchCancel / TouchUpOutside rebound cleanly with zero action fire.
/// - Transaction lock prevents duplicate action firing on rapid taps or stray touchUpInside events.
/// - Tier 1 native glass bypasses Tier 2 custom animations completely (XOR).
public final class LKGlassPressStateMachine: @unchecked Sendable {
    private let lock = NSLock()
    private var _tier: LKGlassInteractionTier
    private var _phase: LKGlassPressPhase = .idle
    private var _currentTransactionID: UInt64 = 0
    private var _lastFiredTransactionID: UInt64 = 0

    public init(tier: LKGlassInteractionTier) {
        self._tier = tier
    }

    public var tier: LKGlassInteractionTier {
        lock.lock()
        defer { lock.unlock() }
        return _tier
    }

    public var phase: LKGlassPressPhase {
        lock.lock()
        defer { lock.unlock() }
        return _phase
    }

    public func setTier(_ newTier: LKGlassInteractionTier) {
        lock.lock()
        _tier = newTier
        lock.unlock()
    }

    @discardableResult
    public func handle(_ event: LKGlassPressEvent) -> LKGlassPressEffectCommand {
        lock.lock()
        defer { lock.unlock() }

        let useTier2 = (_tier == .fallbackTier2)

        switch event {
        case .touchDown:
            _currentTransactionID &+= 1
            _phase = .pressedInside
            return LKGlassPressEffectCommand(
                visualEffect: useTier2 ? .swell : .none,
                shouldFireAction: false,
                useTier2Animator: useTier2,
                transactionID: _currentTransactionID
            )

        case .touchDragExit:
            guard _phase == .pressedInside else {
                return LKGlassPressEffectCommand(
                    visualEffect: .none,
                    shouldFireAction: false,
                    useTier2Animator: false,
                    transactionID: _currentTransactionID
                )
            }
            _phase = .pressedDraggedOutside
            return LKGlassPressEffectCommand(
                visualEffect: useTier2 ? .reboundCancel : .none,
                shouldFireAction: false,
                useTier2Animator: useTier2,
                transactionID: _currentTransactionID
            )

        case .touchDragEnter:
            guard _phase == .pressedDraggedOutside else {
                return LKGlassPressEffectCommand(
                    visualEffect: .none,
                    shouldFireAction: false,
                    useTier2Animator: false,
                    transactionID: _currentTransactionID
                )
            }
            _phase = .pressedInside
            return LKGlassPressEffectCommand(
                visualEffect: useTier2 ? .swell : .none,
                shouldFireAction: false,
                useTier2Animator: useTier2,
                transactionID: _currentTransactionID
            )

        case .touchUpInside:
            guard _phase == .pressedInside,
                  _currentTransactionID > 0,
                  _currentTransactionID != _lastFiredTransactionID else {
                _phase = .idle
                return LKGlassPressEffectCommand(
                    visualEffect: .none,
                    shouldFireAction: false,
                    useTier2Animator: false,
                    transactionID: _currentTransactionID
                )
            }
            _lastFiredTransactionID = _currentTransactionID
            _phase = .idle
            return LKGlassPressEffectCommand(
                visualEffect: useTier2 ? .reboundCommit : .none,
                shouldFireAction: true,
                useTier2Animator: useTier2,
                transactionID: _currentTransactionID
            )

        case .touchUpOutside, .touchCancel:
            let wasPressed = (_phase != .idle)
            _phase = .idle
            return LKGlassPressEffectCommand(
                visualEffect: (wasPressed && useTier2) ? .reboundCancel : .none,
                shouldFireAction: false,
                useTier2Animator: wasPressed && useTier2,
                transactionID: _currentTransactionID
            )
        }
    }
}
