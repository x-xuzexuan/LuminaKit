import Foundation
import CoreGraphics
import LuminaCore

/// Pure-Swift policy deciding whether host feed media should expand beneath the floating Liquid Glass dock.
public enum LKFeedPresentationPolicy {
    public static func shouldExpandMedia(
        masterEnabled: Bool,
        glassDockEnabled: Bool,
        layoutMode: HomePortraitLayoutMode
    ) -> Bool {
        masterEnabled && glassDockEnabled && layoutMode == .fullscreenWithBottomGradient
    }
}

/// Pure-Swift geometry and context filters for safe vertical-feed expansion behind Liquid Glass.
/// Preserves PK, multi-linkmic, inset live cards, search previews, comment panels, and mini windows.
public enum LKFeedViewportMath {
    public static let maxBottomGapToExpand: CGFloat = 192
    public static let maxTopOffsetAllowance: CGFloat = 64
    public static let minHeightRatio: CGFloat = 0.65

    private static let excludedTokens: [String] = [
        "search",
        "comment",
        "mini",
        "floatwindow",
        "remotefeed",
        "liveroom",
        "audience",
        "puremode",
        "imagebrowser",
        "photobrowser",
        "landscape",
        "videoedit",
    ]

    /// Computes the expanded frame in window coordinates for a full-width portrait media container
    /// that stops slightly short of the bottom edge (e.g. reserved for a legacy opaque tab bar).
    /// Returns `nil` when the frame does not safely match a full-width vertical feed viewport.
    public static func expandedFrameInWindow(
        currentInWindow: CGRect,
        canvas: CGRect,
        windowBounds: CGRect,
        safeAreaTop: CGFloat
    ) -> CGRect? {
        guard windowBounds.height > windowBounds.width,
              windowBounds.width > 0,
              windowBounds.height > 0 else {
            return nil
        }
        let top = currentInWindow.minY - canvas.minY
        let gap = canvas.maxY - currentInWindow.maxY
        guard gap.isFinite,
              gap > 0.5,
              gap <= maxBottomGapToExpand,
              top >= -1,
              top <= safeAreaTop + maxTopOffsetAllowance,
              abs(currentInWindow.minX - canvas.minX) <= 1,
              abs(currentInWindow.width - windowBounds.width) <= 1,
              currentInWindow.height >= windowBounds.height * minHeightRatio else {
            return nil
        }
        var full = currentInWindow
        full.size.height = canvas.maxY - currentInWindow.minY
        return full.height > currentInWindow.height + 0.5 ? full : nil
    }

    /// Computes the aspect-preserving drawable frame (e.g. `TTMetalViewVP`) inside an expanded
    /// video renderer container so vertical video fills behind the dock without vertical stretching.
    public static func drawableAspectExpandedFrame(
        nativeDrawable: CGRect,
        originalContainerHeight: CGFloat,
        expandedContainerHeight: CGFloat,
        containerWidth: CGFloat,
        containerMidX: CGFloat
    ) -> CGRect? {
        guard originalContainerHeight > 0,
              expandedContainerHeight > originalContainerHeight + 1,
              abs(nativeDrawable.origin.y) <= 1,
              abs(nativeDrawable.size.height - originalContainerHeight) <= 1,
              nativeDrawable.size.width + 1 >= containerWidth,
              abs(nativeDrawable.midX - containerMidX) <= 1 else {
            return nil
        }
        let scaledWidth = nativeDrawable.size.width * expandedContainerHeight / originalContainerHeight
        return CGRect(
            x: containerMidX - scaledWidth * 0.5,
            y: 0,
            width: scaledWidth,
            height: expandedContainerHeight
        )
    }

    /// Returns `true` when a host view controller class should keep its native unexpanded layout.
    public static func isExcludedControllerClass(
        _ className: String,
        isShowingRelatedMix: Bool = false
    ) -> Bool {
        let lowered = className.lowercased()
        if lowered.contains("panel") {
            let isBaseMixPanel = lowered == "awemixvideopaneldetailtableviewcontroller"
            if !(isBaseMixPanel && !isShowingRelatedMix) {
                return true
            }
        }
        return excludedTokens.contains { lowered.contains($0) }
    }

    /// Returns `true` when a route/source string (`referString`, `enterFrom`, `scene`) indicates a
    /// context that must retain its original unexpanded layout.
    public static func isExcludedRouteValue(_ value: String?) -> Bool {
        guard let value, !value.isEmpty else { return false }
        let lowered = value.lowercased()
        return lowered.contains("search") || lowered == "co_play_watch"
    }

    /// Returns `true` when a live preview card's player frame is inset inside its container
    /// (PK, multi-linkmic, or custom bordered cards), meaning expansion must be skipped.
    public static func isLivePlayerInset(playerFrame: CGRect, streamBounds: CGRect) -> Bool {
        guard playerFrame.width > 0, playerFrame.height > 0 else { return false }
        return playerFrame.minX > streamBounds.minX + 1
            || playerFrame.maxX < streamBounds.maxX - 1
            || playerFrame.minY > streamBounds.minY + 1
            || playerFrame.maxY < streamBounds.maxY - 1
    }
}

#if canImport(UIKit)
import UIKit
import ObjectiveC.runtime
import os.lock
import Darwin
import LuminaCore

@_silgen_name("object_getClass")
private func lk_feedObjectGetClass(_ obj: UnsafeRawPointer) -> UnsafeRawPointer?

@_silgen_name("class_getSuperclass")
private func lk_feedClassGetSuperclass(_ cls: UnsafeRawPointer) -> UnsafeRawPointer?

private typealias LKVoidIMP = @convention(c) (UnsafeRawPointer, Selector) -> Void
private typealias LKFrameIMP = @convention(c) (UnsafeRawPointer, Selector, CGRect) -> Void
private typealias LKBoolSetterIMP = @convention(c) (UnsafeRawPointer, Selector, Bool) -> Void
private typealias LKObjSetterIMP = @convention(c) (UnsafeRawPointer, Selector, UnsafeRawPointer?) -> Void

private nonisolated(unsafe) var lkFeedMaskKey: UInt8 = 0
private nonisolated(unsafe) var lkFeedColorKey: UInt8 = 0
private nonisolated(unsafe) var lkFeedClipKey: UInt8 = 0
private nonisolated(unsafe) var lkFeedGeometryKey: UInt8 = 0
private nonisolated(unsafe) var lkFeedSurfaceKey: UInt8 = 0
private nonisolated(unsafe) var lkFeedSnapshotKey: UInt8 = 0
private nonisolated(unsafe) var lkFeedLiveHandoffKey: UInt8 = 0
private nonisolated(unsafe) var lkFeedOwnedClipKey: UInt8 = 0

private final class LKFeedMaskState: NSObject {
    weak var view: UIView?
    var originalMask: CALayer?
    let zeroMask: CALayer

    init(view: UIView) {
        self.view = view
        let mask = CALayer()
        mask.opacity = 0
        self.zeroMask = mask
        super.init()
    }
}

private final class LKFeedColorState: NSObject {
    var originalColor: UIColor?
    init(originalColor: UIColor?) {
        self.originalColor = originalColor
        super.init()
    }
}

private final class LKFeedClipState: NSObject {
    var originalClips: Bool
    let owners = NSHashTable<UIView>.weakObjects()

    init(originalClips: Bool) {
        self.originalClips = originalClips
        super.init()
    }
}

private final class LKFeedGeometryState: NSObject {
    weak var parent: UIView?
    weak var window: UIWindow?
    var windowBounds: CGRect
    var original: CGRect
    var applied: CGRect

    init(parent: UIView?, window: UIWindow?, windowBounds: CGRect, original: CGRect, applied: CGRect) {
        self.parent = parent
        self.window = window
        self.windowBounds = windowBounds
        self.original = original
        self.applied = applied
        super.init()
    }
}

private final class LKFeedSurfaceState: NSObject {
    weak var root: UIView?
    weak var liveStream: UIView?
    var isGradient: Bool
    var isShifted = false
    var originalTransform: CGAffineTransform = .identity
    var appliedTransform: CGAffineTransform = .identity

    init(root: UIView, isGradient: Bool) {
        self.root = root
        self.isGradient = isGradient
        super.init()
    }
}

private final class LKFeedSnapshotState: NSObject {
    weak var controller: UIViewController?
    init(controller: UIViewController) {
        self.controller = controller
        super.init()
    }
}

/// Zero-ARC raw dispatch table backing our targeted C-IMP hooks.
private final class LKFeedHookTable: @unchecked Sendable {
    static let shared = LKFeedHookTable()

    struct EntryKey: Hashable {
        let classKey: UInt
        let selectorKey: UInt
    }

    private let lock: UnsafeMutablePointer<os_unfair_lock_s>
    private var isActiveFlag = false
    private var bypassDepth = 0
    private var updatingDepth = 0
    private var voidOrigs: [EntryKey: LKVoidIMP] = [:]
    private var frameOrigs: [EntryKey: LKFrameIMP] = [:]
    private var boolOrigs: [EntryKey: LKBoolSetterIMP] = [:]
    private var objOrigs: [EntryKey: LKObjSetterIMP] = [:]
    private var installedKeys = Set<EntryKey>()

    private init() {
        lock = UnsafeMutablePointer<os_unfair_lock_s>.allocate(capacity: 1)
        lock.initialize(to: os_unfair_lock_s())
    }

    var isActive: Bool {
        os_unfair_lock_lock(lock)
        defer { os_unfair_lock_unlock(lock) }
        return isActiveFlag
    }

