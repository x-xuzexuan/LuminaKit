import Foundation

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

#if canImport(UIKit)
import UIKit
import ObjectiveC.runtime
import LuminaCore

/// Targeted, single-class Objective-C runtime shield that permanently suppresses the dynamically
/// bound host tab bar view while LuminaKit's Liquid Glass dock is active.
///
/// Clean-room & safety guarantees:
/// - Zero private Apple APIs, zero hardcoded host class names, zero mutation of `UIView` globally.
/// - Uses `class_addMethod` when a selector is inherited so ONLY the bound bar's class is guarded.
/// - Zero global `viewDidLayoutSubviews` overhead; zero timers.
/// - Instant zero-restart rollback via `restore()`: clears suppression and restores the host's
///   latest requested `alpha`, `isHidden`, `isUserInteractionEnabled`, and `transform`.
@MainActor
public final class LKHostTabBarSuppressor {
    public static let shared = LKHostTabBarSuppressor()

    public private(set) weak var suppressedBar: UIView?
    public private(set) var isSuppressing: Bool = false
    public private(set) var isBlockingHitTest: Bool = false
    public private(set) var isInAlignedTouchWindow: Bool = false

    private var installedClasses: Set<ObjectIdentifier> = []
    private var bypassDepth: Int = 0
    private var alignedWindowGeneration: Int = 0

    // Latest values requested by the host (restored cleanly on rollback).
    private var lastRequestedAlpha: CGFloat = 1.0
    private var lastRequestedHidden: Bool = false
    private var lastRequestedInteraction: Bool = true
    private var savedTransform: CGAffineTransform = .identity

    private init() {}

    public func suppress(_ bar: UIView, blockHitTest: Bool) {
        if suppressedBar === bar && isInAlignedTouchWindow && blockHitTest {
            // Do not cancel an in-flight aligned tap mid-press; the window auto-relocks on expiry.
            return
        }
        if suppressedBar !== bar {
            // Release any prior bar before binding a new one.
            if suppressedBar != nil {
                restore()
            }
            suppressedBar = bar
            lastRequestedAlpha = bar.alpha > 0.02 ? bar.alpha : 1.0
            lastRequestedHidden = bar.isHidden
            lastRequestedInteraction = bar.isUserInteractionEnabled
            savedTransform = bar.transform
        }

        installShieldIfNeeded(on: type(of: bar))
        isSuppressing = true
        isBlockingHitTest = blockHitTest

        let targetAlpha: CGFloat = blockHitTest ? 0.0 : LKTabBarAlignmentMath.invisibleTouchAliveAlpha
        let targetHidden: Bool = blockHitTest
        let targetInteraction: Bool = !blockHitTest

        withProgrammaticBypass {
            bar.alpha = targetAlpha
            bar.isHidden = targetHidden
            bar.isUserInteractionEnabled = targetInteraction
        }
    }

    /// Briefly unlocks the bound host bar at `alpha = 0.011` solely for a single coordinate-aligned
    /// hardware tap on one of our 4 capsule slots, then automatically relocks (`a=0, hid=1, ue=0, blk=1`).
    public func beginAlignedTouchWindow(for bar: UIView, duration: TimeInterval = 0.55, onExpire: @escaping @MainActor () -> Void) {
        if suppressedBar !== bar {
            suppress(bar, blockHitTest: true)
        }
        alignedWindowGeneration += 1
        let gen = alignedWindowGeneration
        isInAlignedTouchWindow = true
        isBlockingHitTest = false

        withProgrammaticBypass {
            bar.alpha = LKTabBarAlignmentMath.invisibleTouchAliveAlpha
            bar.isHidden = false
            bar.isUserInteractionEnabled = true
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self, self.alignedWindowGeneration == gen else { return }
            self.endAlignedTouchWindow()
            onExpire()
        }
    }

