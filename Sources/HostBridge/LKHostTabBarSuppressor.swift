import Foundation
import CoreGraphics

/// Pure-Swift suppression policy deciding when the bound host tab bar MUST stay hidden and
/// touch-blocked versus restored.
///
/// Key rule: opening a fullscreen modal/pushed page (Camera, Search, Chat Room, etc.) hides
/// LuminaKit's floating dock overlay, NOT the host bar shield — otherwise dismissing Camera
/// flashes Douyin's native 5-slot bar (`首页 朋友 [+] 消息 我`) back onto screen for ~0.5–1.0s!
/// The host bar is only restored on kill-switch, dock disable, or unbound fail-safe.
public enum LKHostBarSuppressionPolicy {
    public static func shouldSuppressHostTabBar(
        masterEnabled: Bool,
        glassDockEnabled: Bool,
        isHostBarBound: Bool
    ) -> Bool {
        masterEnabled && glassDockEnabled && isHostBarBound
    }
}

/// Pure-Swift geometry filter identifying a host bar's center publish/camera button (`+`)
/// sitting strictly between the `朋友` and `消息` tab slots, so it can stay permanently disabled
/// even during brief aligned-touch windows for `首页 / 朋友 / 消息 / 我`.
public enum LKCenterControlFilter {
    public static func isStrictlyBetweenFriendsAndMessages(
        controlMidX: CGFloat,
        friendsCenterX: CGFloat,
        messagesCenterX: CGFloat,
        inset: CGFloat = 18
    ) -> Bool {
        guard messagesCenterX > friendsCenterX + inset * 2 else { return false }
        return controlMidX > friendsCenterX + inset && controlMidX < messagesCenterX - inset
    }
}

/// Pure-Swift desired-visibility signal captured from the host tab bar's original setters
/// before suppression locks it invisible. Lets the floating Liquid Glass dock mirror Douyin's
/// own show/hide transitions without brittle per-panel blacklists.
public struct LKHostBarDesiredVisibility: Equatable, Sendable {
    public var alpha: CGFloat
    public var hidden: Bool

    public init(alpha: CGFloat, hidden: Bool) {
        self.alpha = alpha
        self.hidden = hidden
    }

    public var isVisible: Bool {
        !hidden && alpha > 0.02
    }

    public static let visible = LKHostBarDesiredVisibility(alpha: 1.0, hidden: false)
}

/// Pure-Swift decision selecting whether to mount the floating dock directly beside the host
/// tab bar (same Z-layer so pushed/modal sheets naturally cover it and swipe-back reveals it
/// smoothly) or fall back to window-level mounting.
public enum LKDockMountMode: Equatable, Sendable {
    case sameLayerAsHostBar
    case windowFallback
}

public enum LKDockHostContainerPlanner {
    public static func canHostSameLayerDock(
        containerSize: CGSize,
        windowSize: CGSize
    ) -> Bool {
        guard windowSize.width > 0, windowSize.height > 0 else { return false }
        return containerSize.width >= windowSize.width * 0.85
            && containerSize.height >= max(240, windowSize.height * 0.55)
    }

    public static func resolveMountMode(
        hasValidHostContainer: Bool,
        isHostBarInWindow: Bool
    ) -> LKDockMountMode {
        (hasValidHostContainer && isHostBarInWindow) ? .sameLayerAsHostBar : .windowFallback
    }

    /// Rejects outer navigation containers (`UILayoutContainerView` holding `UINavigationTransitionView`)
    /// so the dock can never float above pushed detail screens during swipe-back gestures.
    public static func isOuterNavigationContainer(
        hasNavigationTransitionChild: Bool
    ) -> Bool {
        hasNavigationTransitionChild
    }
}

/// Pure-Swift decision of which values a shielded host bar instance must carry.
public struct LKShieldTarget: Equatable, Sendable {
    public var alpha: CGFloat
    public var hidden: Bool
    public var interaction: Bool

    public static let locked = LKShieldTarget(alpha: 0.0, hidden: true, interaction: false)
    public static let alignedTouch = LKShieldTarget(
        alpha: LKTabBarAlignmentMath.invisibleTouchAliveAlpha,
        hidden: false,
        interaction: true
    )