    func setActive(_ active: Bool) {
        os_unfair_lock_lock(lock)
        isActiveFlag = active
        os_unfair_lock_unlock(lock)
    }

    func withBypass<R>(_ body: () -> R) -> R {
        os_unfair_lock_lock(lock)
        bypassDepth += 1
        os_unfair_lock_unlock(lock)
        defer {
            os_unfair_lock_lock(lock)
            bypassDepth = max(0, bypassDepth - 1)
            os_unfair_lock_unlock(lock)
        }
        return body()
    }

    func isBypassed() -> Bool {
        os_unfair_lock_lock(lock)
        defer { os_unfair_lock_unlock(lock) }
        return bypassDepth > 0
    }

    func canInterceptNow() -> Bool {
        os_unfair_lock_lock(lock)
        defer { os_unfair_lock_unlock(lock) }
        return isActiveFlag && bypassDepth == 0
    }

    func enterUpdate() -> Bool {
        os_unfair_lock_lock(lock)
        defer { os_unfair_lock_unlock(lock) }
        if updatingDepth > 0 { return false }
        updatingDepth = 1
        return true
    }

    func leaveUpdate() {
        os_unfair_lock_lock(lock)
        updatingDepth = 0
        os_unfair_lock_unlock(lock)
    }

    func hasInstalled(cls: AnyClass, sel: Selector) -> Bool {
        let key = EntryKey(
            classKey: UInt(bitPattern: ObjectIdentifier(cls)),
            selectorKey: UInt(bitPattern: unsafeBitCast(sel, to: UnsafeRawPointer.self))
        )
        os_unfair_lock_lock(lock)
        defer { os_unfair_lock_unlock(lock) }
        return installedKeys.contains(key)
    }

    func recordVoid(cls: AnyClass, sel: Selector, orig: LKVoidIMP) {
        let key = EntryKey(
            classKey: UInt(bitPattern: ObjectIdentifier(cls)),
            selectorKey: UInt(bitPattern: unsafeBitCast(sel, to: UnsafeRawPointer.self))
        )
        os_unfair_lock_lock(lock)
        installedKeys.insert(key)
        voidOrigs[key] = orig
        os_unfair_lock_unlock(lock)
    }

    func recordFrame(cls: AnyClass, sel: Selector, orig: LKFrameIMP) {
        let key = EntryKey(
            classKey: UInt(bitPattern: ObjectIdentifier(cls)),
            selectorKey: UInt(bitPattern: unsafeBitCast(sel, to: UnsafeRawPointer.self))
        )
        os_unfair_lock_lock(lock)
        installedKeys.insert(key)
        frameOrigs[key] = orig
        os_unfair_lock_unlock(lock)
    }

    func recordBool(cls: AnyClass, sel: Selector, orig: LKBoolSetterIMP) {
        let key = EntryKey(
            classKey: UInt(bitPattern: ObjectIdentifier(cls)),
            selectorKey: UInt(bitPattern: unsafeBitCast(sel, to: UnsafeRawPointer.self))
        )
        os_unfair_lock_lock(lock)
        installedKeys.insert(key)
        boolOrigs[key] = orig
        os_unfair_lock_unlock(lock)
    }

    func recordObj(cls: AnyClass, sel: Selector, orig: LKObjSetterIMP) {
        let key = EntryKey(
            classKey: UInt(bitPattern: ObjectIdentifier(cls)),
            selectorKey: UInt(bitPattern: unsafeBitCast(sel, to: UnsafeRawPointer.self))
        )
        os_unfair_lock_lock(lock)
        installedKeys.insert(key)
        objOrigs[key] = orig
        os_unfair_lock_unlock(lock)
    }

    func lookupVoid(_ objPtr: UnsafeRawPointer, sel: Selector) -> LKVoidIMP? {
        let selKey = UInt(bitPattern: unsafeBitCast(sel, to: UnsafeRawPointer.self))
        os_unfair_lock_lock(lock)
        defer { os_unfair_lock_unlock(lock) }
        var clsPtr = lk_feedObjectGetClass(objPtr)
        while let current = clsPtr {
            if let hit = voidOrigs[EntryKey(classKey: UInt(bitPattern: current), selectorKey: selKey)] {
                return hit
            }
            clsPtr = lk_feedClassGetSuperclass(current)
        }
        return nil
    }

    func lookupFrame(_ objPtr: UnsafeRawPointer, sel: Selector) -> LKFrameIMP? {
        let selKey = UInt(bitPattern: unsafeBitCast(sel, to: UnsafeRawPointer.self))
        os_unfair_lock_lock(lock)
        defer { os_unfair_lock_unlock(lock) }
        var clsPtr = lk_feedObjectGetClass(objPtr)
        while let current = clsPtr {
            if let hit = frameOrigs[EntryKey(classKey: UInt(bitPattern: current), selectorKey: selKey)] {
                return hit
            }
            clsPtr = lk_feedClassGetSuperclass(current)
        }
        return nil
    }

    func lookupBool(_ objPtr: UnsafeRawPointer, sel: Selector) -> LKBoolSetterIMP? {
        let selKey = UInt(bitPattern: unsafeBitCast(sel, to: UnsafeRawPointer.self))
        os_unfair_lock_lock(lock)
        defer { os_unfair_lock_unlock(lock) }
        var clsPtr = lk_feedObjectGetClass(objPtr)
        while let current = clsPtr {
            if let hit = boolOrigs[EntryKey(classKey: UInt(bitPattern: current), selectorKey: selKey)] {
                return hit
            }
            clsPtr = lk_feedClassGetSuperclass(current)
        }
        return nil
    }

    func lookupObj(_ objPtr: UnsafeRawPointer, sel: Selector) -> LKObjSetterIMP? {
        let selKey = UInt(bitPattern: unsafeBitCast(sel, to: UnsafeRawPointer.self))
        os_unfair_lock_lock(lock)
        defer { os_unfair_lock_unlock(lock) }
        var clsPtr = lk_feedObjectGetClass(objPtr)
        while let current = clsPtr {
            if let hit = objOrigs[EntryKey(classKey: UInt(bitPattern: current), selectorKey: selKey)] {
                return hit
            }
            clsPtr = lk_feedClassGetSuperclass(current)
        }
        return nil
    }
}

// MARK: - Pure C-IMP Hooks (zero ARC churn on non-tagged UIKit views)

private let lkFeedSetBgColorC: LKObjSetterIMP = { objPtr, sel, colorPtr in
    let orig = LKFeedHookTable.shared.lookupObj(objPtr, sel: sel)
    guard pthread_main_np() != 0, LKFeedHookTable.shared.canInterceptNow() else {
        orig?(objPtr, sel, colorPtr)
        return
    }
    let obj = Unmanaged<AnyObject>.fromOpaque(objPtr).takeUnretainedValue()
    guard let state = objc_getAssociatedObject(obj, &lkFeedColorKey) as? LKFeedColorState else {
        orig?(objPtr, sel, colorPtr)
        return
    }
    let incoming = colorPtr.map { Unmanaged<UIColor>.fromOpaque($0).takeUnretainedValue() }
    state.originalColor = incoming
    let clearPtr = Unmanaged.passUnretained(UIColor.clear).toOpaque()
    orig?(objPtr, sel, clearPtr)
}

private let lkFeedSetClipsC: LKBoolSetterIMP = { objPtr, sel, clips in
    let orig = LKFeedHookTable.shared.lookupBool(objPtr, sel: sel)
    guard pthread_main_np() != 0, LKFeedHookTable.shared.canInterceptNow() else {
        orig?(objPtr, sel, clips)
        return
    }
    let objAddr = UInt(bitPattern: objPtr)
    let targetValue = MainActor.assumeIsolated { () -> Bool? in
        guard let raw = UnsafeRawPointer(bitPattern: objAddr) else { return nil }
        let obj = Unmanaged<AnyObject>.fromOpaque(raw).takeUnretainedValue()
        guard let state = objc_getAssociatedObject(obj, &lkFeedClipKey) as? LKFeedClipState else {
            return nil
        }
        state.originalClips = clips
        return state.owners.allObjects.contains { $0.window != nil } ? false : clips
    }
    guard let targetValue else {
        orig?(objPtr, sel, clips)
        return
    }
    LKFeedHookTable.shared.withBypass {
        orig?(objPtr, sel, targetValue)
    }
}

private let lkFeedSetMasksToBoundsC: LKBoolSetterIMP = { objPtr, sel, masks in
    let orig = LKFeedHookTable.shared.lookupBool(objPtr, sel: sel)
    guard pthread_main_np() != 0, LKFeedHookTable.shared.canInterceptNow() else {
        orig?(objPtr, sel, masks)
        return
    }
    let objAddr = UInt(bitPattern: objPtr)
    let targetValue = MainActor.assumeIsolated { () -> Bool? in
        guard let raw = UnsafeRawPointer(bitPattern: objAddr) else { return nil }
        let obj = Unmanaged<AnyObject>.fromOpaque(raw).takeUnretainedValue()
        guard let state = objc_getAssociatedObject(obj, &lkFeedClipKey) as? LKFeedClipState else {
            return nil
        }
        state.originalClips = masks
        return state.owners.allObjects.contains { $0.window != nil } ? false : masks
    }
    guard let targetValue else {
        orig?(objPtr, sel, masks)
        return
    }
    orig?(objPtr, sel, targetValue)
}

