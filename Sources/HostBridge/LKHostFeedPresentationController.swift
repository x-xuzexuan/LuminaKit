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

    public static func isExcludedRouteValue(_ value: String?) -> Bool {
        guard let value, !value.isEmpty else { return false }
        let lowered = value.lowercased()
        return lowered.contains("search") || lowered == "co_play_watch"
    }

    public static func isLivePlayerInset(playerFrame: CGRect, streamBounds: CGRect) -> Bool {
        guard playerFrame.width > 0, playerFrame.height > 0 else { return false }
        return playerFrame.minX > streamBounds.minX + 1
            || playerFrame.maxX < streamBounds.maxX - 1
            || playerFrame.minY > streamBounds.minY + 1
            || playerFrame.maxY < streamBounds.maxY - 1
    }
}

/// Pure-Swift filter verifying whether a host tab bar's direct wrapper superview is safe to make
/// transparent (never clearing full-screen page containers or scroll-view hosts).
public enum LKBottomChromeFilter {
    public static let maxWrapperHeight: CGFloat = 132
    public static let minWidthRatio: CGFloat = 0.78

    public static func isClearableBottomBarWrapper(
        frameInWindow: CGRect,
        windowBounds: CGRect,
        hasScrollContent: Bool,
        isWindow: Bool
    ) -> Bool {
        guard !isWindow, !hasScrollContent,
              windowBounds.width > 0, windowBounds.height > 0,
              frameInWindow.height > 0, frameInWindow.height <= maxWrapperHeight,
              frameInWindow.width >= windowBounds.width * minWidthRatio,
              frameInWindow.maxY >= windowBounds.maxY - 6 else {
            return false
        }
        return true
    }

    public static func isBottomDecorationClassName(_ className: String) -> Bool {
        className == "AWENormalModeTabBarBlurView"
            || className == "AWETabBarSkinContainerView"
    }
}

#if canImport(UIKit)
import UIKit
import ObjectiveC.runtime
import os.lock
import LuminaCore

private typealias LKChromeVoidIMP = @convention(c) (UnsafeRawPointer, Selector) -> Void
private typealias LKChromeObjSetterIMP = @convention(c) (UnsafeRawPointer, Selector, UnsafeRawPointer?) -> Void

private final class LKBottomChromeHookState: @unchecked Sendable {
    static let shared = LKBottomChromeHookState()

    private let lock: UnsafeMutablePointer<os_unfair_lock_s>
    var isEnabled = false
    private var origVoidIMPs: [String: LKChromeVoidIMP] = [:]
    private var origSnapshotSetter: LKChromeObjSetterIMP?

    private init() {
        lock = UnsafeMutablePointer<os_unfair_lock_s>.allocate(capacity: 1)
        lock.initialize(to: os_unfair_lock_s())
    }

    func setEnabled(_ enabled: Bool) {
        os_unfair_lock_lock(lock)
        isEnabled = enabled
        os_unfair_lock_unlock(lock)
    }

    func registerVoidIMP(key: String, imp: LKChromeVoidIMP) {
        os_unfair_lock_lock(lock)
        origVoidIMPs[key] = imp
        os_unfair_lock_unlock(lock)
    }

    func voidIMP(key: String) -> (LKChromeVoidIMP?, Bool) {
        os_unfair_lock_lock(lock)
        defer { os_unfair_lock_unlock(lock) }
        return (origVoidIMPs[key], isEnabled)
    }

    func registerSnapshotSetter(_ imp: LKChromeObjSetterIMP) {
        os_unfair_lock_lock(lock)
        origSnapshotSetter = imp
        os_unfair_lock_unlock(lock)
    }

    func snapshotSetter() -> (LKChromeObjSetterIMP?, Bool) {
        os_unfair_lock_lock(lock)
        defer { os_unfair_lock_unlock(lock) }
        return (origSnapshotSetter, isEnabled)
    }
}