    public static func resolve(isAlignedInstance: Bool) -> LKShieldTarget {
        isAlignedInstance ? .alignedTouch : .locked
    }
}

#if canImport(UIKit)
import UIKit
import ObjectiveC.runtime
import os.lock
import LuminaCore

@_silgen_name("object_getClass")
private func lk_rawObjectGetClass(_ obj: UnsafeRawPointer) -> UnsafeRawPointer?

@_silgen_name("class_getSuperclass")
private func lk_rawClassGetSuperclass(_ cls: UnsafeRawPointer) -> UnsafeRawPointer?

private typealias LKSetCGFloatIMP = @convention(c) (UnsafeRawPointer, Selector, CGFloat) -> Void
private typealias LKSetBoolIMP = @convention(c) (UnsafeRawPointer, Selector, Bool) -> Void
private typealias LKHitTestIMP = @convention(c) (UnsafeRawPointer, Selector, CGPoint, UnsafeRawPointer?) -> UnsafeRawPointer?

private struct LKClassOrigIMPs {
    var setAlpha: LKSetCGFloatIMP?
    var setHidden: LKSetBoolIMP?
    var setUserInteractionEnabled: LKSetBoolIMP?
    var hitTest: LKHitTestIMP?
    var didMoveToWindow: (@convention(c) (UnsafeRawPointer, Selector) -> Void)?
    var layoutSubviews: (@convention(c) (UnsafeRawPointer, Selector) -> Void)?
}

/// Zero-ARC raw state read by plain `@convention(c)` method implementations installed on the single
/// host bar class. Class-level: EVERY instance of the shielded class is forced locked while suppressing
/// (host may recreate the bar per tab/page), except the single instance inside an aligned-touch window.
private final class LKShieldRawState: @unchecked Sendable {
    static let shared = LKShieldRawState()

    private let lock: UnsafeMutablePointer<os_unfair_lock_s>
    private var boundPtr: UnsafeRawPointer?
    private var alignedPtr: UnsafeRawPointer?
    private var isSuppressing = false
    private var bypassDepth = 0
    private var lastRequestedAlpha: CGFloat = 1.0
    private var lastRestoreAlpha: CGFloat = 1.0
    private var lastRequestedHidden = false
    private var lastRequestedInteraction = true
    private var lastNotifiedVisible: Bool?
    private var onDesiredVisibilityChanged: (@Sendable (Bool) -> Void)?
    private var origIMPs: [UInt: LKClassOrigIMPs] = [:]

    private init() {
        lock = UnsafeMutablePointer<os_unfair_lock_s>.allocate(capacity: 1)
        lock.initialize(to: os_unfair_lock_s())
    }

    func hasInstalled(classKey: UInt) -> Bool {
        os_unfair_lock_lock(lock)
        defer { os_unfair_lock_unlock(lock) }
        return origIMPs[classKey] != nil
    }

    func registerOrigIMPs(classKey: UInt, _ imps: LKClassOrigIMPs) {
        os_unfair_lock_lock(lock)
        origIMPs[classKey] = imps
        os_unfair_lock_unlock(lock)
    }

    func setActive(bound: UnsafeRawPointer?, aligned: UnsafeRawPointer?, suppressing: Bool) {
        os_unfair_lock_lock(lock)
        boundPtr = bound
        alignedPtr = aligned
        isSuppressing = suppressing
        os_unfair_lock_unlock(lock)
    }

    func setDesiredVisibilityHandler(_ handler: (@Sendable (Bool) -> Void)?) {
        os_unfair_lock_lock(lock)
        onDesiredVisibilityChanged = handler
        os_unfair_lock_unlock(lock)
    }

    func seedRequested(alpha: CGFloat, hidden: Bool, interaction: Bool) {
        os_unfair_lock_lock(lock)
        lastRequestedAlpha = alpha
        if alpha > 0.02 {
            lastRestoreAlpha = alpha
        }
        lastRequestedHidden = hidden
        lastRequestedInteraction = interaction
        lastNotifiedVisible = (!hidden && alpha > 0.02)
        os_unfair_lock_unlock(lock)
    }

    func snapshotDesiredVisibility() -> LKHostBarDesiredVisibility {
        os_unfair_lock_lock(lock)
        defer { os_unfair_lock_unlock(lock) }
        return LKHostBarDesiredVisibility(alpha: lastRequestedAlpha, hidden: lastRequestedHidden)
    }