private let lkFeedSetMaskC: LKObjSetterIMP = { objPtr, sel, maskPtr in
    let orig = LKFeedHookTable.shared.lookupObj(objPtr, sel: sel)
    guard pthread_main_np() != 0, LKFeedHookTable.shared.canInterceptNow() else {
        orig?(objPtr, sel, maskPtr)
        return
    }
    let obj = Unmanaged<AnyObject>.fromOpaque(objPtr).takeUnretainedValue()
    guard let state = objc_getAssociatedObject(obj, &lkFeedMaskKey) as? LKFeedMaskState else {
        orig?(objPtr, sel, maskPtr)
        return
    }
    let zeroPtr = UnsafeRawPointer(Unmanaged.passUnretained(state.zeroMask).toOpaque())
    if maskPtr != zeroPtr {
        state.originalMask = maskPtr.map { Unmanaged<CALayer>.fromOpaque($0).takeUnretainedValue() }
    }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    orig?(objPtr, sel, zeroPtr)
    CATransaction.commit()
}

private let lkFeedMediaSetFrameC: LKFrameIMP = { objPtr, sel, requested in
    let orig = LKFeedHookTable.shared.lookupFrame(objPtr, sel: sel)
    guard pthread_main_np() != 0, LKFeedHookTable.shared.canInterceptNow() else {
        orig?(objPtr, sel, requested)
        return
    }
    let objAddr = UInt(bitPattern: objPtr)
    MainActor.assumeIsolated {
        guard let raw = UnsafeRawPointer(bitPattern: objAddr),
              let view = Unmanaged<AnyObject>.fromOpaque(raw).takeUnretainedValue() as? UIView else {
            orig?(UnsafeRawPointer(bitPattern: objAddr)!, sel, requested)
            return
        }
        LKHostFeedPresentationController.shared.handleMediaSetFrame(view: view, requested: requested) { target in
            orig?(raw, sel, target)
        }
    }
}

private let lkFeedSurfaceLayoutC: LKVoidIMP = { objPtr, sel in
    let orig = LKFeedHookTable.shared.lookupVoid(objPtr, sel: sel)
    orig?(objPtr, sel)
    guard pthread_main_np() != 0, LKFeedHookTable.shared.canInterceptNow() else { return }
    guard let view = Unmanaged<AnyObject>.fromOpaque(objPtr).takeUnretainedValue() as? UIView else { return }
    MainActor.assumeIsolated {
        LKHostFeedPresentationController.shared.handleSurfaceLifecycle(view: view)
    }
}

private let lkFeedPrepareForReuseC: LKVoidIMP = { objPtr, sel in
    let orig = LKFeedHookTable.shared.lookupVoid(objPtr, sel: sel)
    if pthread_main_np() != 0, LKFeedHookTable.shared.isActive,
       let view = Unmanaged<AnyObject>.fromOpaque(objPtr).takeUnretainedValue() as? UIView {
        MainActor.assumeIsolated {
            LKHostFeedPresentationController.shared.restoreSubtree(root: view)
        }
    }
    orig?(objPtr, sel)
}

private let lkFeedBarDecorationLayoutC: LKVoidIMP = { objPtr, sel in
    let orig = LKFeedHookTable.shared.lookupVoid(objPtr, sel: sel)
    orig?(objPtr, sel)
    guard pthread_main_np() != 0, LKFeedHookTable.shared.canInterceptNow() else { return }
    guard let view = Unmanaged<AnyObject>.fromOpaque(objPtr).takeUnretainedValue() as? UIView else { return }
    MainActor.assumeIsolated {
        LKHostFeedPresentationController.shared.handleBarDecorationView(view)
    }
}

private let lkFeedControllerLayoutC: LKVoidIMP = { objPtr, sel in
    let orig = LKFeedHookTable.shared.lookupVoid(objPtr, sel: sel)
    orig?(objPtr, sel)
    guard pthread_main_np() != 0, LKFeedHookTable.shared.canInterceptNow() else { return }
    guard let vc = Unmanaged<AnyObject>.fromOpaque(objPtr).takeUnretainedValue() as? UIViewController else { return }
    MainActor.assumeIsolated {
        LKHostFeedPresentationController.shared.handlePageControllerLayout(vc)
    }
}

