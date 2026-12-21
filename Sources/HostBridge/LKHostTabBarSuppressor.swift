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
}

/// Zero-ARC, zero-`MainActor.assumeIsolated`, `os_unfair_lock`-protected raw state read by
/// plain `@convention(c)` method implementations installed on the single host bar subclass.
///
/// Using pure C function pointers with `UnsafeRawPointer` eliminates `imp_implementationWithBlock`
/// heap trampolines, avoids `objc_retain` during `dealloc`, and cannot trap Swift 6 executor checks.
private final class LKShieldRawState: @unchecked Sendable {
    static let shared = LKShieldRawState()

    private var lock = os_unfair_lock_s()
    private var barPtr: UnsafeRawPointer?
    private var isSuppressing = false
    private var isBlockingHitTest = false
    private var bypassDepth = 0
    private var lastRequestedAlpha: CGFloat = 1.0
    private var lastRequestedHidden = false
    private var lastRequestedInteraction = true
    private var origIMPs: [UInt: LKClassOrigIMPs] = [:]

    func hasInstalled(classKey: UInt) -> Bool {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        return origIMPs[classKey] != nil
    }

    func registerOrigIMPs(classKey: UInt, _ imps: LKClassOrigIMPs) {
        os_unfair_lock_lock(&lock)
        origIMPs[classKey] = imps
        os_unfair_lock_unlock(&lock)
    }

    func setActive(barPtr: UnsafeRawPointer?, suppressing: Bool, blockingHitTest: Bool) {
        os_unfair_lock_lock(&lock)
        self.barPtr = barPtr
        self.isSuppressing = suppressing
        self.isBlockingHitTest = blockingHitTest
        os_unfair_lock_unlock(&lock)
    }

    func seedRequested(alpha: CGFloat, hidden: Bool, interaction: Bool) {
        os_unfair_lock_lock(&lock)
        self.lastRequestedAlpha = alpha
        self.lastRequestedHidden = hidden
        self.lastRequestedInteraction = interaction
        os_unfair_lock_unlock(&lock)
    }

    func snapshotRequested() -> (alpha: CGFloat, hidden: Bool, interaction: Bool) {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        return (lastRequestedAlpha, lastRequestedHidden, lastRequestedInteraction)
    }

    func enterBypass() {
        os_unfair_lock_lock(&lock)
        bypassDepth += 1
        os_unfair_lock_unlock(&lock)
    }

    func leaveBypass() {
        os_unfair_lock_lock(&lock)
        bypassDepth = max(0, bypassDepth - 1)
        os_unfair_lock_unlock(&lock)
    }

    private func lookupOrigIMP(for objPtr: UnsafeRawPointer) -> LKClassOrigIMPs? {
        var clsPtr = lk_rawObjectGetClass(objPtr)
        while let current = clsPtr {
            let key = UInt(bitPattern: current)
            if let hit = origIMPs[key] {
                return hit
            }
            clsPtr = lk_rawClassGetSuperclass(current)
        }
        return nil
    }

    func handleSetAlpha(_ objPtr: UnsafeRawPointer, _ sel: Selector, _ requested: CGFloat) {
        os_unfair_lock_lock(&lock)
        let orig = lookupOrigIMP(for: objPtr)?.setAlpha
        var valueToPass = requested
        if isSuppressing && bypassDepth == 0 && objPtr == barPtr {
            if requested > 0.02 {
                lastRequestedAlpha = requested
            }
            valueToPass = isBlockingHitTest ? 0.0 : LKTabBarAlignmentMath.invisibleTouchAliveAlpha
        }
        os_unfair_lock_unlock(&lock)
        orig?(objPtr, sel, valueToPass)
    }

    func handleSetHidden(_ objPtr: UnsafeRawPointer, _ sel: Selector, _ requested: Bool) {
        os_unfair_lock_lock(&lock)
        let orig = lookupOrigIMP(for: objPtr)?.setHidden
        var valueToPass = requested
        if isSuppressing && bypassDepth == 0 && objPtr == barPtr {
            lastRequestedHidden = requested
            valueToPass = isBlockingHitTest
        }
        os_unfair_lock_unlock(&lock)
        orig?(objPtr, sel, valueToPass)
    }

    func handleSetUserInteractionEnabled(_ objPtr: UnsafeRawPointer, _ sel: Selector, _ requested: Bool) {
        os_unfair_lock_lock(&lock)
        let orig = lookupOrigIMP(for: objPtr)?.setUserInteractionEnabled
        var valueToPass = requested
        if isSuppressing && bypassDepth == 0 && objPtr == barPtr {
            lastRequestedInteraction = requested
            valueToPass = !isBlockingHitTest
        }
        os_unfair_lock_unlock(&lock)
        orig?(objPtr, sel, valueToPass)
    }

