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

#if canImport(UIKit)
import UIKit
import ObjectiveC.runtime
import LuminaCore

/// Safe, zero-global-swizzle feed & chrome coordinator.
///
/// NOTE: Previous M2.9 builds globally swizzled `UIView.setBackgroundColor:`,
/// `UIView.setClipsToBounds:`, `CALayer.setMasksToBounds:`, and `CALayer.setMask:`
/// which caused severe `Fence Hang 9000+ ms` stalls, dropped corner clipping
/// (square avatars & badges), and corrupted backgrounds across Douyin and Settings.
///
/// M2.11 removes ALL global `UIView`/`CALayer` hooks completely and only performs
/// lightweight, lossless Objective-C property inspection helpers plus optional clearing
/// of the host tab bar's own blur/background container.
@MainActor
public final class LKHostFeedPresentationController {
    public static let shared = LKHostFeedPresentationController()

    public private(set) var isEnabled = false
    private let trackedBars = NSHashTable<UIView>.weakObjects()
    private let savedBarColors = NSMapTable<UIView, UIColor>.weakToStrongObjects()

    private init() {}

    public var diagnosticSummary: String {
        "safe-mode=\(isEnabled ? "ON" : "OFF")(globalHooks=0,bars=\(trackedBars.allObjects.count))"
    }

    public func setEnabled(_ enabled: Bool, window: UIWindow?) {
        guard LKHostLifecycleObserver.isSafeToActivateInCurrentProcess else { return }
        if !enabled {
            let wasEnabled = isEnabled
            isEnabled = false
            if wasEnabled {
                restoreAll()
            }
            return
        }
        isEnabled = true
        if let window {
            refresh(in: window)
        }
    }

    public func refresh(in window: UIWindow?) {
        guard isEnabled, let window else { return }
        guard let barClass = NSClassFromString("AWENormalModeTabBar") else { return }
        let blurClass = NSClassFromString("AWENormalModeTabBarBlurView")

        func scan(_ view: UIView, depth: Int) {
            guard depth < 8 else { return }
            if String(describing: type(of: view)).hasPrefix("LK") { return }
            if view.isKind(of: barClass) {
                trackedBars.add(view)
                clearBarBackgroundOnly(view)
                return
            }
            if let blurClass, view.isKind(of: blurClass) {
                clearBarBackgroundOnly(view)
                return
            }
            for sub in view.subviews {
                scan(sub, depth: depth + 1)
            }
        }
        scan(window, depth: 0)
    }

    public func restoreAll() {
        for bar in trackedBars.allObjects {
            if let orig = savedBarColors.object(forKey: bar) {
                bar.backgroundColor = orig
            }
        }
        trackedBars.removeAllObjects()
        savedBarColors.removeAllObjects()
    }

    private func clearBarBackgroundOnly(_ bar: UIView) {
        if let existing = bar.backgroundColor, existing != .clear {
            if savedBarColors.object(forKey: bar) == nil {
                savedBarColors.setObject(existing, forKey: bar)
            }
            bar.backgroundColor = .clear
        }
        if let tabBar = bar as? UITabBar {
            let clear = UITabBarAppearance()
            clear.configureWithTransparentBackground()
            clear.backgroundColor = .clear
            clear.backgroundEffect = nil
            clear.shadowColor = .clear
            tabBar.standardAppearance = clear
            tabBar.scrollEdgeAppearance = clear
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