    func snapshotRequested() -> (alpha: CGFloat, hidden: Bool, interaction: Bool) {
        os_unfair_lock_lock(lock)
        defer { os_unfair_lock_unlock(lock) }
        return (lastRestoreAlpha, lastRequestedHidden, lastRequestedInteraction)
    }

    func enterBypass() {
        os_unfair_lock_lock(lock)
        bypassDepth += 1
        os_unfair_lock_unlock(lock)
    }

    func leaveBypass() {
        os_unfair_lock_lock(lock)
        bypassDepth = max(0, bypassDepth - 1)
        os_unfair_lock_unlock(lock)
    }

    /// Must be called with the lock held.
    private func lookupOrigIMPLocked(for objPtr: UnsafeRawPointer) -> LKClassOrigIMPs? {
        var clsPtr = lk_rawObjectGetClass(objPtr)
        while let current = clsPtr {
            if let hit = origIMPs[UInt(bitPattern: current)] {
                return hit
            }
            clsPtr = lk_rawClassGetSuperclass(current)
        }
        return nil
    }

    func handleSetAlpha(_ objPtr: UnsafeRawPointer, _ sel: Selector, _ requested: CGFloat) {
        os_unfair_lock_lock(lock)
        let orig = lookupOrigIMPLocked(for: objPtr)?.setAlpha
        var value = requested
        var notifyVisible: Bool?
        var handler: (@Sendable (Bool) -> Void)?
        if isSuppressing && bypassDepth == 0 {
            if objPtr == boundPtr {
                lastRequestedAlpha = requested
                if requested > 0.02 {
                    lastRestoreAlpha = requested
                }
                let nextVisible = (!lastRequestedHidden && lastRequestedAlpha > 0.02)
                if lastNotifiedVisible != nextVisible {
                    lastNotifiedVisible = nextVisible
                    notifyVisible = nextVisible
                    handler = onDesiredVisibilityChanged
                }
            }
            value = (objPtr == alignedPtr) ? LKShieldTarget.alignedTouch.alpha : LKShieldTarget.locked.alpha
        }
        os_unfair_lock_unlock(lock)
        orig?(objPtr, sel, value)
        if let notifyVisible, let handler {
            handler(notifyVisible)
        }
    }

    func handleSetHidden(_ objPtr: UnsafeRawPointer, _ sel: Selector, _ requested: Bool) {
        os_unfair_lock_lock(lock)
        let orig = lookupOrigIMPLocked(for: objPtr)?.setHidden
        var value = requested
        var notifyVisible: Bool?
        var handler: (@Sendable (Bool) -> Void)?
        if isSuppressing && bypassDepth == 0 {
            if objPtr == boundPtr {
                lastRequestedHidden = requested
                let nextVisible = (!lastRequestedHidden && lastRequestedAlpha > 0.02)
                if lastNotifiedVisible != nextVisible {
                    lastNotifiedVisible = nextVisible
                    notifyVisible = nextVisible
                    handler = onDesiredVisibilityChanged
                }
            }
            value = (objPtr == alignedPtr) ? LKShieldTarget.alignedTouch.hidden : LKShieldTarget.locked.hidden
        }
        os_unfair_lock_unlock(lock)
        orig?(objPtr, sel, value)
        if let notifyVisible, let handler {
            handler(notifyVisible)
        }
    }

    func handleSetUserInteractionEnabled(_ objPtr: UnsafeRawPointer, _ sel: Selector, _ requested: Bool) {
        os_unfair_lock_lock(lock)
        let orig = lookupOrigIMPLocked(for: objPtr)?.setUserInteractionEnabled
        var value = requested
        if isSuppressing && bypassDepth == 0 {
            if objPtr == boundPtr {
                lastRequestedInteraction = requested
            }
            value = (objPtr == alignedPtr) ? LKShieldTarget.alignedTouch.interaction : LKShieldTarget.locked.interaction
        }
        os_unfair_lock_unlock(lock)
        orig?(objPtr, sel, value)
    }