    public func endAlignedTouchWindow() {
        alignedWindowGeneration += 1
        isInAlignedTouchWindow = false
        guard isSuppressing, let bar = suppressedBar else { return }
        isBlockingHitTest = true
        withProgrammaticBypass {
            bar.alpha = 0.0
            bar.isHidden = true
            bar.isUserInteractionEnabled = false
            bar.transform = savedTransform
        }
    }

    public func restore() {
        alignedWindowGeneration += 1
        isInAlignedTouchWindow = false
        guard let bar = suppressedBar else {
            isSuppressing = false
            isBlockingHitTest = false
            return
        }
        let restoreAlpha = lastRequestedAlpha > 0.02 ? lastRequestedAlpha : 1.0
        let restoreHidden = lastRequestedHidden
        let restoreInteraction = lastRequestedInteraction
        let restoreTransform = savedTransform

        isSuppressing = false
        isBlockingHitTest = false
        suppressedBar = nil

        withProgrammaticBypass {
            bar.alpha = restoreAlpha
            bar.isHidden = restoreHidden
            bar.isUserInteractionEnabled = restoreInteraction
            bar.transform = restoreTransform
        }
    }

    public func withProgrammaticBypass<R>(_ body: () -> R) -> R {
        bypassDepth += 1
        defer { bypassDepth = max(0, bypassDepth - 1) }
        return body()
    }

    /// Re-enforces suppression directly if the host mutated its layer or replaced state externally.
    public func reinforceIfNeeded() {
        guard isSuppressing, !isInAlignedTouchWindow, let bar = suppressedBar else { return }
        let targetAlpha: CGFloat = isBlockingHitTest ? 0.0 : LKTabBarAlignmentMath.invisibleTouchAliveAlpha
        let targetHidden: Bool = isBlockingHitTest
        let targetInteraction: Bool = !isBlockingHitTest
        if bar.alpha != targetAlpha || bar.isHidden != targetHidden || bar.isUserInteractionEnabled != targetInteraction {
            withProgrammaticBypass {
                bar.alpha = targetAlpha
                bar.isHidden = targetHidden
                bar.isUserInteractionEnabled = targetInteraction
            }
        }
    }

    // MARK: - Runtime Interception Hooks (Main Thread Only)

    fileprivate func interceptAlpha(_ requested: CGFloat, for view: UIView) -> CGFloat? {
        guard isSuppressing, bypassDepth == 0, view === suppressedBar else {
            return nil
        }
        if requested > 0.02 {
            lastRequestedAlpha = requested
        }
        return isBlockingHitTest ? 0.0 : LKTabBarAlignmentMath.invisibleTouchAliveAlpha
    }

    fileprivate func interceptHidden(_ requested: Bool, for view: UIView) -> Bool? {
        guard isSuppressing, bypassDepth == 0, view === suppressedBar else {
            return nil
        }
        lastRequestedHidden = requested
        return isBlockingHitTest
    }

    fileprivate func interceptUserInteractionEnabled(_ requested: Bool, for view: UIView) -> Bool? {
        guard isSuppressing, bypassDepth == 0, view === suppressedBar else {
            return nil
        }
        lastRequestedInteraction = requested
        return !isBlockingHitTest
    }

    fileprivate func shouldBlockHitTest(on view: UIView) -> Bool {
        guard isSuppressing, isBlockingHitTest, bypassDepth == 0, view === suppressedBar else {
            return false
        }
        return true
    }

    // MARK: - Single-Class Guarded Method Installation

    private func installShieldIfNeeded(on barClass: AnyClass) {
        let key = ObjectIdentifier(barClass)
        guard !installedClasses.contains(key) else { return }
        // Never mutate base UIView globally; only guard the concrete host bar subclass.
        guard barClass !== UIView.self else { return }
        installedClasses.insert(key)

        installSetAlpha(on: barClass)
        installSetHidden(on: barClass)
        installSetUserInteractionEnabled(on: barClass)
        installHitTest(on: barClass)
    }