private func lkHideViewImmediately(_ viewPtr: UnsafeRawPointer) {
    let viewBits = UInt(bitPattern: viewPtr)
    MainActor.assumeIsolated {
        guard let ptr = UnsafeRawPointer(bitPattern: viewBits) else { return }
        let view = Unmanaged<UIView>.fromOpaque(ptr).takeUnretainedValue()
        view.alpha = 0.0
        view.isHidden = true
        view.backgroundColor = .clear
        view.layer.opacity = 0.0
        view.layer.isHidden = true
    }
}

private let lkBlurViewLayoutC: LKChromeVoidIMP = { objPtr, sel in
    let key = "AWENormalModeTabBarBlurView:\(NSStringFromSelector(sel))"
    let (orig, enabled) = LKBottomChromeHookState.shared.voidIMP(key: key)
    orig?(objPtr, sel)
    if enabled && Thread.isMainThread {
        lkHideViewImmediately(objPtr)
    }
}

private let lkSkinViewLayoutC: LKChromeVoidIMP = { objPtr, sel in
    let key = "AWETabBarSkinContainerView:\(NSStringFromSelector(sel))"
    let (orig, enabled) = LKBottomChromeHookState.shared.voidIMP(key: key)
    orig?(objPtr, sel)
    if enabled && Thread.isMainThread {
        lkHideViewImmediately(objPtr)
    }
}

private let lkSnapshotSetterC: LKChromeObjSetterIMP = { objPtr, sel, argPtr in
    let (orig, enabled) = LKBottomChromeHookState.shared.snapshotSetter()
    orig?(objPtr, sel, argPtr)
    if enabled && Thread.isMainThread, let argPtr {
        let argBits = UInt(bitPattern: argPtr)
        MainActor.assumeIsolated {
            guard let ptr = UnsafeRawPointer(bitPattern: argBits) else { return }
            let obj = Unmanaged<AnyObject>.fromOpaque(ptr).takeUnretainedValue()
            if let view = obj as? UIView {
                view.alpha = 0.0
                view.isHidden = true
                view.backgroundColor = .clear
                view.layer.opacity = 0.0
                view.layer.isHidden = true
            }
        }
    }
}

/// Safe, zero-global-swizzle feed & bottom-bar chrome coordinator.
///
/// NOTE: Previous M2.9 builds globally swizzled `UIView.setBackgroundColor:`,
/// `UIView.setClipsToBounds:`, `CALayer.setMasksToBounds:`, and `CALayer.setMask:`
/// which caused severe `Fence Hang 9000+ ms` stalls, dropped corner clipping
/// (square avatars & badges), and corrupted backgrounds across Douyin and Settings.
///
/// M2.12 keeps ZERO global `UIView`/`CALayer` hooks while targeting ONLY Douyin's own
/// native bottom-bar chrome classes (`AWENormalModeTabBar`, `AWENormalModeTabBarBlurView`,
/// `AWETabBarSkinContainerView`, and `AWEFeedTableViewController.tabbarSnapshotView`)
/// plus safe narrow wrapper containers so the area behind the floating Liquid Glass dock
/// stays genuinely transparent with zero ghost native icons.
@MainActor
public final class LKHostFeedPresentationController {
    public static let shared = LKHostFeedPresentationController()

    private static let barBackgroundKeys = [
        "backgroundView",
        "skinContainerView",
        "separatorLine",
        "awe_blurView",
        "darkBackgroundImageView",
        "lightBackgroundImageView",
        "compactModeBackgroundView",
    ]

    private struct SavedViewState {
        let backgroundColor: UIColor?
        let isOpaque: Bool
        let isHidden: Bool
        let alpha: CGFloat
    }

    public private(set) var isEnabled = false
    private var hasInstalledTargetedHooks = false

    private let trackedBars = NSHashTable<UIView>.weakObjects()
    private let trackedDecorations = NSHashTable<UIView>.weakObjects()
    private let trackedSnapshots = NSHashTable<UIView>.weakObjects()
    private let trackedWrappers = NSHashTable<UIView>.weakObjects()
    private let savedStates = NSMapTable<UIView, SavedStateBox>.weakToStrongObjects()

    private final class SavedStateBox {
        let value: SavedViewState
        init(_ value: SavedViewState) { self.value = value }
    }

    private init() {}