    func handleHitTest(_ objPtr: UnsafeRawPointer, _ sel: Selector, _ point: CGPoint, _ eventPtr: UnsafeRawPointer?) -> UnsafeRawPointer? {
        os_unfair_lock_lock(lock)
        let block = isSuppressing && bypassDepth == 0 && objPtr != alignedPtr
        let orig = lookupOrigIMPLocked(for: objPtr)?.hitTest
        os_unfair_lock_unlock(lock)
        if block {
            return nil
        }
        return orig?(objPtr, sel, point, eventPtr)
    }

    private static let setAlphaSel = Selector(("setAlpha:"))
    private static let setHiddenSel = Selector(("setHidden:"))
    private static let setUESel = Selector(("setUserInteractionEnabled:"))

    func handleBarLifecycle(_ objPtr: UnsafeRawPointer, _ sel: Selector, isLayout: Bool) {
        os_unfair_lock_lock(lock)
        let imps = lookupOrigIMPLocked(for: objPtr)
        let orig = isLayout ? imps?.layoutSubviews : imps?.didMoveToWindow
        let shouldLock = isSuppressing && bypassDepth == 0 && objPtr != alignedPtr
        let setAlpha = imps?.setAlpha
        let setHidden = imps?.setHidden
        let setUE = imps?.setUserInteractionEnabled
        os_unfair_lock_unlock(lock)
        orig?(objPtr, sel)
        if shouldLock {
            setAlpha?(objPtr, Self.setAlphaSel, LKShieldTarget.locked.alpha)
            setHidden?(objPtr, Self.setHiddenSel, LKShieldTarget.locked.hidden)
            setUE?(objPtr, Self.setUESel, LKShieldTarget.locked.interaction)
        }
    }
}

private let lkShieldSetAlphaC: LKSetCGFloatIMP = { objPtr, sel, requested in
    LKShieldRawState.shared.handleSetAlpha(objPtr, sel, requested)
}

private let lkShieldSetHiddenC: LKSetBoolIMP = { objPtr, sel, requested in
    LKShieldRawState.shared.handleSetHidden(objPtr, sel, requested)
}

private let lkShieldSetUserInteractionC: LKSetBoolIMP = { objPtr, sel, requested in
    LKShieldRawState.shared.handleSetUserInteractionEnabled(objPtr, sel, requested)
}

private let lkShieldHitTestC: LKHitTestIMP = { objPtr, sel, point, eventPtr in
    LKShieldRawState.shared.handleHitTest(objPtr, sel, point, eventPtr)
}

private typealias LKVoidObjSelIMP = @convention(c) (UnsafeRawPointer, Selector) -> Void

private let lkShieldDidMoveToWindowC: LKVoidObjSelIMP = { objPtr, sel in
    LKShieldRawState.shared.handleBarLifecycle(objPtr, sel, isLayout: false)
}

private let lkShieldLayoutSubviewsC: LKVoidObjSelIMP = { objPtr, sel in
    LKShieldRawState.shared.handleBarLifecycle(objPtr, sel, isLayout: true)
}

/// Targeted, single-class Objective-C runtime shield that permanently suppresses the host tab bar view
/// (class-level, so recreated bar instances stay locked too) and its center `+` publish control while
/// LuminaKit's Liquid Glass dock is active. Zero private Apple APIs, zero global `UIView` mutation, zero ARC hooks.
/// Defense in depth: C-IMP setter hooks + synchronous layer KVO + a 0.25s guard tick (see lifecycle observer).
@MainActor
public final class LKHostTabBarSuppressor {
    public static let shared = LKHostTabBarSuppressor()

    public private(set) weak var suppressedBar: UIView?
    public private(set) weak var suppressedCenterControl: UIControl?
    public private(set) var isSuppressing: Bool = false
    public private(set) var isBlockingHitTest: Bool = false
    public private(set) var isInAlignedTouchWindow: Bool = false

    private let additionalBars = NSHashTable<UIView>.weakObjects()
    private let additionalCenterControls = NSHashTable<UIControl>.weakObjects()

    private var alignedWindowGeneration: Int = 0
    private var savedTransform: CGAffineTransform = .identity

    private var savedCenterAlpha: CGFloat = 1.0
    private var savedCenterHidden: Bool = false
    private var savedCenterInteraction: Bool = true