    private func installSetAlpha(on barClass: AnyClass) {
        let sel = #selector(setter: UIView.alpha)
        guard let method = class_getInstanceMethod(barClass, sel),
              let encoding = method_getTypeEncoding(method) else { return }
        typealias SetCGFloatIMP = @convention(c) (AnyObject, Selector, CGFloat) -> Void
        let orig = unsafeBitCast(method_getImplementation(method), to: SetCGFloatIMP.self)

        let block: @convention(block) (UIView, CGFloat) -> Void = { view, requested in
            if Thread.isMainThread {
                let forced = MainActor.assumeIsolated {
                    LKHostTabBarSuppressor.shared.interceptAlpha(requested, for: view)
                }
                if let forced {
                    orig(view, sel, forced)
                    return
                }
            }
            orig(view, sel, requested)
        }
        let newIMP = imp_implementationWithBlock(block as Any)
        if !class_addMethod(barClass, sel, newIMP, encoding) {
            method_setImplementation(method, newIMP)
        }
    }

    private func installSetHidden(on barClass: AnyClass) {
        let sel = #selector(setter: UIView.isHidden)
        guard let method = class_getInstanceMethod(barClass, sel),
              let encoding = method_getTypeEncoding(method) else { return }
        typealias SetBoolIMP = @convention(c) (AnyObject, Selector, Bool) -> Void
        let orig = unsafeBitCast(method_getImplementation(method), to: SetBoolIMP.self)

        let block: @convention(block) (UIView, Bool) -> Void = { view, requested in
            if Thread.isMainThread {
                let forced = MainActor.assumeIsolated {
                    LKHostTabBarSuppressor.shared.interceptHidden(requested, for: view)
                }
                if let forced {
                    orig(view, sel, forced)
                    return
                }
            }
            orig(view, sel, requested)
        }
        let newIMP = imp_implementationWithBlock(block as Any)
        if !class_addMethod(barClass, sel, newIMP, encoding) {
            method_setImplementation(method, newIMP)
        }
    }

    private func installSetUserInteractionEnabled(on barClass: AnyClass) {
        let sel = #selector(setter: UIView.isUserInteractionEnabled)
        guard let method = class_getInstanceMethod(barClass, sel),
              let encoding = method_getTypeEncoding(method) else { return }
        typealias SetBoolIMP = @convention(c) (AnyObject, Selector, Bool) -> Void
        let orig = unsafeBitCast(method_getImplementation(method), to: SetBoolIMP.self)

        let block: @convention(block) (UIView, Bool) -> Void = { view, requested in
            if Thread.isMainThread {
                let forced = MainActor.assumeIsolated {
                    LKHostTabBarSuppressor.shared.interceptUserInteractionEnabled(requested, for: view)
                }
                if let forced {
                    orig(view, sel, forced)
                    return
                }
            }
            orig(view, sel, requested)
        }
        let newIMP = imp_implementationWithBlock(block as Any)
        if !class_addMethod(barClass, sel, newIMP, encoding) {
            method_setImplementation(method, newIMP)
        }
    }

    private func installHitTest(on barClass: AnyClass) {
        let sel = #selector(UIView.hitTest(_:with:))
        guard let method = class_getInstanceMethod(barClass, sel),
              let encoding = method_getTypeEncoding(method) else { return }
        typealias HitTestIMP = @convention(c) (AnyObject, Selector, CGPoint, UIEvent?) -> UIView?
        let orig = unsafeBitCast(method_getImplementation(method), to: HitTestIMP.self)

        let block: @convention(block) (UIView, CGPoint, UIEvent?) -> UIView? = { view, point, event in
            if Thread.isMainThread {
                let blocked = MainActor.assumeIsolated {
                    LKHostTabBarSuppressor.shared.shouldBlockHitTest(on: view)
                }
                if blocked {
                    return nil
                }
            }
            return orig(view, sel, point, event)
        }
        let newIMP = imp_implementationWithBlock(block as Any)
        if !class_addMethod(barClass, sel, newIMP, encoding) {
            method_setImplementation(method, newIMP)
        }
    }
}
#endif