    func handleHitTest(_ objPtr: UnsafeRawPointer, _ sel: Selector, _ point: CGPoint, _ eventPtr: UnsafeRawPointer?) -> UnsafeRawPointer? {
        os_unfair_lock_lock(&lock)
        let block = isSuppressing && isBlockingHitTest && bypassDepth == 0 && objPtr == barPtr
        let orig = lookupOrigIMP(for: objPtr)?.hitTest
        os_unfair_lock_unlock(&lock)
        if block {
            return nil
        }
        return orig?(objPtr, sel, point, eventPtr)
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

/// Targeted, single-class Objective-C runtime shield that permanently suppresses the dynamically
/// bound host tab bar view (and optionally its center `+` publish control) while LuminaKit's
/// Liquid Glass dock is active. Zero private Apple APIs, zero global `UIView` mutation, zero ARC hooks.
@MainActor
public final class LKHostTabBarSuppressor {
    public static let shared = LKHostTabBarSuppressor()

    public private(set) weak var suppressedBar: UIView?
    public private(set) weak var suppressedCenterControl: UIControl?
    public private(set) var isSuppressing: Bool = false
    public private(set) var isBlockingHitTest: Bool = false
    public private(set) var isInAlignedTouchWindow: Bool = false

    private var alignedWindowGeneration: Int = 0
    private var savedTransform: CGAffineTransform = .identity

    private var savedCenterAlpha: CGFloat = 1.0
    private var savedCenterHidden: Bool = false
    private var savedCenterInteraction: Bool = true

    private init() {}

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
        }

        installShieldIfNeeded(on: type(of: bar))
        isSuppressing = true
        isBlockingHitTest = blockHitTest
        let barPtr = UnsafeRawPointer(Unmanaged.passUnretained(bar).toOpaque())
        LKShieldRawState.shared.setActive(barPtr: barPtr, suppressing: true, blockingHitTest: blockHitTest)

        let targetAlpha: CGFloat = blockHitTest ? 0.0 : LKTabBarAlignmentMath.invisibleTouchAliveAlpha
        let targetHidden: Bool = blockHitTest
        let targetInteraction: Bool = !blockHitTest

        withProgrammaticBypass {
            bar.alpha = targetAlpha
            bar.isHidden = targetHidden
            bar.isUserInteractionEnabled = targetInteraction
        }
        keepCenterControlDisabled()
    }

    /// Registers a center publish/camera `UIControl` (such as Douyin's `+` button sitting between
    /// `朋友` and `消息`) so it stays permanently hidden and unclickable EVEN during brief aligned-touch
    /// windows for the 4 core tabs.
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
        keepCenterControlDisabled()
    }

    private func keepCenterControlDisabled() {
        guard isSuppressing, let control = suppressedCenterControl else { return }
        control.alpha = 0.0
        control.isHidden = true
        control.isUserInteractionEnabled = false
    }

    private func restoreCenterControl() {
        guard let control = suppressedCenterControl else { return }
        control.alpha = savedCenterAlpha
        control.isHidden = savedCenterHidden
        control.isUserInteractionEnabled = savedCenterInteraction
        suppressedCenterControl = nil
    }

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

        let barPtr = UnsafeRawPointer(Unmanaged.passUnretained(bar).toOpaque())
        LKShieldRawState.shared.setActive(barPtr: barPtr, suppressing: true, blockingHitTest: false)

        keepCenterControlDisabled()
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
        guard isSuppressing, let bar = suppressedBar else {
            LKShieldRawState.shared.setActive(barPtr: nil, suppressing: false, blockingHitTest: false)
            return
        }
        isBlockingHitTest = true
        let barPtr = UnsafeRawPointer(Unmanaged.passUnretained(bar).toOpaque())
        LKShieldRawState.shared.setActive(barPtr: barPtr, suppressing: true, blockingHitTest: true)
        withProgrammaticBypass {
            bar.alpha = 0.0
            bar.isHidden = true
            bar.isUserInteractionEnabled = false
            bar.transform = savedTransform
        }
        keepCenterControlDisabled()
    }

    public func restore() {
        alignedWindowGeneration += 1
        isInAlignedTouchWindow = false
        let req = LKShieldRawState.shared.snapshotRequested()
        LKShieldRawState.shared.setActive(barPtr: nil, suppressing: false, blockingHitTest: false)

        restoreCenterControl()

        guard let bar = suppressedBar else {
            isSuppressing = false
            isBlockingHitTest = false
            return
        }
        let restoreAlpha = req.alpha > 0.02 ? req.alpha : 1.0
        let restoreHidden = req.hidden
        let restoreInteraction = req.interaction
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
        LKShieldRawState.shared.enterBypass()
        defer { LKShieldRawState.shared.leaveBypass() }
        return body()
    }

    /// Re-enforces suppression directly if the host mutated its layer or replaced state externally.
    public func reinforceIfNeeded() {
        guard isSuppressing, !isInAlignedTouchWindow else { return }
        guard let bar = suppressedBar else {
            // Host bar was deallocated; clear raw pointer immediately to avoid stale address reuse.
            isSuppressing = false
            isBlockingHitTest = false
            LKShieldRawState.shared.setActive(barPtr: nil, suppressing: false, blockingHitTest: false)
            return
        }
        keepCenterControlDisabled()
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

    // MARK: - Single-Class Pure C-IMP Installation

    private func installShieldIfNeeded(on barClass: AnyClass) {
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

        LKShieldRawState.shared.registerOrigIMPs(classKey: key, orig)
    }
}
#endif