    private var barObservers: [NSKeyValueObservation] = []
    private var centerObservers: [NSKeyValueObservation] = []
    private var isEnforcing = false

    private init() {}

    public var onHostDesiredVisibilityChanged: ((Bool) -> Void)? {
        didSet {
            if onHostDesiredVisibilityChanged != nil {
                LKShieldRawState.shared.setDesiredVisibilityHandler { isVisible in
                    Task { @MainActor in
                        LKHostTabBarSuppressor.shared.onHostDesiredVisibilityChanged?(isVisible)
                    }
                }
            } else {
                LKShieldRawState.shared.setDesiredVisibilityHandler(nil)
            }
        }
    }

    public var hostDesiredVisibility: LKHostBarDesiredVisibility {
        LKShieldRawState.shared.snapshotDesiredVisibility()
    }

    public var diagnosticSummary: String {
        let extra = additionalBars.allObjects.count
        let desired = hostDesiredVisibility
        guard let bar = suppressedBar else {
            return "sup=\(isSuppressing ? 1 : 0)(bar=nil,extra=\(extra))"
        }
        let parentName = bar.superview.map { String(describing: type(of: $0)) } ?? "nil"
        return "sup=\(isSuppressing ? 1 : 0)(cls=\(String(describing: type(of: bar))),a=\(String(format: "%.2f", bar.alpha)),hid=\(bar.isHidden ? 1 : 0),la=\(String(format: "%.2f", bar.layer.opacity)),lhid=\(bar.layer.isHidden ? 1 : 0),reqA=\(String(format: "%.2f", desired.alpha)),reqH=\(desired.hidden ? 1 : 0),extra=\(extra),par=\(parentName))"
    }

    private static func pointer(of view: UIView) -> UnsafeRawPointer {
        UnsafeRawPointer(Unmanaged.passUnretained(view).toOpaque())
    }

    public func suppress(_ bar: UIView, blockHitTest: Bool) {
        if suppressedBar === bar && isInAlignedTouchWindow && blockHitTest {
            // Do not cancel an in-flight aligned tap mid-press; the window auto-relocks on expiry.
            keepCenterControlDisabled()
            return
        }
        if suppressedBar !== bar {
            if suppressedBar != nil {
                restore()
            }
            suppressedBar = bar
            savedTransform = bar.transform
            LKShieldRawState.shared.seedRequested(
                alpha: bar.alpha > 0.02 ? bar.alpha : 1.0,
                hidden: bar.isHidden,
                interaction: bar.isUserInteractionEnabled
            )
            observeBarLayer(bar)
        }

        installShieldIfNeeded(on: bar)
        isSuppressing = true
        isBlockingHitTest = blockHitTest
        let aligned: UnsafeRawPointer? = blockHitTest ? nil : Self.pointer(of: bar)
        LKShieldRawState.shared.setActive(bound: Self.pointer(of: bar), aligned: aligned, suppressing: true)
        applyTarget(to: bar, target: LKShieldTarget.resolve(isAlignedInstance: !blockHitTest))
        keepCenterControlDisabled()
    }

    /// Suppresses any duplicate/secondary host tab bar instances found in the window hierarchy
    /// (e.g. transition copies or per-tab recreated `AWENormalModeTabBar` views).
    public func suppressAdditionalBar(_ bar: UIView) {
        guard bar !== suppressedBar else { return }
        installShieldIfNeeded(on: bar)
        additionalBars.add(bar)
        guard isSuppressing else { return }
        applyTarget(to: bar, target: .locked)
    }

    public func suppressAdditionalCenterControl(_ control: UIControl?) {
        guard let control, control !== suppressedCenterControl else { return }
        additionalCenterControls.add(control)
        if isSuppressing {
            control.alpha = 0.0
            control.isHidden = true
            control.isUserInteractionEnabled = false
        }
    }

    private func applyTarget(to bar: UIView, target: LKShieldTarget) {
        withProgrammaticBypass {
            bar.alpha = target.alpha
            bar.isHidden = target.hidden
            bar.isUserInteractionEnabled = target.interaction
            if target == .locked {
                bar.layer.removeAnimation(forKey: "opacity")
                bar.layer.removeAnimation(forKey: "hidden")
                bar.layer.opacity = 0.0
                bar.layer.isHidden = true
            } else {
                bar.layer.opacity = Float(target.alpha)
                bar.layer.isHidden = target.hidden
            }
        }
    }