    public var diagnosticSummary: String {
        let supSummary = LKHostTabBarSuppressor.shared.diagnosticSummary
        return "safe-mode=\(isEnabled ? "ON" : "OFF")(globalHooks=0,bars=\(trackedBars.allObjects.count),blurs=\(trackedDecorations.allObjects.count),snaps=\(trackedSnapshots.allObjects.count),wraps=\(trackedWrappers.allObjects.count)) \(supSummary)"
    }

    public func setEnabled(_ enabled: Bool, window: UIWindow?, leafVC: UIViewController? = nil) {
        guard LKHostLifecycleObserver.isSafeToActivateInCurrentProcess else { return }
        if !enabled {
            let wasEnabled = isEnabled
            isEnabled = false
            LKBottomChromeHookState.shared.setEnabled(false)
            if wasEnabled {
                restoreAll()
            }
            return
        }
        installTargetedChromeHooksIfNeeded()
        isEnabled = true
        LKBottomChromeHookState.shared.setEnabled(true)
        if let window {
            refresh(in: window, leafVC: leafVC)
        }
    }

    public func refresh(in window: UIWindow?, leafVC: UIViewController? = nil) {
        guard isEnabled, let window else { return }
        let barClass = NSClassFromString("AWENormalModeTabBar")
        let blurClass = NSClassFromString("AWENormalModeTabBarBlurView")
        let skinClass = NSClassFromString("AWETabBarSkinContainerView")

        var candidateWindows: [UIWindow] = [window]
        if let scene = window.windowScene {
            for w in scene.windows where w !== window && w.windowLevel == .normal && !String(describing: type(of: w)).hasPrefix("LK") {
                candidateWindows.append(w)
            }
        }

        func scan(_ view: UIView, in win: UIWindow, depth: Int) {
            guard depth < 18 else { return }
            if String(describing: type(of: view)).hasPrefix("LK") { return }
            if let barClass, view.isKind(of: barClass) {
                trackedBars.add(view)
                clearBarInternalChrome(view, in: win)
                LKHostTabBarSuppressor.shared.suppressAdditionalBar(view)
                return
            }
            if let blurClass, view.isKind(of: blurClass) {
                hideDecoration(view, into: trackedDecorations)
                return
            }
            if let skinClass, view.isKind(of: skinClass) {
                hideDecoration(view, into: trackedDecorations)
                return
            }
            for sub in view.subviews {
                scan(sub, in: win, depth: depth + 1)
            }
        }
        for w in candidateWindows {
            scan(w, in: w, depth: 0)
        }

        // Also hide any `tabbarSnapshotView` owned by `AWEFeedTableViewController` or active ancestors.
        var cursor: UIViewController? = leafVC ?? window.rootViewController
        var hops = 0
        while let current = cursor, hops < 10 {
            if let snap = Self.safeReadView(from: current, key: "tabbarSnapshotView") {
                hideDecoration(snap, into: trackedSnapshots)
            }
            for child in current.children {
                if let snap = Self.safeReadView(from: child, key: "tabbarSnapshotView") {
                    hideDecoration(snap, into: trackedSnapshots)
                }
            }
            cursor = current.parent
            hops += 1
        }
    }

    public func restoreAll() {
        for table in [trackedBars, trackedDecorations, trackedSnapshots, trackedWrappers] {
            for view in table.allObjects {
                if let box = savedStates.object(forKey: view) {
                    let s = box.value
                    view.backgroundColor = s.backgroundColor
                    view.isOpaque = s.isOpaque
                    view.isHidden = s.isHidden
                    view.alpha = s.alpha
                    view.layer.isHidden = s.isHidden
                    view.layer.opacity = Float(s.alpha)
                }
            }
            table.removeAllObjects()
        }
        savedStates.removeAllObjects()
    }

    private func saveStateIfNeeded(for view: UIView) {
        guard savedStates.object(forKey: view) == nil else { return }
        savedStates.setObject(
            SavedStateBox(SavedViewState(
                backgroundColor: view.backgroundColor,
                isOpaque: view.isOpaque,
                isHidden: view.isHidden,
                alpha: view.alpha
            )),
            forKey: view
        )
    }