private let lkFeedLiveHandoffC: LKObjSetterIMP = { objPtr, sel, argPtr in
    let orig = LKFeedHookTable.shared.lookupObj(objPtr, sel: sel)
    guard pthread_main_np() != 0, LKFeedHookTable.shared.isActive,
          let vc = Unmanaged<AnyObject>.fromOpaque(objPtr).takeUnretainedValue() as? UIViewController else {
        orig?(objPtr, sel, argPtr)
        return
    }
    if objc_getAssociatedObject(vc, &lkFeedLiveHandoffKey) != nil {
        orig?(objPtr, sel, argPtr)
        return
    }
    objc_setAssociatedObject(vc, &lkFeedLiveHandoffKey, NSNumber(value: true), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    MainActor.assumeIsolated {
        if let root = vc.viewIfLoaded {
            LKHostFeedPresentationController.shared.restoreSubtree(root: root)
        }
    }
    orig?(objPtr, sel, argPtr)
    objc_setAssociatedObject(vc, &lkFeedLiveHandoffKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
}

private let lkFeedSnapshotSetterC: LKObjSetterIMP = { objPtr, sel, snapshotPtr in
    let orig = LKFeedHookTable.shared.lookupObj(objPtr, sel: sel)
    guard pthread_main_np() != 0, LKFeedHookTable.shared.isActive,
          let vc = Unmanaged<AnyObject>.fromOpaque(objPtr).takeUnretainedValue() as? UIViewController else {
        orig?(objPtr, sel, snapshotPtr)
        return
    }
    let snapAddr = snapshotPtr.map { UInt(bitPattern: $0) }
    MainActor.assumeIsolated {
        if let previous = LKHostFeedPresentationController.safeReadView(from: vc, key: "tabbarSnapshotView") {
            let prevAddr = UInt(bitPattern: Unmanaged.passUnretained(previous).toOpaque())
            if prevAddr != snapAddr {
                LKHostFeedPresentationController.shared.restoreViewState(previous)
                objc_setAssociatedObject(previous, &lkFeedSnapshotKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            }
        }
    }
    orig?(objPtr, sel, snapshotPtr)
    MainActor.assumeIsolated {
        LKHostFeedPresentationController.shared.updateSnapshot(for: vc)
    }
}

private let lkFeedProgressLayoutC: LKVoidIMP = { objPtr, sel in
    let orig = LKFeedHookTable.shared.lookupVoid(objPtr, sel: sel)
    orig?(objPtr, sel)
    guard pthread_main_np() != 0, LKFeedHookTable.shared.canInterceptNow() else { return }
    guard let view = Unmanaged<AnyObject>.fromOpaque(objPtr).takeUnretainedValue() as? UIView else { return }
    MainActor.assumeIsolated {
        LKHostFeedPresentationController.shared.handleAccessoryOrProgressView(view)
    }
}

/// Safely clears host bottom bar chrome / overlapping snapshots / Gaussian blur pads and expands
/// vertical feed video, images, and single-host live preview cards to the bottom edge of the screen
/// so Apple's native iOS 26/27 Liquid Glass `UITabBar` refracts genuine full-screen motion.
///
/// Key safety invariants:
/// - Never alters `AWENormalModeTabBar.alpha`, `isHidden`, or `isUserInteractionEnabled`
///   (owned exclusively by `LKHostTabBarSuppressor`).
/// - Uses zero-opacity `CALayer.mask` instead of collapsing hidden chrome views.
/// - Excludes PK / multi-linkmic / inset live cards / entered live rooms / search / comment panels /
///   pinch-zoomed albums / landscape / mini windows.
/// - 100% lossless zero-restart rollback via `setEnabled(false)` / `restoreAll()`.
@MainActor
public final class LKHostFeedPresentationController {
    public static let shared = LKHostFeedPresentationController()

    public private(set) var isEnabled = false
    private var hasInstalledCoreHooks = false
    private var bundleObserverInstalled = false
    private var bundleRetryScheduled = false

    private let trackedViews = NSHashTable<UIView>.weakObjects()
    private let trackedBars = NSHashTable<UIView>.weakObjects()
    private let trackedSnapshots = NSHashTable<UIView>.weakObjects()
    private let trackedControllers = NSHashTable<UIViewController>.weakObjects()
    private var expandedMediaCount = 0
    private var maskedLayerCount = 0
    private var unclippedCount = 0

    private static let videoRendererClasses = ["TTPlayerView", "TTPlayerView2", "TVLPlayerView"]
    private static let albumSurfaceClasses = [
        "AFDImageContentView",
        "_TtC23BDMultiContentContainer16ImageContentView",
        "_TtC23BDMultiContentContainer20LivePhotoContentView",
    ]
    private static let albumCellClasses = [
        "AFDSlidesView",
        "AFDSlidesClipCell",
        "_TtC19AWEMultiContentImpl27ImageContentAdapterCellView",
        "AWELivePhotoContentAdapterCellView",
    ]
    private static let barDecorationClasses = [
        "AWENormalModeTabBarBlurView",
        "AWETabBarSkinContainerView",
        "_UIBarBackground",
    ]
    private static let liveStreamClasses = [
        "AWELivePreStreamView",
        "AWELivePreStream4LayerContainerView",
    ]
    private static let pageControllerClasses = [
        "AWEDPlayerFeedPlayerViewController",
        "AWEAwemePlayVideoViewController",
        "AWEDPlayerViewController_Merge",
        "AWEPlayVideoViewController",
        "AWEImageAwemeDisplayViewController",
        "AWEFeedTableViewController",
        "AWEAwemeDetailTableViewController",
        "AWEFeedCellViewController",
        "AWEAwemeDetailCellViewController",
        "AWEPlayInteractionViewController",
        "AWELiveNewPreStreamViewController",
        "AWEFeedLiveMultiTabPreviewStreamViewController",
        "AWEStoryPlayerViewController",
        "_TtC19AWEMultiContentImpl32RichContentNewListViewController",
    ]
    private static let progressAndAccessoryClasses = [
        "AWEDPlayerProgressContainerView",
        "AWEPlayInteractionProgressContainerView",
        "AWECommentInputViewSwiftImpl.CommentInputContainerView",
        "AWECommentInputBackgroundView",
        "AWECommentInputLynxBackgroundView",
        "AWECommentInputViewSwiftImpl.CommentInputViewMiddleContainer",
        "AWEMixVideoPanelMoreView",
        "AWEIMFeedBottomQuickEmojiInputBar",
        "AFDViewedBottomView",
    ]
    private static let barBackgroundKeys = [
        "backgroundView",
        "skinContainerView",
        "separatorLine",
        "awe_blurView",
        "darkBackgroundImageView",
        "lightBackgroundImageView",
        "compactModeBackgroundView",
    ]
    private static let playerBackgroundKeys = [
        "coverImageView",
        "playerBackgroundView",
        "getPlayerBackgroundView",
        "gradientBackgroundView",
        "firstFrameBackgroundView",
        "firstFrameImageView",
        "staticCoverImageView",
        "placeholderImageView",
    ]

    private init() {}

    public var diagnosticSummary: String {
        "fs=\(isEnabled ? "ON" : "OFF")(bars=\(trackedBars.allObjects.count),media=\(expandedMediaCount),masks=\(maskedLayerCount),clips=\(unclippedCount))"
    }

    public func setEnabled(_ enabled: Bool, window: UIWindow?) {
        guard LKHostLifecycleObserver.isSafeToActivateInCurrentProcess else { return }
        if !enabled {
            let wasEnabled = isEnabled
            isEnabled = false
            LKFeedHookTable.shared.setActive(false)
            if wasEnabled {
                restoreAll()
            }
            return
        }

        isEnabled = true
        LKFeedHookTable.shared.setActive(true)
        installBundleObserverIfNeeded()
        installHooksIfAvailable()
        if let window {
            refresh(in: window)
        }
    }

    public func refresh(in window: UIWindow?) {
        guard isEnabled, let window else { return }
        installHooksIfAvailable()
        discoverVisibleState(in: window)
        for bar in trackedBars.allObjects {
            clearBarInternalChrome(bar)
        }
        for snapshot in trackedSnapshots.allObjects where snapshot.window === window {
            if let state = objc_getAssociatedObject(snapshot, &lkFeedSnapshotKey) as? LKFeedSnapshotState,
               let vc = state.controller {
                updateSnapshot(for: vc)
            }
        }
        for vc in trackedControllers.allObjects where vc.viewIfLoaded?.window === window {
            layoutController(vc)
        }
        recomputeCounters()
    }

    public func restoreAll() {
        LKFeedHookTable.shared.withBypass {
            let all = trackedViews.allObjects.sorted { depth(of: $0) > depth(of: $1) }
            for view in all {
                restoreViewState(view)
            }
            trackedViews.removeAllObjects()
            trackedBars.removeAllObjects()
            trackedSnapshots.removeAllObjects()
            trackedControllers.removeAllObjects()
            recomputeCounters()
        }
    }

    fileprivate func restoreSubtree(root: UIView) {
        LKFeedHookTable.shared.withBypass {
            let affected = trackedViews.allObjects
                .filter { $0.isDescendant(of: root) }
                .sorted { depth(of: $0) > depth(of: $1) }
            for view in affected {
                restoreViewState(view)
            }
            recomputeCounters()
        }
    }

    fileprivate func restoreViewState(_ view: UIView) {
        LKFeedHookTable.shared.withBypass {
            if let geo = objc_getAssociatedObject(view, &lkFeedGeometryKey) as? LKFeedGeometryState {
                objc_setAssociatedObject(view, &lkFeedGeometryKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
                if view.frame != geo.original {
                    UIView.performWithoutAnimation {
                        view.frame = geo.original
                        view.setNeedsLayout()
                    }
                }
            }
            if let surface = objc_getAssociatedObject(view, &lkFeedSurfaceKey) as? LKFeedSurfaceState,
               surface.isShifted {
                if view.transform == surface.appliedTransform {
                    UIView.performWithoutAnimation {
                        view.transform = surface.originalTransform
                    }
                }
                surface.isShifted = false
            }
            if let maskState = objc_getAssociatedObject(view, &lkFeedMaskKey) as? LKFeedMaskState {
                objc_setAssociatedObject(view, &lkFeedMaskKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
                objc_setAssociatedObject(view.layer, &lkFeedMaskKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                if view.layer.mask === maskState.zeroMask {
                    view.layer.mask = maskState.originalMask
                }
                CATransaction.commit()
            }
            if let colorState = objc_getAssociatedObject(view, &lkFeedColorKey) as? LKFeedColorState {
                objc_setAssociatedObject(view, &lkFeedColorKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
                if view.backgroundColor == .clear {
                    view.backgroundColor = colorState.originalColor
                }
            }
            restoreOwnedClipping(for: view)
        }
    }

    // MARK: - Hook Installation

    private func installBundleObserverIfNeeded() {
        guard !bundleObserverInstalled else { return }
        bundleObserverInstalled = true
        NotificationCenter.default.addObserver(
            forName: Bundle.didLoadNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isEnabled, !self.bundleRetryScheduled else { return }
                self.bundleRetryScheduled = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                    guard let self else { return }
                    self.bundleRetryScheduled = false
                    if self.isEnabled {
                        self.installHooksIfAvailable()
                    }
                }
            }
        }
    }

    private func installHooksIfAvailable() {
        if !hasInstalledCoreHooks {
            hasInstalledCoreHooks = true
            installObjSetter(on: UIView.self, sel: #selector(setter: UIView.backgroundColor), imp: lkFeedSetBgColorC)
            installBoolSetter(on: UIView.self, sel: #selector(setter: UIView.clipsToBounds), imp: lkFeedSetClipsC)
            installBoolSetter(on: CALayer.self, sel: #selector(setter: CALayer.masksToBounds), imp: lkFeedSetMasksToBoundsC)
            installObjSetter(on: CALayer.self, sel: #selector(setter: CALayer.mask), imp: lkFeedSetMaskC)
        }

        // Bar decoration hooks (never touch bar alpha/hidden/interaction owned by LKHostTabBarSuppressor)
        for name in Self.barDecorationClasses {
            guard let cls = NSClassFromString(name) else { continue }
            installVoidHook(on: cls, sel: #selector(UIView.layoutSubviews), imp: lkFeedBarDecorationLayoutC)
            if name == "AWENormalModeTabBarBlurView" {
                installVoidHook(on: cls, sel: #selector(UIView.didMoveToWindow), imp: lkFeedBarDecorationLayoutC)
            }
        }
        if let barCls = NSClassFromString("AWENormalModeTabBar") {
            installVoidHook(on: barCls, sel: #selector(UIView.layoutSubviews), imp: lkFeedBarDecorationLayoutC)
            installVoidHook(on: barCls, sel: #selector(UIView.didMoveToWindow), imp: lkFeedBarDecorationLayoutC)
        }

        // Media frame & lifecycle hooks (targeted classes only, never global UIView.setFrame:)
        for name in Self.videoRendererClasses {
            guard let cls = NSClassFromString(name) else { continue }
            installFrameHook(on: cls, sel: #selector(setter: UIView.frame), imp: lkFeedMediaSetFrameC)
            installVoidHook(on: cls, sel: #selector(UIView.layoutSubviews), imp: lkFeedSurfaceLayoutC)
            installVoidHook(on: cls, sel: #selector(UIView.didMoveToWindow), imp: lkFeedSurfaceLayoutC)
            let updSel = NSSelectorFromString("updateVideoFrame")
            if class_getInstanceMethod(cls, updSel) != nil {
                installVoidHook(on: cls, sel: updSel, imp: lkFeedSurfaceLayoutC)
            }
        }

        for name in Self.albumSurfaceClasses {
            guard let cls = NSClassFromString(name) else { continue }
            installFrameHook(on: cls, sel: #selector(setter: UIView.frame), imp: lkFeedMediaSetFrameC)
            installVoidHook(on: cls, sel: #selector(UIView.layoutSubviews), imp: lkFeedSurfaceLayoutC)
            installVoidHook(on: cls, sel: #selector(UIView.didMoveToWindow), imp: lkFeedSurfaceLayoutC)
        }

        for name in Self.albumCellClasses {
            guard let cls = NSClassFromString(name) else { continue }
            installVoidHook(on: cls, sel: #selector(UIView.layoutSubviews), imp: lkFeedSurfaceLayoutC)
            installVoidHook(on: cls, sel: #selector(UIView.didMoveToWindow), imp: lkFeedSurfaceLayoutC)
            let reuseSel = NSSelectorFromString("prepareForReuse")
            if class_getInstanceMethod(cls, reuseSel) != nil {
                installVoidHook(on: cls, sel: reuseSel, imp: lkFeedPrepareForReuseC)
            }
        }

        for name in Self.liveStreamClasses {
            guard let cls = NSClassFromString(name) else { continue }
            installVoidHook(on: cls, sel: #selector(UIView.layoutSubviews), imp: lkFeedSurfaceLayoutC)
            installVoidHook(on: cls, sel: #selector(UIView.didMoveToWindow), imp: lkFeedSurfaceLayoutC)
        }

        if let liveVCCls = NSClassFromString("AWELiveNewPreStreamViewController") {
            installObjHookIfObjectArg(on: liveVCCls, sel: NSSelectorFromString("enterLiveRoom:"), imp: lkFeedLiveHandoffC)
            installObjHookIfObjectArg(on: liveVCCls, sel: NSSelectorFromString("p_preProcessPlayerBeforeEnterLiveRoom:"), imp: lkFeedLiveHandoffC)
        }

        if let feedTableVCCls = NSClassFromString("AWEFeedTableViewController") {
            installObjHookIfObjectArg(on: feedTableVCCls, sel: NSSelectorFromString("setTabbarSnapshotView:"), imp: lkFeedSnapshotSetterC)
        }

        for name in Self.pageControllerClasses {
            guard let cls = NSClassFromString(name) else { continue }
            installVoidHook(on: cls, sel: #selector(UIViewController.viewDidLayoutSubviews), imp: lkFeedControllerLayoutC)
        }

        for name in Self.progressAndAccessoryClasses {
            guard let cls = NSClassFromString(name) else { continue }
            installVoidHook(on: cls, sel: #selector(UIView.layoutSubviews), imp: lkFeedProgressLayoutC)
            installVoidHook(on: cls, sel: #selector(UIView.didMoveToWindow), imp: lkFeedProgressLayoutC)
        }
    }

    private func installVoidHook(on cls: AnyClass, sel: Selector, imp: LKVoidIMP) {
        guard !LKFeedHookTable.shared.hasInstalled(cls: cls, sel: sel),
              let m = class_getInstanceMethod(cls, sel),
              method_getNumberOfArguments(m) == 2,
              let enc = method_getTypeEncoding(m),
              returnTypeIsVoid(m) else {
            return
        }
        let rawNew = unsafeBitCast(imp, to: IMP.self)
        let current = method_getImplementation(m)
        guard current != rawNew else { return }
        let orig = unsafeBitCast(current, to: LKVoidIMP.self)
        if !class_addMethod(cls, sel, rawNew, enc) {
            method_setImplementation(m, rawNew)
        }
        LKFeedHookTable.shared.recordVoid(cls: cls, sel: sel, orig: orig)
    }

    private func installFrameHook(on cls: AnyClass, sel: Selector, imp: LKFrameIMP) {
        guard !LKFeedHookTable.shared.hasInstalled(cls: cls, sel: sel),
              let m = class_getInstanceMethod(cls, sel),
              method_getNumberOfArguments(m) == 3,
              let enc = method_getTypeEncoding(m),
              returnTypeIsVoid(m) else {
            return
        }
        let rawNew = unsafeBitCast(imp, to: IMP.self)
        let current = method_getImplementation(m)
        guard current != rawNew else { return }
        let orig = unsafeBitCast(current, to: LKFrameIMP.self)
        if !class_addMethod(cls, sel, rawNew, enc) {
            method_setImplementation(m, rawNew)
        }
        LKFeedHookTable.shared.recordFrame(cls: cls, sel: sel, orig: orig)
    }

    private func installBoolSetter(on cls: AnyClass, sel: Selector, imp: LKBoolSetterIMP) {
        guard !LKFeedHookTable.shared.hasInstalled(cls: cls, sel: sel),
              let m = class_getInstanceMethod(cls, sel),
              method_getNumberOfArguments(m) == 3,
              let enc = method_getTypeEncoding(m),
              returnTypeIsVoid(m) else {
            return
        }
        let rawNew = unsafeBitCast(imp, to: IMP.self)
        let current = method_getImplementation(m)
        guard current != rawNew else { return }
        let orig = unsafeBitCast(current, to: LKBoolSetterIMP.self)
        if !class_addMethod(cls, sel, rawNew, enc) {
            method_setImplementation(m, rawNew)
        }
        LKFeedHookTable.shared.recordBool(cls: cls, sel: sel, orig: orig)
    }

    private func installObjSetter(on cls: AnyClass, sel: Selector, imp: LKObjSetterIMP) {
        guard !LKFeedHookTable.shared.hasInstalled(cls: cls, sel: sel),
              let m = class_getInstanceMethod(cls, sel),
              method_getNumberOfArguments(m) == 3,
              let enc = method_getTypeEncoding(m),
              returnTypeIsVoid(m) else {
            return
        }
        let rawNew = unsafeBitCast(imp, to: IMP.self)
        let current = method_getImplementation(m)
        guard current != rawNew else { return }
        let orig = unsafeBitCast(current, to: LKObjSetterIMP.self)
        if !class_addMethod(cls, sel, rawNew, enc) {
            method_setImplementation(m, rawNew)
        }
        LKFeedHookTable.shared.recordObj(cls: cls, sel: sel, orig: orig)
    }

    private func installObjHookIfObjectArg(on cls: AnyClass, sel: Selector, imp: LKObjSetterIMP) {
        guard let m = class_getInstanceMethod(cls, sel),
              method_getNumberOfArguments(m) == 3,
              let argType = method_copyArgumentType(m, 2) else {
            return
        }
        let isObj = (argType.pointee == CChar(bitPattern: UInt8(ascii: "@")))
        free(argType)
        guard isObj else { return }
        installObjSetter(on: cls, sel: sel, imp: imp)
    }

    private func returnTypeIsVoid(_ method: Method) -> Bool {
        let raw = method_copyReturnType(method)
        defer { free(raw) }
        var p = raw
        while p.pointee != 0 {
            let ch = Character(UnicodeScalar(UInt8(bitPattern: p.pointee)))
            if "rnNoORV".contains(ch) {
                p = p.advanced(by: 1)
                continue
            }
            return ch == "v" && p.advanced(by: 1).pointee == 0
        }
        return false
    }

    // MARK: - Event Handlers

    fileprivate func handleBarDecorationView(_ view: UIView) {
        guard LKFeedHookTable.shared.enterUpdate() else { return }
        defer { LKFeedHookTable.shared.leaveUpdate() }

        if isClass(view, named: "AWENormalModeTabBar") {
            trackedBars.add(view)
            clearBarInternalChrome(view)
            return
        }
        var cursor: UIView? = view.superview
        while let current = cursor {
            if isClass(current, named: "AWENormalModeTabBar") {
                trackedBars.add(current)
                clearBarInternalChrome(current)
                return
            }
            cursor = current.superview
        }
        // Sibling `AWENormalModeTabBarBlurView` mounted outside the bar hierarchy.
        if isClass(view, named: "AWENormalModeTabBarBlurView") {
            if let bar = Self.safeReadView(from: view, key: "delegate"),
               isClass(bar, named: "AWENormalModeTabBar") {
                trackedBars.add(bar)
                clearBarInternalChrome(bar)
            }
            hideDecorationWithMask(view)
        } else if isClass(view, named: "AWETabBarSkinContainerView") || isClass(view, named: "_UIBarBackground") {
            hideDecorationWithMask(view)
        }
    }

    fileprivate func handleMediaSetFrame(view: UIView, requested: CGRect, write: (CGRect) -> Void) {
        guard isEnabled else {
            write(requested)
            return
        }
        let owner = owningMediaController(for: view)
        let root = owner?.viewIfLoaded
        let stream = liveStreamContainer(for: view)
        let skipLive = stream.map { isLiveLayoutProtected(stream: $0, writingView: view, requested: requested) } ?? false

        if skipLive || root == nil || !canExpand(view: view, owner: owner) {
            restoreViewState(view)
            LKFeedHookTable.shared.withBypass { write(requested) }
            return
        }

        let native = nativeFrame(for: view, fallback: requested)
        let target = expandedFrame(for: view, requested: native) ?? requested
        rememberFrame(view: view, original: native, applied: target)
        LKFeedHookTable.shared.withBypass {
            if target != requested {
                UIView.performWithoutAnimation { write(target) }
            } else {
                write(target)
            }
        }
        if target != requested, let superview = view.superview, let window = view.window {
            let canvas = superview.convert(target, to: window)
            allowMediaOverflow(for: view, canvas: canvas)
            expandMetalDrawablesIfNeeded(in: view, originalHeight: native.height)
        }
    }

    fileprivate func handleSurfaceLifecycle(view: UIView) {
        guard isEnabled, LKFeedHookTable.shared.enterUpdate() else { return }
        defer { LKFeedHookTable.shared.leaveUpdate() }

        guard let owner = owningMediaController(for: view),
              let root = owner.viewIfLoaded else {
            return
        }
        trackedControllers.add(owner)

        if isAlbumCell(view) {
            expandAlbumMedia(in: view, root: root)
            return
        }
        if isLiveStream(view) {
            layoutController(owner)
            return
        }
        if canExpand(view: view, owner: owner) {
            expandMediaPath(view, root: root)
            expandMetalDrawablesIfNeeded(in: view, originalHeight: nativeFrame(for: view, fallback: view.frame).height)
        } else {
            restoreViewState(view)
        }
    }

    fileprivate func handlePageControllerLayout(_ vc: UIViewController) {
        guard isEnabled, LKFeedHookTable.shared.enterUpdate() else { return }
        defer { LKFeedHookTable.shared.leaveUpdate() }
        trackedControllers.add(vc)
        layoutController(vc)
    }

    fileprivate func handleAccessoryOrProgressView(_ view: UIView) {
        guard isEnabled, view.window != nil, LKFeedHookTable.shared.enterUpdate() else { return }
        defer { LKFeedHookTable.shared.leaveUpdate() }
        guard let vc = nearestController(from: view),
              isNormalContext(vc),
              !Self.safeReadBool(from: vc, key: "keyboardShow") else {
            return
        }
        clearAccessoryChrome(in: view, root: view, depth: 0)
    }

    fileprivate func updateSnapshot(for controller: UIViewController) {
        guard let snapshot = Self.safeReadView(from: controller, key: "tabbarSnapshotView"),
              let root = controller.viewIfLoaded,
              snapshot !== root else {
            return
        }
        objc_setAssociatedObject(snapshot, &lkFeedSnapshotKey, LKFeedSnapshotState(controller: controller), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        trackedSnapshots.add(snapshot)
        if isEnabled && canExpand(view: root, owner: controller) {
            hideDecorationWithMask(snapshot)
        } else {
            restoreViewState(snapshot)
        }
    }

    // MARK: - Discovery & Clearing

    private func discoverVisibleState(in window: UIWindow) {
        var queue: [UIView] = [window]
        var visited = 0
        while !queue.isEmpty && visited < 1800 {
            let current = queue.removeFirst()
            visited += 1
            if String(describing: type(of: current)).hasPrefix("LK") { continue }

            if isClass(current, named: "AWENormalModeTabBar") {
                trackedBars.add(current)
                clearBarInternalChrome(current)
                continue
            }
            if isClass(current, named: "AWENormalModeTabBarBlurView") {
                hideDecorationWithMask(current)
                continue
            }
            if isClass(current, named: "AWEDPlayerProgressContainerView")
                || isClass(current, named: "AWEPlayInteractionProgressContainerView") {
                handleAccessoryOrProgressView(current)
            }
            if let vc = current.next as? UIViewController, vc.viewIfLoaded === current, isPageController(vc) {
                trackedControllers.add(vc)
            }
            queue.append(contentsOf: current.subviews)
        }
    }

    private func clearBarInternalChrome(_ bar: UIView) {
        LKFeedHookTable.shared.withBypass {
            if let tabBar = bar as? UITabBar {
                let clear = UITabBarAppearance()
                clear.configureWithTransparentBackground()
                clear.backgroundColor = .clear
                clear.backgroundEffect = nil
                clear.backgroundImage = nil
                clear.shadowColor = .clear
                clear.shadowImage = nil
                tabBar.standardAppearance = clear
                tabBar.scrollEdgeAppearance = clear
            }
            clearBackgroundColor(bar)
            for key in Self.barBackgroundKeys {
                if let bg = Self.safeReadView(from: bar, key: key), bg !== bar {
                    hideDecorationWithMask(bg)
                }
            }
            for sub in bar.subviews {
                let name = NSStringFromClass(type(of: sub))
                let isFullWidthPlain = type(of: sub) == UIView.self
                    && sub.subviews.isEmpty
                    && (sub.gestureRecognizers?.isEmpty ?? true)
                    && bar.bounds.height > 0
                    && abs(sub.frame.width - bar.bounds.width) <= 1
                if isFullWidthPlain || name.contains("BarBackground") || name.contains("BlurView") || name.contains("SkinContainer") {
                    hideDecorationWithMask(sub)
                }
            }
        }
    }

    private func clearAccessoryChrome(in view: UIView, root: UIView, depth: Int) {
        guard depth <= 6 else { return }
        for child in view.subviews {
            if child is UIControl || child is UITextView || child is UILabel || child is UIScrollView {
                continue
            }
            let name = NSStringFromClass(type(of: child)).lowercased()
            let matchesWidth = child.frame.width >= root.bounds.width - 2 && child.frame.height > 0 && child.frame.height <= max(root.bounds.height, 128)
            let named = type(of: child) == UIView.self
                || name.contains("background")
                || name.contains("blur")
                || name.contains("separator")
                || name.contains("shadow")
            if matchesWidth && named && (child.gestureRecognizers?.isEmpty ?? true) {
                if child.subviews.isEmpty {
                    hideDecorationWithMask(child)
                } else {
                    clearBackgroundColor(child)
                }
            }
            if !child.subviews.isEmpty {
                clearAccessoryChrome(in: child, root: root, depth: depth + 1)
            }
        }
    }

    private func layoutController(_ controller: UIViewController) {
        guard let root = controller.viewIfLoaded, root.window != nil else { return }
        if !canExpand(view: root, owner: controller) {
            restoreSubtree(root: root)
            return
        }

        // Mask bottom (and top if present) player Gaussian blur overlays.
        for key in ["bottomGaussianBlurView", "topGauissianBlurView"] {
            if let blur = Self.safeReadView(from: controller, key: key), blur.window === root.window {
                hideDecorationWithMask(blur)
            }
        }

        // Expand player content views.
        let playerKeys = ["contentView", "playerController", "playerViewController", "videoController", "generalPlayer"]
        for key in playerKeys {
            guard let obj = Self.safeReadObject(from: controller, key: key) else { continue }
            if let view = obj as? UIView {
                expandMediaPath(view, root: root)
            } else if let vc = obj as? UIViewController, let v = vc.viewIfLoaded {
                expandMediaPath(v, root: root)
            } else if let v = Self.safeReadView(from: obj, key: "view") {
                expandMediaPath(v, root: root)
            }
        }

        for bgKey in Self.playerBackgroundKeys {
            if let bg = Self.safeReadView(from: controller, key: bgKey), bg !== root, bg.isDescendant(of: root) {
                hideDecorationWithMask(bg)
            }
        }

        // Single-host live preview cards: expand stream player & shift bottom gradient down behind glass.
        if isClass(controller, named: "AWELiveNewPreStreamViewController")
            || isClass(controller, named: "AWEFeedLiveMultiTabPreviewStreamViewController") {
            let stream = Self.safeReadView(from: controller, key: "streamView") ?? root
            if !isLiveLayoutProtected(stream: stream, writingView: nil, requested: .zero) {
                for key in ["streamPlayerView", "liveBackgroundView", "liveCoverImageView", "liveCoverBlurView", "gaussMaskView"] {
                    if let v = Self.safeReadView(from: stream, key: key) ?? Self.safeReadView(from: controller, key: key) {
                        expandMediaPath(v, root: root)
                    }
                }
                if let gradient = Self.safeReadView(from: stream, key: "bottomGradientView") ?? Self.safeReadView(from: controller, key: "bottomGradientView") {
                    alignLiveGradient(gradient, root: root, stream: stream)
                }
            }
        }

        if isClass(controller, named: "AWEFeedTableViewController") {
            updateSnapshot(for: controller)
        }
    }

    private func expandAlbumMedia(in container: UIView, root: UIView) {
        var queue: [UIView] = [container]
        var visited = 0
        while !queue.isEmpty && visited < 120 {
            let view = queue.removeFirst()
            visited += 1
            if Self.albumSurfaceClasses.contains(where: { isClass(view, named: $0) }) {
                if canExpand(view: view, owner: nearestController(from: view)) {
                    expandMediaPath(view, root: root)
                } else {
                    restoreViewState(view)
                }
                continue
            }
            queue.append(contentsOf: view.subviews)
        }
    }

    private func expandMediaPath(_ content: UIView, root: UIView) {
        guard content !== root,
              content.isDescendant(of: root),
              let superview = content.superview,
              let window = content.window else {
            return
        }
        let stream = liveStreamContainer(for: content)
        if let stream, isLiveLayoutProtected(stream: stream, writingView: nil, requested: .zero) {
            restoreViewState(content)
            return
        }
        let native = nativeFrame(for: content, fallback: content.frame)
        guard let target = expandedFrame(for: content, requested: native) else {
            return
        }
        let canvas = superview.convert(target, to: window)
        rememberFrame(view: content, original: native, applied: target)
        LKFeedHookTable.shared.withBypass {
            UIView.performWithoutAnimation {
                content.frame = target
                content.setNeedsLayout()
            }
        }
        allowMediaOverflow(for: content, canvas: canvas)
        expandMetalDrawablesIfNeeded(in: content, originalHeight: native.height)
    }

    private func expandMetalDrawablesIfNeeded(in render: UIView, originalHeight: CGFloat) {
        guard Self.videoRendererClasses.contains(where: { isClass(render, named: $0) }) else { return }
        for child in render.subviews where isClass(child, named: "TTMetalViewVP") && child.transform.isIdentity {
            let native = nativeFrame(for: child, fallback: child.frame)
            guard let target = LKFeedViewportMath.drawableAspectExpandedFrame(
                nativeDrawable: native,
                originalContainerHeight: originalHeight,
                expandedContainerHeight: render.bounds.height,
                containerWidth: render.bounds.width,
                containerMidX: render.bounds.midX
            ) else {
                continue
            }
            rememberFrame(view: child, original: native, applied: target)
            LKFeedHookTable.shared.withBypass {
                UIView.performWithoutAnimation {
                    child.frame = target
                    child.setNeedsLayout()
                }
            }
        }
    }

    private func alignLiveGradient(_ gradient: UIView, root: UIView, stream: UIView) {
        guard let window = root.window, gradient !== root, gradient.isDescendant(of: root) else { return }
        let surface = (objc_getAssociatedObject(gradient, &lkFeedSurfaceKey) as? LKFeedSurfaceState)
            ?? {
                let s = LKFeedSurfaceState(root: root, isGradient: true)
                s.liveStream = stream
                objc_setAssociatedObject(gradient, &lkFeedSurfaceKey, s, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
                return s
            }()
        let current = gradient.transform
        let native = (surface.isShifted && current == surface.appliedTransform) ? surface.originalTransform : current
        guard native.a == 1, native.b == 0, native.c == 0, native.d == 1 else { return }
        var frame = gradient.convert(gradient.bounds, to: window)
        frame.origin.y -= current.ty - native.ty
        let delta = window.bounds.maxY - frame.maxY
        guard delta.isFinite, delta >= -1, delta <= LKFeedViewportMath.maxBottomGapToExpand,
              abs(frame.width - window.bounds.width) <= 1 else {
            return
        }
        var target = native
        target.ty += delta
        surface.originalTransform = native
        surface.appliedTransform = target
        surface.isShifted = true
        trackedViews.add(gradient)
        LKFeedHookTable.shared.withBypass {
            if current != target {
                UIView.performWithoutAnimation {
                    gradient.transform = target
                }
            }
        }
        frame.origin.y += delta
        allowMediaOverflow(for: gradient, canvas: frame)
    }

    // MARK: - Primitive State Helpers

    private func hideDecorationWithMask(_ view: UIView) {
        var state = objc_getAssociatedObject(view, &lkFeedMaskKey) as? LKFeedMaskState
        if state == nil {
            let newState = LKFeedMaskState(view: view)
            newState.originalMask = view.layer.mask
            objc_setAssociatedObject(view, &lkFeedMaskKey, newState, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            objc_setAssociatedObject(view.layer, &lkFeedMaskKey, newState, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            trackedViews.add(view)
            state = newState
        }
        guard let state else { return }
        if view.layer.mask !== state.zeroMask {
            state.originalMask = view.layer.mask
            LKFeedHookTable.shared.withBypass {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                view.layer.mask = state.zeroMask
                CATransaction.commit()
            }
        }
    }

    private func clearBackgroundColor(_ view: UIView) {
        guard view.backgroundColor != .clear else { return }
        if objc_getAssociatedObject(view, &lkFeedColorKey) == nil {
            objc_setAssociatedObject(view, &lkFeedColorKey, LKFeedColorState(originalColor: view.backgroundColor), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            trackedViews.add(view)
        }
        LKFeedHookTable.shared.withBypass {
            UIView.performWithoutAnimation {
                view.backgroundColor = .clear
            }
        }
    }

    private func allowMediaOverflow(for owner: UIView, canvas: CGRect) {
        guard let window = owner.window else { return }
        var needed: [UIView] = []
        var cursor: UIView? = owner
        var steps = 0
        while let current = cursor, current !== window, steps < 24 {
            let boundsInWindow = current.convert(current.bounds, to: window)
            if boundsInWindow.maxY < canvas.maxY - 0.5 &&
                (current.clipsToBounds || objc_getAssociatedObject(current, &lkFeedClipKey) != nil) {
                needed.append(current)
            }
            cursor = current.superview
            steps += 1
        }
        guard !needed.isEmpty else { return }
        let owned = (objc_getAssociatedObject(owner, &lkFeedOwnedClipKey) as? NSHashTable<UIView>)
            ?? {
                let table = NSHashTable<UIView>.weakObjects()
                objc_setAssociatedObject(owner, &lkFeedOwnedClipKey, table, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
                trackedViews.add(owner)
                return table
            }()
        for ancestor in needed {
            let state = (objc_getAssociatedObject(ancestor, &lkFeedClipKey) as? LKFeedClipState)
                ?? {
                    let s = LKFeedClipState(originalClips: ancestor.clipsToBounds)
                    objc_setAssociatedObject(ancestor, &lkFeedClipKey, s, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
                    objc_setAssociatedObject(ancestor.layer, &lkFeedClipKey, s, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
                    trackedViews.add(ancestor)
                    return s
                }()
            state.owners.add(owner)
            owned.add(ancestor)
            if ancestor.clipsToBounds {
                LKFeedHookTable.shared.withBypass {
                    ancestor.clipsToBounds = false
                }
            }
        }
    }

    private func restoreOwnedClipping(for owner: UIView) {
        guard let owned = objc_getAssociatedObject(owner, &lkFeedOwnedClipKey) as? NSHashTable<UIView> else {
            return
        }
        for ancestor in owned.allObjects {
            guard let state = objc_getAssociatedObject(ancestor, &lkFeedClipKey) as? LKFeedClipState else {
                continue
            }
            state.owners.remove(owner)
            if state.owners.allObjects.isEmpty {
                objc_setAssociatedObject(ancestor, &lkFeedClipKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
                objc_setAssociatedObject(ancestor.layer, &lkFeedClipKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
                if !ancestor.clipsToBounds && state.originalClips {
                    ancestor.clipsToBounds = true
                }
            }
        }
        objc_setAssociatedObject(owner, &lkFeedOwnedClipKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    private func nativeFrame(for view: UIView, fallback: CGRect) -> CGRect {
        if let geo = objc_getAssociatedObject(view, &lkFeedGeometryKey) as? LKFeedGeometryState,
           geo.parent === view.superview,
           geo.window === view.window,
           geo.windowBounds == view.window?.bounds,
           geo.applied == view.frame {
            return geo.original
        }
        return fallback
    }

    private func rememberFrame(view: UIView, original: CGRect, applied: CGRect) {
        guard original != applied else { return }
        let geo = LKFeedGeometryState(
            parent: view.superview,
            window: view.window,
            windowBounds: view.window?.bounds ?? .zero,
            original: original,
            applied: applied
        )
        objc_setAssociatedObject(view, &lkFeedGeometryKey, geo, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        trackedViews.add(view)
    }

    private func expandedFrame(for view: UIView, requested: CGRect) -> CGRect? {
        guard let superview = view.superview, let window = view.window else { return nil }
        let inWindow = superview.convert(requested, to: window)
        let canvas = pageCanvas(for: view, in: window)
        guard let expandedInWindow = LKFeedViewportMath.expandedFrameInWindow(
            currentInWindow: inWindow,
            canvas: canvas,
            windowBounds: window.bounds,
            safeAreaTop: window.safeAreaInsets.top
        ) else {
            return nil
        }
        return superview.convert(expandedInWindow, from: window)
    }

    private func pageCanvas(for view: UIView, in window: UIWindow) -> CGRect {
        var canvas = window.bounds
        var page: UIView?
        var cursor: UIView? = view
        while let current = cursor, current !== window {
            if isClass(current, named: "AWEFeedTableView") || isClass(current, named: "AWEAwemeDetailTableView") {
                let viewport = current.convert(current.bounds, to: window)
                if let page {
                    let pageFrame = page.convert(page.bounds, to: window)
                    let top = viewport.minY - window.bounds.minY
                    if abs(viewport.width - window.bounds.width) <= 1,
                       top >= -1, top <= window.safeAreaInsets.top + 64,
                       viewport.height >= window.bounds.height * 0.65,
                       pageFrame.height >= viewport.height * 0.65 {
                        canvas.origin.x = viewport.minX
                        canvas.origin.y = pageFrame.minY
                        canvas.size.height = window.bounds.maxY - viewport.minY
                        return canvas
                    }
                }
                return canvas
            }
            if let vc = current.next as? UIViewController, isPageController(vc) {
                page = current
                let viewport = current.convert(current.bounds, to: window)
                if abs(viewport.width - window.bounds.width) <= 1 {
                    canvas.origin.x = viewport.minX
                }
            }
            cursor = current.superview
        }
        return canvas
    }

    // MARK: - Exclusion Guards

    private func canExpand(view: UIView, owner: UIViewController?) -> Bool {
        guard isEnabled,
              UIApplication.shared.applicationState == .active,
              let window = view.window,
              window.bounds.height > window.bounds.width else {
            return false
        }
        var cursor: UIView? = view
        while let current = cursor, current !== window {
            if current.isHidden || current.alpha < 0.01 { return false }
            if isClass(current, named: "AFDSlidesView") &&
                (Self.safeReadBool(from: current, key: "isPinching") || Self.safeReadBool(from: current, key: "albumContentShrink")) {
                return false
            }
            let t = current.transform
            if !t.tx.isFinite || abs(t.a - 1) > 0.001 || abs(t.d - 1) > 0.001 || abs(t.b) > 0.001 || abs(t.c) > 0.001 || abs(t.ty) > 1 {
                return false
            }
            cursor = current.superview
        }
        guard let owner else { return false }
        if owner.transitionCoordinator != nil || owner.navigationController?.transitionCoordinator != nil {
            return false
        }
        if isLiveHandoffActive(owner) || isAlbumShrunk(owner) {
            return false
        }
        return isNormalContext(owner)
    }

    private func isNormalContext(_ vc: UIViewController) -> Bool {
        var child = vc
        var cursor: UIViewController? = vc
        var depth = 0
        while let current = cursor, depth < 32 {
            let name = NSStringFromClass(type(of: current))
            let showingRelatedMix = Self.safeReadBool(from: current, key: "isShowingRelatedMixViewController")
            if LKFeedViewportMath.isExcludedControllerClass(name, isShowingRelatedMix: showingRelatedMix) {
                return false
            }
            for routeKey in ["referString", "enterFrom", "scene"] {
                if let route = Self.safeReadObject(from: current, key: routeKey) as? String,
                   LKFeedViewportMath.isExcludedRouteValue(route) {
                    return false
                }
            }
            if let nav = current as? UINavigationController, nav.visibleViewController !== child {
                return false
            }
            if let tab = current as? UITabBarController, tab.selectedViewController !== child {
                return false
            }
            child = current
            cursor = current.parent
            depth += 1
        }
        return cursor == nil
    }

    private func isLiveHandoffActive(_ vc: UIViewController) -> Bool {
        guard isClass(vc, named: "AWELiveNewPreStreamViewController") else { return false }
        if objc_getAssociatedObject(vc, &lkFeedLiveHandoffKey) != nil { return true }
        if Self.safeReadBool(from: vc, key: "willEnterLiveRoom") || Self.safeReadBool(from: vc, key: "roomEntered") {
            return true
        }
        if let ctx = Self.safeReadObject(from: vc, key: "pageContext"), Self.safeReadBool(from: ctx, key: "roomEntered") {
            return true
        }
        return false
    }

    private func isLiveLayoutProtected(stream: UIView, writingView: UIView?, requested: CGRect) -> Bool {
        var owner = nearestController(from: stream)
        while let current = owner, !isClass(current, named: "AWELiveNewPreStreamViewController") {
            owner = current.parent
        }
        if let owner, isLiveHandoffActive(owner) { return true }
        let vm = owner.flatMap { Self.safeReadObject(from: $0, key: "viewModel") }
        if let vm {
            if Self.safeReadBool(from: vm, key: "isPkOrMultiLink")
                || Self.safeReadBool(from: vm, key: "isPKOrMultilinkerScene")
                || Self.safeReadBool(from: vm, key: "isUserLinkMicRoom") {
                return true
            }
            if let interact = Self.safeReadObject(from: vm, key: "interactListModel"),
               let users = Self.safeReadObject(from: interact, key: "users") as? NSArray,
               users.count > 1 {
                return true
            }
            if isRoomComposed(Self.safeReadObject(from: vm, key: "room")) {
                return true
            }
        }
        if isRoomComposed(Self.safeReadObject(from: stream, key: "room")) {
            return true
        }
        if let player = Self.safeReadView(from: stream, key: "streamPlayerView"),
           player !== stream, player.isDescendant(of: stream),
           let superview = player.superview {
            let native = (player === writingView) ? requested : nativeFrame(for: player, fallback: player.frame)
            let frameInStream = superview.convert(native, to: stream)
            if LKFeedViewportMath.isLivePlayerInset(playerFrame: frameInStream, streamBounds: stream.bounds) {
                return true
            }
        }
        return false
    }

    private func isRoomComposed(_ room: AnyObject?) -> Bool {
        guard let room else { return false }
        if Self.safeReadBool(from: room, key: "isMultiPKOnGoing")
            || Self.safeReadBool(from: room, key: "isPKOnGoing")
            || Self.safeReadBool(from: room, key: "withLinkmic")
            || Self.safeReadBool(from: room, key: "liveTypeLinkmic") {
            return true
        }
        if Self.safeReadInt(from: room, key: "linkerMap_Count") > 1 {
            return true
        }
        return false
    }

    private func isAlbumShrunk(_ vc: UIViewController) -> Bool {
        var cursor: UIViewController? = vc
        var depth = 0
        while let current = cursor, depth < 16 {
            if isClass(current, named: "_TtC19AWEMultiContentImpl32RichContentNewListViewController") {
                let sel = NSSelectorFromString("getShrinkState:")
                if let m = class_getInstanceMethod(type(of: current), sel),
                   method_getNumberOfArguments(m) == 3 {
                    typealias Fn = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<UIEdgeInsets>) -> Bool
                    var insets = UIEdgeInsets.zero
                    let fn = unsafeBitCast(method_getImplementation(m), to: Fn.self)
                    return fn(current, sel, &insets)
                }
            }
            cursor = current.parent
            depth += 1
        }
        return false
    }

    // MARK: - Helpers

    private func liveStreamContainer(for view: UIView) -> UIView? {
        var cursor: UIView? = view.superview
        while let current = cursor {
            if isLiveStream(current) { return current }
            cursor = current.superview
        }
        return nil
    }

    private func isLiveStream(_ view: UIView) -> Bool {
        Self.liveStreamClasses.contains { isClass(view, named: $0) }
    }

    private func isAlbumCell(_ view: UIView) -> Bool {
        Self.albumCellClasses.contains { isClass(view, named: $0) }
    }

    private func isPageController(_ vc: UIViewController) -> Bool {
        Self.pageControllerClasses.contains { isClass(vc, named: $0) }
    }

    private func owningMediaController(for view: UIView) -> UIViewController? {
        var cursor = nearestController(from: view)
        var depth = 0
        while let current = cursor, depth < 16 {
            if isPageController(current) { return current }
            cursor = current.parent
            depth += 1
        }
        return nil
    }

    private func nearestController(from view: UIView) -> UIViewController? {
        var responder: UIResponder? = view
        var depth = 0
        while let current = responder, depth < 48 {
            if let vc = current as? UIViewController { return vc }
            responder = current.next
            depth += 1
        }
        return nil
    }

    private func isClass(_ obj: AnyObject, named name: String) -> Bool {
        guard let cls = NSClassFromString(name) else { return false }
        return obj.isKind(of: cls)
    }

    private func depth(of view: UIView) -> Int {
        var d = 0
        var c = view.superview
        while let cur = c {
            d += 1
            c = cur.superview
        }
        return d
    }

    private func recomputeCounters() {
        let views = trackedViews.allObjects
        expandedMediaCount = views.filter { objc_getAssociatedObject($0, &lkFeedGeometryKey) != nil }.count
        maskedLayerCount = views.filter { objc_getAssociatedObject($0, &lkFeedMaskKey) != nil }.count
        unclippedCount = views.filter { objc_getAssociatedObject($0, &lkFeedClipKey) != nil }.count
    }

    /// Safe KVC-free object reader using ObjC getter selector or `_<key>`/`<key>` ivar lookup.
    static func safeReadObject(from obj: AnyObject, key: String) -> AnyObject? {
        let cls: AnyClass = object_getClass(obj) ?? type(of: obj)
        let sel = NSSelectorFromString(key)
        if let m = class_getInstanceMethod(cls, sel),
           method_getNumberOfArguments(m) == 2 {
            let ret = method_copyReturnType(m)
            let isObj = (ret.pointee == CChar(bitPattern: UInt8(ascii: "@")))
            free(ret)
            if isObj {
                typealias Getter = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?
                let fn = unsafeBitCast(method_getImplementation(m), to: Getter.self)
                return fn(obj, sel)?.takeUnretainedValue()
            }
        }
        for ivarName in ["_\(key)", key] {
            if let ivar = class_getInstanceVariable(cls, ivarName),
               let enc = ivar_getTypeEncoding(ivar),
               enc.pointee == CChar(bitPattern: UInt8(ascii: "@")) {
                return object_getIvar(obj, ivar) as AnyObject?
            }
        }
        return nil
    }

    static func safeReadView(from obj: AnyObject, key: String) -> UIView? {
        safeReadObject(from: obj, key: key) as? UIView
    }

    static func safeReadBool(from obj: AnyObject, key: String) -> Bool {
        let cls: AnyClass = object_getClass(obj) ?? type(of: obj)
        let sel = NSSelectorFromString(key)
        if let m = class_getInstanceMethod(cls, sel),
           method_getNumberOfArguments(m) == 2 {
            let ret = method_copyReturnType(m)
            let ch = Character(UnicodeScalar(UInt8(bitPattern: ret.pointee)))
            free(ret)
            if ch == "B" || ch == "c" {
                typealias Getter = @convention(c) (AnyObject, Selector) -> Bool
                let fn = unsafeBitCast(method_getImplementation(m), to: Getter.self)
                return fn(obj, sel)
            }
        }
        return false
    }

    static func safeReadInt(from obj: AnyObject, key: String) -> Int {
        let cls: AnyClass = object_getClass(obj) ?? type(of: obj)
        let sel = NSSelectorFromString(key)
        if let m = class_getInstanceMethod(cls, sel),
           method_getNumberOfArguments(m) == 2 {
            let ret = method_copyReturnType(m)
            let ch = Character(UnicodeScalar(UInt8(bitPattern: ret.pointee)))
            free(ret)
            if "qQiIsSlL".contains(ch) {
                typealias Getter = @convention(c) (AnyObject, Selector) -> Int
                let fn = unsafeBitCast(method_getImplementation(m), to: Getter.self)
                return fn(obj, sel)
            }
            if ch == "@" {
                if let num = safeReadObject(from: obj, key: key) as? NSNumber {
                    return num.intValue
                }
            }
        }
        for ivarName in ["_\(key)", key] {
            if let ivar = class_getInstanceVariable(cls, ivarName),
               let enc = ivar_getTypeEncoding(ivar) {
                let ch = Character(UnicodeScalar(UInt8(bitPattern: enc.pointee)))
                if ch == "@" {
                    if let num = object_getIvar(obj, ivar) as? NSNumber {
                        return num.intValue
                    }
                } else if "qQiIsSlL".contains(ch) {
                    let base = Unmanaged.passUnretained(obj).toOpaque()
                    let ptr = base.advanced(by: ivar_getOffset(ivar))
                    switch ch {
                    case "q": return Int(ptr.load(as: Int64.self))
                    case "Q": return Int(truncatingIfNeeded: ptr.load(as: UInt64.self))
                    case "i": return Int(ptr.load(as: Int32.self))
                    case "I": return Int(ptr.load(as: UInt32.self))
                    case "s": return Int(ptr.load(as: Int16.self))
                    case "S": return Int(ptr.load(as: UInt16.self))
                    case "l": return ptr.load(as: Int.self)
                    case "L": return Int(truncatingIfNeeded: ptr.load(as: UInt.self))
                    default: break
                    }
                }
            }
        }
        return -1
    }
}
#endif