    // MARK: - Center `+` control

    /// Registers a center publish/camera `UIControl` (such as Douyin's `+` button sitting between
    /// `朋友` and `消息`) so it stays permanently hidden and unclickable EVEN during brief aligned-touch windows.
    public func registerCenterControlToSuppress(_ control: UIControl?) {
        if suppressedCenterControl === control {
            keepCenterControlDisabled()
            return
        }
        restoreCenterControl()
        guard let control else { return }
        suppressedCenterControl = control
        savedCenterAlpha = control.alpha > 0.02 ? control.alpha : 1.0
        savedCenterHidden = control.isHidden
        savedCenterInteraction = control.isUserInteractionEnabled
        observeCenterControl(control)
        keepCenterControlDisabled()
    }

    private func keepCenterControlDisabled() {
        guard isSuppressing else { return }
        isEnforcing = true
        if let control = suppressedCenterControl {
            if control.alpha != 0.0 || !control.isHidden || control.isUserInteractionEnabled {
                control.alpha = 0.0
                control.isHidden = true
                control.isUserInteractionEnabled = false
            }
        }
        for control in additionalCenterControls.allObjects {
            if control.alpha != 0.0 || !control.isHidden || control.isUserInteractionEnabled {
                control.alpha = 0.0
                control.isHidden = true
                control.isUserInteractionEnabled = false
            }
        }
        isEnforcing = false
    }

    private func restoreCenterControl() {
        centerObservers.removeAll()
        for control in additionalCenterControls.allObjects {
            control.alpha = 1.0
            control.isHidden = false
            control.isUserInteractionEnabled = true
        }
        additionalCenterControls.removeAllObjects()
        guard let control = suppressedCenterControl else { return }
        control.alpha = savedCenterAlpha
        control.isHidden = savedCenterHidden
        control.isUserInteractionEnabled = savedCenterInteraction
        suppressedCenterControl = nil
    }

    // MARK: - Synchronous KVO safety net (fires inside the host's own setter, before the next commit)

    private func observeBarLayer(_ bar: UIView) {
        barObservers.removeAll()
        let handler: @Sendable () -> Void = {
            guard Thread.isMainThread else { return }
            MainActor.assumeIsolated {
                LKHostTabBarSuppressor.shared.enforceFromObserver()
            }
        }
        barObservers = [
            bar.layer.observe(\.opacity, options: [.new]) { _, _ in handler() },
            bar.layer.observe(\.isHidden, options: [.new]) { _, _ in handler() },
        ]
    }

    private func observeCenterControl(_ control: UIControl) {
        centerObservers.removeAll()
        let handler: @Sendable () -> Void = {
            guard Thread.isMainThread else { return }
            MainActor.assumeIsolated {
                LKHostTabBarSuppressor.shared.enforceCenterFromObserver()
            }
        }
        centerObservers = [
            control.layer.observe(\.opacity, options: [.new]) { _, _ in handler() },
            control.layer.observe(\.isHidden, options: [.new]) { _, _ in handler() },
            control.observe(\.isUserInteractionEnabled, options: [.new]) { _, _ in handler() },
        ]
    }

    private func enforceFromObserver() {
        guard isSuppressing, !isEnforcing, let bar = suppressedBar else { return }
        let target = LKShieldTarget.resolve(isAlignedInstance: isInAlignedTouchWindow)
        guard bar.alpha != target.alpha || bar.isHidden != target.hidden || bar.layer.opacity != Float(target.alpha) || bar.layer.isHidden != target.hidden else { return }
        isEnforcing = true
        applyTarget(to: bar, target: target)
        isEnforcing = false
    }

    private func enforceCenterFromObserver() {
        guard !isEnforcing else { return }
        keepCenterControlDisabled()
    }

    // MARK: - Aligned-touch window