    private func hideDecoration(_ view: UIView, into table: NSHashTable<UIView>) {
        saveStateIfNeeded(for: view)
        table.add(view)
        view.backgroundColor = .clear
        view.isOpaque = false
        view.alpha = 0.0
        view.isHidden = true
        view.layer.opacity = 0.0
        view.layer.isHidden = true
    }

    private func clearBarInternalChrome(_ bar: UIView, in window: UIWindow) {
        saveStateIfNeeded(for: bar)
        bar.backgroundColor = .clear
        bar.isOpaque = false
        if let tabBar = bar as? UITabBar {
            let clear = UITabBarAppearance()
            clear.configureWithTransparentBackground()
            clear.backgroundColor = .clear
            clear.backgroundEffect = nil
            clear.shadowColor = .clear
            tabBar.standardAppearance = clear
            tabBar.scrollEdgeAppearance = clear
        }
        for key in Self.barBackgroundKeys {
            if let bg = Self.safeReadView(from: bar, key: key), bg !== bar {
                hideDecoration(bg, into: trackedDecorations)
            }
        }
        // Clear any narrow bottom-only wrapper container directly wrapping `AWENormalModeTabBar`
        // (never touching full-screen page containers or scroll hosts).
        if let wrapper = bar.superview {
            let frameInWin = wrapper.convert(wrapper.bounds, to: window)
            let hasScroll = containsScrollView(wrapper, depth: 0)
            if LKBottomChromeFilter.isClearableBottomBarWrapper(
                frameInWindow: frameInWin,
                windowBounds: window.bounds,
                hasScrollContent: hasScroll,
                isWindow: wrapper === window
            ) {
                saveStateIfNeeded(for: wrapper)
                trackedWrappers.add(wrapper)
                wrapper.backgroundColor = .clear
                wrapper.isOpaque = false
            }
        }
    }

    private func containsScrollView(_ root: UIView, depth: Int) -> Bool {
        guard depth < 3 else { return false }
        if root is UIScrollView { return true }
        for sub in root.subviews {
            if containsScrollView(sub, depth: depth + 1) { return true }
        }
        return false
    }

    private func installTargetedChromeHooksIfNeeded() {
        guard !hasInstalledTargetedHooks else { return }
        hasInstalledTargetedHooks = true

        let targetedClasses: [(String, LKChromeVoidIMP)] = [
            ("AWENormalModeTabBarBlurView", lkBlurViewLayoutC),
            ("AWETabBarSkinContainerView", lkSkinViewLayoutC),
        ]
        for (className, imp) in targetedClasses {
            guard let cls = NSClassFromString(className) else { continue }
            for sel in [#selector(UIView.layoutSubviews), #selector(UIView.didMoveToWindow)] {
                guard let m = class_getInstanceMethod(cls, sel),
                      let enc = method_getTypeEncoding(m) else { continue }
                let key = "\(className):\(NSStringFromSelector(sel))"
                let orig = unsafeBitCast(method_getImplementation(m), to: LKChromeVoidIMP.self)
                LKBottomChromeHookState.shared.registerVoidIMP(key: key, imp: orig)
                let newIMP = unsafeBitCast(imp, to: IMP.self)
                if !class_addMethod(cls, sel, newIMP, enc) {
                    method_setImplementation(m, newIMP)
                }
            }
        }

        if let feedCls = NSClassFromString("AWEFeedTableViewController") {
            let sel = NSSelectorFromString("setTabbarSnapshotView:")
            if let m = class_getInstanceMethod(feedCls, sel),
               method_getNumberOfArguments(m) == 3,
               let enc = method_getTypeEncoding(m) {
                let orig = unsafeBitCast(method_getImplementation(m), to: LKChromeObjSetterIMP.self)
                LKBottomChromeHookState.shared.registerSnapshotSetter(orig)
                let newIMP = unsafeBitCast(lkSnapshotSetterC, to: IMP.self)
                if !class_addMethod(feedCls, sel, newIMP, enc) {
                    method_setImplementation(m, newIMP)
                }
            }
        }
    }

    // MARK: - Safe KVC-free ObjC Runtime Readers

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