    /// Briefly unlocks the bound host bar at `alpha = 0.012` solely for a single coordinate-aligned
    /// hardware tap on one of our 4 capsule slots, keeping the center `+` button permanently disabled.
    public func beginAlignedTouchWindow(
        for bar: UIView,
        duration: TimeInterval = 0.55,
        onExpire: @escaping @MainActor () -> Void
    ) {
        if suppressedBar !== bar {
            suppress(bar, blockHitTest: true)
        }
        alignedWindowGeneration += 1
        let gen = alignedWindowGeneration
        isInAlignedTouchWindow = true
        isBlockingHitTest = false

        LKShieldRawState.shared.setActive(bound: Self.pointer(of: bar), aligned: Self.pointer(of: bar), suppressing: true)
        keepCenterControlDisabled()
        applyTarget(to: bar, target: .alignedTouch)

        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self, self.alignedWindowGeneration == gen else { return }
            self.endAlignedTouchWindow()
            onExpire()
        }
    }

    public func endAlignedTouchWindow() {
        alignedWindowGeneration += 1
        isInAlignedTouchWindow = false
        guard isSuppressing, let bar = suppressedBar else {
            LKShieldRawState.shared.setActive(bound: nil, aligned: nil, suppressing: false)
            return
        }
        isBlockingHitTest = true
        LKShieldRawState.shared.setActive(bound: Self.pointer(of: bar), aligned: nil, suppressing: true)
        withProgrammaticBypass {
            bar.transform = savedTransform
        }
        applyTarget(to: bar, target: .locked)
        keepCenterControlDisabled()
    }

    public func restore() {
        alignedWindowGeneration += 1
        isInAlignedTouchWindow = false
        let req = LKShieldRawState.shared.snapshotRequested()
        LKShieldRawState.shared.setActive(bound: nil, aligned: nil, suppressing: false)
        barObservers.removeAll()
        restoreCenterControl()

        let extraSnapshot = additionalBars.allObjects
        additionalBars.removeAllObjects()

        guard let bar = suppressedBar else {
            isSuppressing = false
            isBlockingHitTest = false
            withProgrammaticBypass {
                for extra in extraSnapshot {
                    extra.alpha = 1.0
                    extra.isHidden = false
                    extra.isUserInteractionEnabled = true
                    extra.layer.opacity = 1.0
                    extra.layer.isHidden = false
                }
            }
            return
        }
        let restoreAlpha = req.alpha > 0.02 ? req.alpha : 1.0
        let restoreTransform = savedTransform

        isSuppressing = false
        isBlockingHitTest = false
        suppressedBar = nil

        withProgrammaticBypass {
            bar.alpha = restoreAlpha
            bar.isHidden = req.hidden
            bar.isUserInteractionEnabled = req.interaction
            bar.layer.opacity = Float(restoreAlpha)
            bar.layer.isHidden = req.hidden
            bar.transform = restoreTransform
            for extra in extraSnapshot {
                extra.alpha = 1.0
                extra.isHidden = false
                extra.isUserInteractionEnabled = true
                extra.layer.opacity = 1.0
                extra.layer.isHidden = false
            }
        }
    }

    public func withProgrammaticBypass<R>(_ body: () -> R) -> R {
        LKShieldRawState.shared.enterBypass()
        defer { LKShieldRawState.shared.leaveBypass() }
        return body()
    }

    /// Re-enforces suppression if the host mutated state through a path the setter hooks cannot see.
    /// Returns `true` when the bound bar is gone/detached and a fresh hierarchy scan is needed.
    @discardableResult
    public func reinforceIfNeeded() -> Bool {
        guard isSuppressing else { return false }
        guard let bar = suppressedBar, bar.window != nil else {
            return true
        }
        keepCenterControlDisabled()
        for extra in additionalBars.allObjects where extra !== bar {
            if extra.alpha != 0.0 || !extra.isHidden || extra.isUserInteractionEnabled || extra.layer.opacity != 0.0 || !extra.layer.isHidden {
                applyTarget(to: extra, target: .locked)
            }
        }
        if isInAlignedTouchWindow { return false }
        let target = LKShieldTarget.locked
        if bar.alpha != target.alpha || bar.isHidden != target.hidden || bar.isUserInteractionEnabled != target.interaction || bar.layer.opacity != 0.0 || !bar.layer.isHidden {
            applyTarget(to: bar, target: target)
        }
        return false
    }

    // MARK: - Single-Class Pure C-IMP Installation

    /// KVO subclasses (`NSKVONotifying_*`) are dynamic and may vanish; always hook the real base host class
    /// (`AWENormalModeTabBar` when applicable) to prevent subclass double-hook recursion.
    private static func realClass(of bar: UIView) -> AnyClass {
        if let aweBarClass = NSClassFromString("AWENormalModeTabBar"), bar.isKind(of: aweBarClass) {
            return aweBarClass
        }
        var cls: AnyClass = type(of: bar)
        while String(cString: class_getName(cls)).hasPrefix("NSKVONotifying_"),
              let sup = class_getSuperclass(cls) {
            cls = sup
        }
        return cls
    }

    private func installShieldIfNeeded(on bar: UIView) {
        let barClass = Self.realClass(of: bar)
        let key = UInt(bitPattern: ObjectIdentifier(barClass))
        guard barClass !== UIView.self, !LKShieldRawState.shared.hasInstalled(classKey: key) else {
            return
        }

        var orig = LKClassOrigIMPs()

        let alphaSel = #selector(setter: UIView.alpha)
        if let m = class_getInstanceMethod(barClass, alphaSel), let enc = method_getTypeEncoding(m) {
            orig.setAlpha = unsafeBitCast(method_getImplementation(m), to: LKSetCGFloatIMP.self)
            let newIMP = unsafeBitCast(lkShieldSetAlphaC, to: IMP.self)
            if !class_addMethod(barClass, alphaSel, newIMP, enc) {
                method_setImplementation(m, newIMP)
            }
        }

        let hiddenSel = #selector(setter: UIView.isHidden)
        if let m = class_getInstanceMethod(barClass, hiddenSel), let enc = method_getTypeEncoding(m) {
            orig.setHidden = unsafeBitCast(method_getImplementation(m), to: LKSetBoolIMP.self)
            let newIMP = unsafeBitCast(lkShieldSetHiddenC, to: IMP.self)
            if !class_addMethod(barClass, hiddenSel, newIMP, enc) {
                method_setImplementation(m, newIMP)
            }
        }

        let ueSel = #selector(setter: UIView.isUserInteractionEnabled)
        if let m = class_getInstanceMethod(barClass, ueSel), let enc = method_getTypeEncoding(m) {
            orig.setUserInteractionEnabled = unsafeBitCast(method_getImplementation(m), to: LKSetBoolIMP.self)
            let newIMP = unsafeBitCast(lkShieldSetUserInteractionC, to: IMP.self)
            if !class_addMethod(barClass, ueSel, newIMP, enc) {
                method_setImplementation(m, newIMP)
            }
        }

        let hitSel = #selector(UIView.hitTest(_:with:))
        if let m = class_getInstanceMethod(barClass, hitSel), let enc = method_getTypeEncoding(m) {
            orig.hitTest = unsafeBitCast(method_getImplementation(m), to: LKHitTestIMP.self)
            let newIMP = unsafeBitCast(lkShieldHitTestC, to: IMP.self)
            if !class_addMethod(barClass, hitSel, newIMP, enc) {
                method_setImplementation(m, newIMP)
            }
        }

        let moveSel = #selector(UIView.didMoveToWindow)
        if let m = class_getInstanceMethod(barClass, moveSel), let enc = method_getTypeEncoding(m) {
            orig.didMoveToWindow = unsafeBitCast(method_getImplementation(m), to: LKVoidObjSelIMP.self)
            let newIMP = unsafeBitCast(lkShieldDidMoveToWindowC, to: IMP.self)
            if !class_addMethod(barClass, moveSel, newIMP, enc) {
                method_setImplementation(m, newIMP)
            }
        }

        let layoutSel = #selector(UIView.layoutSubviews)
        if let m = class_getInstanceMethod(barClass, layoutSel), let enc = method_getTypeEncoding(m) {
            orig.layoutSubviews = unsafeBitCast(method_getImplementation(m), to: LKVoidObjSelIMP.self)
            let newIMP = unsafeBitCast(lkShieldLayoutSubviewsC, to: IMP.self)
            if !class_addMethod(barClass, layoutSel, newIMP, enc) {
                method_setImplementation(m, newIMP)
            }
        }

        LKShieldRawState.shared.registerOrigIMPs(classKey: key, orig)
    }
}
#endif
