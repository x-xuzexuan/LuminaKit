import Foundation
import CoreGraphics

/// Pure-Swift geometry helper computing the temporary `CGAffineTransform` translation needed
/// to align a hidden host tab slot directly beneath the user's actual finger coordinate inside
/// our floating 4-tab Liquid Glass capsule (e.g. aligning Douyin's 5-slot `我` at ~90% W under
/// our 4-tab capsule's `我` at ~67% W).
public enum LKTabBarAlignmentMath {
    public static func translationDelta(
        fromHostSlotCenter slotCenter: CGPoint,
        toTouchPoint touchPoint: CGPoint
    ) -> CGPoint {
        CGPoint(
            x: touchPoint.x - slotCenter.x,
            y: touchPoint.y - slotCenter.y
        )
    }

    /// UIKit drops hit-tests when `alpha <= 0.01`. Keep redirect targets at `0.012` (visually invisible).
    public static let invisibleTouchAliveAlpha: CGFloat = 0.012

    public static func isAlphaTouchEligible(_ alpha: CGFloat) -> Bool {
        alpha > 0.01
    }
}

/// Pure-Swift hit-zone classifier for Apple's native iOS 26/27 floating `UITabBar` geometry
/// (`[4-tab capsule] + [gap] + [trailing UISearchTab circle]`), avoiding private subview class names.
public enum LKNativeDockHitZone: Equatable, Sendable {
    case tab(index: Int)
    case search
}

public enum LKNativeDockSlotGeometry {
    public static func classify(pointX: CGFloat, barWidth: CGFloat) -> LKNativeDockHitZone? {
        guard barWidth > 200 else { return nil }
        let capsuleLeft = max(16, barWidth * 0.05)
        let searchLeft = barWidth - max(88, barWidth * 0.235)
        let searchRight = barWidth - 10
        let capsuleRight = searchLeft - 12

        if pointX >= searchLeft && pointX <= searchRight {
            return .search
        }
        if pointX >= capsuleLeft && pointX <= capsuleRight && capsuleRight > capsuleLeft + 40 {
            let ratio = (pointX - capsuleLeft) / (capsuleRight - capsuleLeft)
            let rawIndex = Int((ratio * 4.0).rounded(.down))
            return .tab(index: min(max(rawIndex, 0), 3))
        }
        return nil
    }
}

#if canImport(UIKit)
import UIKit
import LuminaCore

public enum LKHostTabBarBindingMode: Equatable, Sendable {
    case standardUITabBar
    case customBottomStrip
    case unavailable(reason: String)

    public var summaryText: String {
        switch self {
        case .standardUITabBar: return "标准 UITabBarController 已绑定"
        case .customBottomStrip: return "宿主自定义底栏已安全绑定"
        case .unavailable(let reason): return "安全透传（\(reason)）"
        }
    }

    public var isBound: Bool {
        switch self {
        case .standardUITabBar, .customBottomStrip: return true
        case .unavailable: return false
        }
    }
}

public struct LKHostTabBarSnapshot: Equatable, Sendable {
    public var mode: LKHostTabBarBindingMode
    public var selectedTab: LKHostTabKind?
    public var detectedLabels: [String]
    public var bindingDetails: String
    public var friendsUnreadCount: Int
    public var messagesUnreadCount: Int

    public static let unbound = LKHostTabBarSnapshot(
        mode: .unavailable(reason: "尚未扫描到根底栏"),
        selectedTab: nil,
        detectedLabels: [],
        bindingDetails: "无",
        friendsUnreadCount: 0,
        messagesUnreadCount: 0
    )
}

/// Safe, non-invasive host tab bar discovery and forwarding adapter (100% public UIKit APIs).
///
/// Dispatch priority per tab:
/// 1. Standard `UITabBarController` (with titled items OR cleanly matched 4/5-slot backing controller)
/// 2. `UIControl` verified to hold REAL target-action pairs OR iOS 14+ `UIAction` event handlers
///    (never blindly trusts empty `UIControl` wrappers!)
/// 3. `UICollectionViewCell` via public `selectItem(at:)` + `delegate.collectionView(_:didSelectItemAt:)`
/// 4. **Coordinate-Aligned Native `UITouch` Redirect** (`prepareAlignedDirectTabTouch`):
///    Temporarily translates the visually invisible (`alpha = 0.012`) host tab bar container so the exact
///    host tab slot center sits literally beneath the user's finger, returning the real native responder
///    from `container.hitTest(_:with:)` so `bounds.contains`, `touch.location(in:)`, and bar-level
///    `UITapGestureRecognizer` slot math all succeed 100% natively!
@MainActor
public final class LKHostTabBarAdapter {
    private struct CustomTabBinding {
        weak var labelView: UIView?
        weak var slotRoot: UIView?
        weak var rawTouchTarget: UIView?
        weak var controlTarget: UIControl?
        weak var collectionView: UICollectionView?
        var collectionIndexPath: IndexPath?
        var mappedTabBarIndex: Int?
        /// Center of this tab slot in `customBarContainer`'s local untransformed coordinate space.
        var slotCenterInContainer: CGPoint
        var diagnosticTag: String

        /// Whether this tab has a real target-action `UIControl` or `UICollectionViewCell` trigger.
        /// Note: `mappedTabBarIndex` alone is NOT treated as sufficient on custom bars because hosts
        /// like Douyin lazily populate `viewControllers` (`count == 1` at launch) and drive switching
        /// through slot `UITapGestureRecognizer`s.
        var hasDirectControlOrCollectionTrigger: Bool {
            controlTarget != nil || (collectionView != nil && collectionIndexPath != nil)
        }
    }

    private weak var standardTabBarController: UITabBarController?
    private var standardTabIndexMap: [LKHostTabKind: Int] = [:]

    private weak var customBarContainer: UIView?
    private var customBindings: [LKHostTabKind: CustomTabBinding] = [:]
    private var inferredCustomSelectedTab: LKHostTabKind?
    private var lastFullScanAt: TimeInterval = -10
    private var lastFullScanBarSize: CGSize = .zero

    private var isHostBarCurrentlyHidden = false
    private var savedHostBarAlpha: CGFloat = 1.0
    private var savedHostBarHidden: Bool = false
    private var savedHostBarInteraction: Bool = true
    private var savedContainerTransform: CGAffineTransform = .identity

    // Coordinate-aligned redirect state (deduplicates repeated UIKit hitTest calls within one tap)
    private var alignmentRestoreGeneration: Int = 0
    private var lastRedirectTimestamp: TimeInterval = -1
    private var lastRedirectTab: LKHostTabKind?
    private weak var lastRedirectView: UIView?

    public private(set) var snapshot: LKHostTabBarSnapshot = .unbound
    public private(set) var lastActionDiagnostic: String = "无"

    public init() {}

    public func recordActionDiagnostic(_ text: String) {
        lastActionDiagnostic = text
    }

    /// Re-scans the key window hierarchy to locate or refresh the host bottom tab bar and dynamic unread badges.
    @discardableResult
    public func refresh(in window: UIWindow?) -> LKHostTabBarSnapshot {
        guard let window, let rootVC = window.rootViewController else {
            snapshot = .unbound
            return snapshot
        }

        // Light path: a bound custom bar is still alive and was fully scanned recently -> only refresh the
        // cheap dynamic bits (selected tab + badges). Full hierarchy walks every tap froze the UI on rapid taps.
        let nowTs = CACurrentMediaTime()
        if snapshot.mode == .customBottomStrip,
           let alive = customBarContainer, alive.window === window,
           !customBindings.isEmpty,
           nowTs - lastFullScanAt < 1.2,
           alive.bounds.size == lastFullScanBarSize {
            let selected = inferSelectedCustomTab(from: customBindings, backingTabVC: standardTabBarController) ?? inferredCustomSelectedTab
            inferredCustomSelectedTab = selected
            snapshot.selectedTab = selected
            snapshot.friendsUnreadCount = extractTabBadge(in: customBindings[.friends])
            snapshot.messagesUnreadCount = extractTabBadge(in: customBindings[.messages])
            return snapshot
        }

        let discoveredTabVC = findTabBarController(from: rootVC)

        // Path A: Standard UITabBarController with labeled items
        if let tabVC = discoveredTabVC {
            var indexMap: [LKHostTabKind: Int] = [:]
            var labels: [String] = []
            if let items = tabVC.tabBar.items {
                for (idx, item) in items.enumerated() {
                    let title = item.title ?? item.accessibilityLabel ?? ""
                    if !title.isEmpty { labels.append(title) }
                    if let kind = LKHostSceneClassifier.matchTabKind(from: title), indexMap[kind] == nil {
                        indexMap[kind] = idx
                    }
                }
            }
            if indexMap.count >= 3 {
                standardTabBarController = tabVC
                standardTabIndexMap = indexMap
                customBarContainer = nil
                customBindings.removeAll()

                let selected = indexMap.first(where: { $0.value == tabVC.selectedIndex })?.key
                let friendsBadge = parseBadgeCount(indexMap[.friends].flatMap { tabVC.tabBar.items?[$0].badgeValue })
                let messagesBadge = parseBadgeCount(indexMap[.messages].flatMap { tabVC.tabBar.items?[$0].badgeValue })
                let details = "UITabBarController(items=\(tabVC.tabBar.items?.count ?? 0), map=\(indexMap.count))"

                snapshot = LKHostTabBarSnapshot(
                    mode: .standardUITabBar,
                    selectedTab: selected,
                    detectedLabels: labels,
                    bindingDetails: details,
                    friendsUnreadCount: friendsBadge,
                    messagesUnreadCount: messagesBadge
                )
                return snapshot
            }
        }

        // Path B: Custom bottom bar strip (<= 116pt height anchored to bottom edge, >= 3 canonical tab labels)
        if let match = findCustomBottomBar(in: window, backingTabVC: discoveredTabVC) {
            // Check if the container's own responder chain exposes a backing UITabBarController.
            let effectiveTabVC = discoveredTabVC ?? findResponderTabBarController(from: match.container)
            standardTabBarController = effectiveTabVC
            standardTabIndexMap.removeAll()
            customBarContainer = match.container
            customBindings = match.bindings
            lastFullScanAt = CACurrentMediaTime()
            lastFullScanBarSize = match.container.bounds.size

            let detectedSelected = inferSelectedCustomTab(from: match.bindings, backingTabVC: effectiveTabVC) ?? inferredCustomSelectedTab
            inferredCustomSelectedTab = detectedSelected

            let friendsBadge = extractTabBadge(in: match.bindings[.friends])
            let messagesBadge = extractTabBadge(in: match.bindings[.messages])

            let centerPlusControl = findCenterPublishControl(in: match.container, bindings: match.bindings)
            LKHostTabBarSuppressor.shared.registerCenterControlToSuppress(centerPlusControl)

            let barFrame = untransformedFrame(of: match.container, in: window)
            let ancestorInfo = ancestorInteractionSummary(from: match.container, upTo: window)
            let sup = LKHostTabBarSuppressor.shared
            let totalCtrls = countAllActionableControls(in: match.container)
            let plusTag = centerPlusControl != nil ? "1" : "0"
            let header = "bar=\(shortClassName(match.container))(y=\(Int(barFrame.minY)),h=\(Int(barFrame.height)),a=\(String(format: "%.3f", match.container.alpha)),hid=\(match.container.isHidden ? 1 : 0),ue=\(match.container.isUserInteractionEnabled ? 1 : 0),ancOK=\(ancestorInfo ? 1 : 0),sup=\(sup.isSuppressing ? 1 : 0)/blk=\(sup.isBlockingHitTest ? 1 : 0),ctrls=\(totalCtrls),plusBlk=\(plusTag))"
            let detailsParts = LKHostTabKind.allCases.compactMap { kind -> String? in
                guard let b = match.bindings[kind] else { return nil }
                return "\(kind.displayTitle):\(b.diagnosticTag)"
            }
            let itemCount = effectiveTabVC?.tabBar.items?.count ?? 0
            let tabVCNote = effectiveTabVC.map { "TabVC=\(shortClassName($0))(\($0.viewControllers?.count ?? 0),items=\(itemCount),sel=\($0.selectedIndex))" } ?? "TabVC=none"

            snapshot = LKHostTabBarSnapshot(
                mode: .customBottomStrip,
                selectedTab: detectedSelected,
                detectedLabels: match.labels,
                bindingDetails: "\(header) | \(tabVCNote) | " + detailsParts.joined(separator: ", "),
                friendsUnreadCount: friendsBadge,
                messagesUnreadCount: messagesBadge
            )
            return snapshot
        }

        // Transient scan miss (host hid/moved its own bar during a push/pop): keep the shield and the last
        // good binding while the bound bar is still alive, instead of restoring the native bar (which flashed
        // the original bar + `[+]` over search/live/chat pages).
        if snapshot.mode == .customBottomStrip, let alive = customBarContainer, alive.window != nil,
           LKHostTabBarSuppressor.shared.isSuppressing {
            return snapshot
        }

        // Fail-safe passthrough: restore any previously hidden host bar and report unavailable cleanly.
        restoreHostTabBarIfNeeded()
        snapshot = LKHostTabBarSnapshot(
            mode: .unavailable(reason: "未识别到 3 个以上核心底栏入口，保留原底栏"),
            selectedTab: nil,
            detectedLabels: [],
            bindingDetails: "无",
            friendsUnreadCount: 0,
            messagesUnreadCount: 0
        )
        return snapshot
    }

    /// Safely hides or restores the bound host tab bar visually while keeping it alive in the hierarchy.
    /// Keeps `alpha = 0.012` (> 0.01) and `isUserInteractionEnabled = true` whenever direct touch redirect is used.
    public func setHostTabBarHidden(_ hidden: Bool) {
        guard snapshot.mode.isBound else {
            restoreHostTabBarIfNeeded()
            return
        }

        let targetView: UIView?
        switch snapshot.mode {
        case .standardUITabBar:
            targetView = standardTabBarController?.tabBar
        case .customBottomStrip:
            targetView = customBarContainer
        case .unavailable:
            targetView = nil
        }

        guard let targetView else { return }

        if hidden {
            if !isHostBarCurrentlyHidden {
                savedHostBarAlpha = targetView.alpha > 0.02 ? targetView.alpha : 1.0
                savedHostBarHidden = targetView.isHidden
                savedHostBarInteraction = targetView.isUserInteractionEnabled
                savedContainerTransform = targetView.transform
                isHostBarCurrentlyHidden = true
            }
            // ALWAYS permanently block touches & hide the native bar at rest (`a=0, hid=1, ue=0, blk=1`)
            // so center `[+]` Camera and launch/dismiss flashes can NEVER leak through.
            // Coordinate-aligned taps briefly unlock strictly for the exact target slot inside `prepareAlignedDirectTabTouch`.
            LKHostTabBarSuppressor.shared.suppress(targetView, blockHitTest: true)
        } else {
            restoreHostTabBarIfNeeded()
        }
    }

    public func restoreHostTabBarIfNeeded() {
        resetContainerAlignmentImmediately()
        // The suppressor restores the host's most recent REQUESTED alpha/hidden/interaction (e.g. hidden=true on
        // pushed pages). Never overwrite them with stale values captured at bind time (that re-showed the bar
        // on search/live/chat pages).
        LKHostTabBarSuppressor.shared.restore()
        guard isHostBarCurrentlyHidden else { return }
        if let bar = standardTabBarController?.tabBar, snapshot.mode == .standardUITabBar {
            bar.transform = savedContainerTransform
        }
        if let container = customBarContainer {
            container.transform = savedContainerTransform
        }
        isHostBarCurrentlyHidden = false
    }

    /// Coordinate-aligned native `UITouch` redirect for gesture-driven / responder-driven custom host tabs.
    /// Temporarily translates the visually invisible (`alpha = 0.012`) host tab bar container so the exact
    /// matching tab slot sits directly under the user's finger `(windowPoint.x, windowPoint.y)`, then returns
    /// the real native hit view from `customBarContainer.hitTest`.
    public func prepareAlignedDirectTabTouch(
        for kind: LKHostTabKind,
        at windowPoint: CGPoint,
        in window: UIWindow,
        event: UIEvent?
    ) -> UIView? {
        guard snapshot.mode == .customBottomStrip,
              let container = customBarContainer,
              let binding = customBindings[kind],
              !binding.hasDirectControlOrCollectionTrigger,
              container.window != nil else {
            return nil
        }

        let ts = event?.timestamp ?? CACurrentMediaTime()
        if lastRedirectTab == kind, abs(ts - lastRedirectTimestamp) <= 0.06, let cached = lastRedirectView {
            return cached
        }

        // Briefly unlock the permanently shielded bar strictly for this finger press on a validated capsule slot.
        // Auto-relocks to `a=0, hid=1, ue=0, blk=1` after 0.55s so `[+]` stays permanently dead.
        LKHostTabBarSuppressor.shared.beginAlignedTouchWindow(for: container, duration: 0.55) { [weak self] in
            self?.resetContainerAlignmentImmediately()
        }

        var usedDelta = CGPoint.zero
        let alignedHit = LKHostTabBarSuppressor.shared.withProgrammaticBypass { () -> UIView? in
            container.alpha = LKTabBarAlignmentMath.invisibleTouchAliveAlpha
            container.isHidden = false
            container.isUserInteractionEnabled = true

            // Reset any previous alignment transform and freshly sample label center so cold-start
            // layout adjustments never shift the wrong slot (e.g. center `+` Camera) under the finger.
            container.transform = savedContainerTransform
            let freshSlotCenter: CGPoint
            if let lbl = binding.labelView, lbl.window != nil {
                freshSlotCenter = lbl.convert(CGPoint(x: lbl.bounds.midX, y: lbl.bounds.midY), to: container)
            } else {
                freshSlotCenter = binding.slotCenterInContainer
            }
            let slotCenterInWindow = container.convert(freshSlotCenter, to: window)
            let delta = LKTabBarAlignmentMath.translationDelta(fromHostSlotCenter: slotCenterInWindow, toTouchPoint: windowPoint)
            usedDelta = delta
            container.transform = savedContainerTransform.translatedBy(x: delta.x, y: delta.y)

            let pointInContainer = container.convert(windowPoint, from: window)
            let candidate = container.hitTest(pointInContainer, with: event)
            // Strict slot guard: the aligned hit must belong to THIS tab's own slot view. Anything else
            // (center `+` Camera, neighbouring slot, stray control) falls back to the slot's known touch target.
            guard let raw = binding.rawTouchTarget else { return candidate }
            guard let candidate, candidate !== container else { return raw }
            if let suppressedPlus = LKHostTabBarSuppressor.shared.suppressedCenterControl,
               (candidate === suppressedPlus || candidate.isDescendant(of: suppressedPlus)) {
                return raw
            }
            if candidate === raw || candidate.isDescendant(of: raw) || raw.isDescendant(of: candidate) {
                return candidate
            }
            return raw
        }

        lastRedirectTimestamp = ts
        lastRedirectTab = kind
        lastRedirectView = alignedHit
        inferredCustomSelectedTab = kind
        snapshot.selectedTab = kind
        recordActionDiagnostic("redirect:\(kind.displayTitle) -> \(alignedHit.map { shortClassName($0) } ?? "nil")(dx=\(Int(usedDelta.x)),dy=\(Int(usedDelta.y)))")

        return alignedHit
    }

    private func resetContainerAlignmentImmediately() {
        alignmentRestoreGeneration += 1
        lastRedirectTab = nil
        lastRedirectView = nil
        if let container = customBarContainer, container.transform != savedContainerTransform {
            container.transform = savedContainerTransform
        }
    }

    /// Forwards a tap from `LKLiquidGlassDockView` programmatically via verified `UIControl`,
    /// `UICollectionView`, `UITabBarController` (`shouldSelect` + `selectedIndex` + `selectedViewController`
    /// + `didSelect` + `UITabBarDelegate`), or `accessibilityActivate()`.
    @discardableResult
    public func selectTab(_ kind: LKHostTabKind) -> Bool {
        switch snapshot.mode {
        case .standardUITabBar:
            guard let tabVC = standardTabBarController, let targetIndex = standardTabIndexMap[kind] else {
                recordActionDiagnostic("tab=\(kind.displayTitle) err=stdUnbound")
                return false
            }
            let trace = selectStandardTab(tabVC: tabVC, index: targetIndex)
            snapshot.selectedTab = kind
            recordActionDiagnostic("tab=\(kind.displayTitle) std \(trace)")
            return true

        case .customBottomStrip:
            guard let binding = customBindings[kind] else {
                recordActionDiagnostic("tab=\(kind.displayTitle) err=noBinding")
                return false
            }

            // 1. Verified UIControl with real targets / UIAction handlers.
            if let control = binding.controlTarget, fireVerifiedControl(control, inside: customBarContainer) {
                inferredCustomSelectedTab = kind
                snapshot.selectedTab = kind
                recordActionDiagnostic("tab=\(kind.displayTitle) path=Ctrl(\(shortClassName(control)))")
                return true
            }

            // 2. UICollectionViewCell selection + delegate callback.
            if let cv = binding.collectionView, let indexPath = binding.collectionIndexPath {
                cv.selectItem(at: indexPath, animated: false, scrollPosition: [])
                cv.delegate?.collectionView?(cv, didSelectItemAt: indexPath)
                inferredCustomSelectedTab = kind
                snapshot.selectedTab = kind
                recordActionDiagnostic("tab=\(kind.displayTitle) path=CV(\(indexPath.section):\(indexPath.item))")
                return true
            }

            // 3. Backing UITabBarController index mapping + UITabBarDelegate + accessibility fallback.
            if let tabVC = standardTabBarController, let idx = binding.mappedTabBarIndex {
                let trace = selectStandardTab(tabVC: tabVC, index: idx)
                let accHit = triggerAccessibilityActivate(on: binding)
                inferredCustomSelectedTab = kind
                snapshot.selectedTab = kind
                recordActionDiagnostic("tab=\(kind.displayTitle) path=TabVC[\(idx)] \(trace) acc=\(accHit)")
                return true
            }

            // 4. Last-resort accessibilityActivate() on the slot view if supported.
            let accHit = triggerAccessibilityActivate(on: binding)
            if accHit != "0" {
                inferredCustomSelectedTab = kind
                snapshot.selectedTab = kind
                recordActionDiagnostic("tab=\(kind.displayTitle) path=Acc(\(accHit))")
                return true
            }
            recordActionDiagnostic("tab=\(kind.displayTitle) path=MISS(\(binding.diagnosticTag))")
            return false

        case .unavailable:
            recordActionDiagnostic("tab=\(kind.displayTitle) err=unavailable")
            return false
        }
    }

    private func triggerAccessibilityActivate(on binding: CustomTabBinding) -> String {
        if let raw = binding.rawTouchTarget, raw.accessibilityActivate() {
            return "raw:\(shortClassName(raw))"
        }
        if let root = binding.slotRoot, root !== binding.rawTouchTarget, root.accessibilityActivate() {
            return "slot:\(shortClassName(root))"
        }
        if let lbl = binding.labelView, lbl !== binding.rawTouchTarget, lbl.accessibilityActivate() {
            return "lbl:\(shortClassName(lbl))"
        }
        return "0"
    }

    /// Direct native `UITouch` redirect for the active screen's top Search button when not backed by a real `UIControl`.
    public func directSearchTouchTargetIfNeeded(in window: UIWindow?) -> UIView? {
        guard let window else { return nil }
        for candidate in collectTopSearchCandidates(in: window) {
            if let ctrl = findVerifiedActionableControl(around: candidate, stoppingAt: window) {
                _ = ctrl
                return nil // Handled programmatically by triggerHostSearch(in:)
            }
            if candidate.window != nil && candidate.isUserInteractionEnabled && !candidate.isHidden && candidate.alpha > 0.01 {
                return candidate
            }
        }
        return nil
    }

    /// Safely locates and invokes the active screen's native Search button (top chrome region, y <= 170pt).
    @discardableResult
    public func triggerHostSearch(in window: UIWindow?, preferRightmost: Bool = true) -> Bool {
        guard let window else {
            recordActionDiagnostic("search err=noWindow")
            return false
        }
        let candidates = collectTopSearchCandidates(in: window)
        for candidate in candidates {
            if let control = findVerifiedActionableControl(around: candidate, stoppingAt: window),
               fireVerifiedControl(control, inside: nil) {
                recordActionDiagnostic("search path=Ctrl(\(shortClassName(control)))")
                return true
            }
            if candidate.accessibilityActivate() {
                recordActionDiagnostic("search path=Acc(\(shortClassName(candidate)))")
                return true
            }
            if let parent = candidate.superview, parent !== window, parent.accessibilityActivate() {
                recordActionDiagnostic("search path=ParentAcc(\(shortClassName(parent)))")
                return true
            }
        }

        // Fallback: geometry-ranked interactive icons in the top chrome (home: rightmost = Search;
        // Messages / Profile: second from right = Search, rightmost = `+` / menu).
        let icons = collectTopInteractiveIcons(in: window)
        let ordered = preferRightmost ? Array(icons.reversed()) : (icons.count >= 2 ? [icons[icons.count - 2]] : [])
        for icon in ordered.prefix(1) {
            if let control = findVerifiedActionableControl(around: icon, stoppingAt: window),
               fireVerifiedControl(control, inside: nil) {
                recordActionDiagnostic("search path=GeoCtrl(\(shortClassName(control)))")
                return true
            }
            if icon.accessibilityActivate() {
                recordActionDiagnostic("search path=GeoAcc(\(shortClassName(icon)))")
                return true
            }
        }
        let summary = icons.map { "\(shortClassName($0))@\(Int($0.convert($0.bounds, to: window).midX))" }.joined(separator: ",")
        recordActionDiagnostic("search path=MISS(cands=\(candidates.count),icons=[\(summary)])")
        return false
    }

    private func collectTopInteractiveIcons(in window: UIWindow) -> [UIView] {
        var results: [UIView] = []
        func walk(_ view: UIView, depth: Int) {
            guard depth < 12, !view.isHidden, view.alpha > 0.05 else { return }
            if shortClassName(view).hasPrefix("LK") { return }
            let frame = view.convert(view.bounds, to: window)
            if frame.minY >= 30 && frame.maxY <= 170 && frame.width >= 24 && frame.width <= 64
                && frame.height >= 24 && frame.height <= 64 {
                let interactive = (view is UIControl)
                    || (view.gestureRecognizers?.contains(where: { $0 is UITapGestureRecognizer }) == true)
                    || view.accessibilityTraits.contains(.button)
                if interactive && view.isUserInteractionEnabled {
                    results.append(view)
                    return
                }
            }
            for sub in view.subviews {
                walk(sub, depth: depth + 1)
            }
        }
        walk(window, depth: 0)
        return results.sorted {
            $0.convert($0.bounds, to: window).midX < $1.convert($1.bounds, to: window).midX
        }
    }

    // MARK: - Private Discovery & Strict Validation Helpers

    private func selectStandardTab(tabVC: UITabBarController, index: Int) -> String {
        let prevIndex = tabVC.selectedIndex
        let prevVC = tabVC.selectedViewController
        let targetVC = tabVC.viewControllers?[safe: index]
        var shouldSel = "nil"
        var didSel = 0
        var barItemSel = 0

        if let targetVC {
            if let allowed = tabVC.delegate?.tabBarController?(tabVC, shouldSelect: targetVC) {
                shouldSel = allowed ? "1" : "0"
            }
        }
        if tabVC.selectedIndex != index {
            tabVC.selectedIndex = index
        }
        if let targetVC, tabVC.selectedViewController !== targetVC {
            tabVC.selectedViewController = targetVC
        }
        if let targetVC, let delegate = tabVC.delegate {
            delegate.tabBarController?(tabVC, didSelect: targetVC)
            didSel = 1
        }
        if let item = tabVC.tabBar.items?[safe: index] {
            tabVC.tabBar.selectedItem = item
            if let barDelegate = tabVC.tabBar.delegate {
                barDelegate.tabBar?(tabVC.tabBar, didSelect: item)
                barItemSel = 1
            }
        }
        let vcChanged = (prevVC !== tabVC.selectedViewController) ? 1 : 0
        return "prev=\(prevIndex)->\(tabVC.selectedIndex) vcChg=\(vcChanged) should=\(shouldSel) did=\(didSel) barItem=\(barItemSel)"
    }

    private func controlHasRealAction(_ control: UIControl) -> Bool {
        if !control.allTargets.isEmpty && control.allControlEvents.rawValue != 0 {
            return true
        }
        var foundUIAction = false
        control.enumerateEventHandlers { action, targetAction, _, stop in
            if action != nil || targetAction != nil {
                foundUIAction = true
                stop = true
            }
        }
        return foundUIAction
    }

    private func fireVerifiedControl(_ control: UIControl, inside container: UIView?) -> Bool {
        guard controlHasRealAction(control) else { return false }
        return LKHostTabBarSuppressor.shared.withProgrammaticBypass {
            let prevContainerInteraction = container?.isUserInteractionEnabled
            let prevControlInteraction = control.isUserInteractionEnabled
            container?.isUserInteractionEnabled = true
            control.isUserInteractionEnabled = true

            let registered = control.allControlEvents
            var didFire = false
            if registered.contains(.touchUpInside) {
                control.sendActions(for: .touchUpInside)
                didFire = true
            } else if registered.contains(.primaryActionTriggered) {
                control.sendActions(for: .primaryActionTriggered)
                didFire = true
            } else if registered.contains(.touchDown) {
                control.sendActions(for: .touchDown)
                didFire = true
            } else if registered.contains(.valueChanged) {
                control.sendActions(for: .valueChanged)
                didFire = true
            } else if registered.rawValue != 0 {
                control.sendActions(for: registered)
                didFire = true
            } else {
                // UIAction-backed control without legacy target-action events
                control.sendActions(for: .touchUpInside)
                didFire = true
            }

            control.isUserInteractionEnabled = prevControlInteraction
            if let prevContainerInteraction {
                container?.isUserInteractionEnabled = prevContainerInteraction
            }
            return didFire
        }
    }

    private func findTabBarController(from vc: UIViewController, depth: Int = 0) -> UITabBarController? {
        guard depth < 8 else { return nil }
        if let tabVC = vc as? UITabBarController {
            return tabVC
        }
        if let nav = vc as? UINavigationController, let root = nav.viewControllers.first {
            if let found = findTabBarController(from: root, depth: depth + 1) {
                return found
            }
        }
        for child in vc.children {
            if let found = findTabBarController(from: child, depth: depth + 1) {
                return found
            }
        }
        return nil
    }

    private func findResponderTabBarController(from view: UIView) -> UITabBarController? {
        var responder: UIResponder? = view.next
        var hops = 0
        while let current = responder, hops < 18 {
            if let tabVC = current as? UITabBarController {
                return tabVC
            }
            responder = current.next
            hops += 1
        }
        return nil
    }

    private struct CustomBarMatch {
        let container: UIView
        let bindings: [LKHostTabKind: CustomTabBinding]
        let labels: [String]
    }

    private func findCustomBottomBar(in window: UIWindow, backingTabVC: UITabBarController?) -> CustomBarMatch? {
        let winBounds = window.bounds
        guard winBounds.height > 200 else { return nil }

        var bestMatch: CustomBarMatch?
        var bestTabCount = 0
        var bestDepth = -1

        func walk(_ view: UIView, depth: Int) {
            guard depth < 14, (view === customBarContainer || (!view.isHidden && view.alpha > 0.0)) else { return }
            if shortClassName(view).hasPrefix("LK") { return }

            let frameInWindow = untransformedFrame(of: view, in: window)
            let isBottomStrip = frameInWindow.width >= winBounds.width * 0.72 &&
                frameInWindow.height >= 40 &&
                frameInWindow.height <= 116 &&
                frameInWindow.maxY >= winBounds.height - 24

            if isBottomStrip {
                var labelViews: [LKHostTabKind: UIView] = [:]
                var labels: [String] = []
                collectTabLabelViews(in: view, into: &labelViews, labels: &labels, depth: 0)
                // Prefer the MOST tabs; on tie, prefer the TIGHTEST/INNERMOST bar container so transforms stay clean.
                if labelViews.count >= 3 && (labelViews.count > bestTabCount || (labelViews.count == bestTabCount && depth > bestDepth)) {
                    let effectiveTabVC = backingTabVC ?? findResponderTabBarController(from: view)
                    let bindings = resolveCustomBindings(
                        for: labelViews,
                        in: view,
                        backingTabVC: effectiveTabVC
                    )
                    bestTabCount = bindings.count
                    bestDepth = depth
                    bestMatch = CustomBarMatch(container: view, bindings: bindings, labels: labels)
                }
            }

            for sub in view.subviews {
                walk(sub, depth: depth + 1)
            }
        }

        walk(window, depth: 0)
        return bestMatch
    }

    private func resolveCustomBindings(
        for labelViews: [LKHostTabKind: UIView],
        in container: UIView,
        backingTabVC: UITabBarController?
    ) -> [LKHostTabKind: CustomTabBinding] {
        return LKHostTabBarSuppressor.shared.withProgrammaticBypass {
            let prevAlpha = container.alpha
            let prevHidden = container.isHidden
            let prevInteraction = container.isUserInteractionEnabled
            let prevTransform = container.transform
            // Keep alpha at 0.02 (never 1.0!) so hitTest stays active without any 1-frame flash.
            container.alpha = 0.02
            container.isHidden = false
            container.isUserInteractionEnabled = true
            container.transform = savedContainerTransform

            defer {
                container.alpha = prevAlpha
                container.isHidden = prevHidden
                container.isUserInteractionEnabled = prevInteraction
                container.transform = prevTransform
            }

            let sortedKinds = labelViews.keys.sorted { lhs, rhs in
                guard let lv = labelViews[lhs], let rv = labelViews[rhs] else { return lhs.rawValue < rhs.rawValue }
                let lx = lv.convert(CGPoint(x: lv.bounds.midX, y: lv.bounds.midY), to: container).x
                let rx = rv.convert(CGPoint(x: rv.bounds.midX, y: rv.bounds.midY), to: container).x
                return lx < rx
            }
            let tabVCCount = backingTabVC?.viewControllers?.count ?? 0

            var result: [LKHostTabKind: CustomTabBinding] = [:]
            for (orderIdx, kind) in sortedKinds.enumerated() {
                guard let labelView = labelViews[kind] else { continue }
                let centerInContainer = labelView.convert(
                    CGPoint(x: labelView.bounds.midX, y: labelView.bounds.midY),
                    to: container
                )

                let hitView = container.hitTest(centerInContainer, with: nil)
                let slotRoot = nearestTabSlotView(from: hitView ?? labelView, stoppingAt: container)
                let control = findVerifiedActionableControl(around: hitView ?? labelView, stoppingAt: container)
                    ?? findVerifiedActionableControl(around: labelView, stoppingAt: container)
                    ?? findVerifiedActionableControlInSubtree(of: slotRoot, maxDepth: 6)
                    ?? findActionableControlInXBand(in: container, aroundX: centerInContainer.x)
                let cvPair = findCollectionCell(from: hitView ?? labelView, stoppingAt: container)
                let rawTouch = hitView ?? slotRoot

                var mappedIndex: Int?
                if tabVCCount == 4 && orderIdx < 4 {
                    mappedIndex = orderIdx
                } else if tabVCCount == 5 && sortedKinds.count == 4 {
                    mappedIndex = orderIdx < 2 ? orderIdx : (orderIdx + 1)
                }

                let grCount = countTapRecognizers(from: rawTouch, stoppingAt: container)
                let isAccBtn = rawTouch.accessibilityTraits.contains(.button) ? 1 : 0
                let diagTag: String
                if let control {
                    diagTag = "Ctrl(\(shortClassName(control)),ev=\(control.allControlEvents.rawValue),t=\(control.allTargets.count))"
                } else if let (_, ip) = cvPair {
                    diagTag = "CV(\(ip.section):\(ip.item))"
                } else if let idx = mappedIndex {
                    diagTag = "TabVC[\(idx)](hit=\(shortClassName(rawTouch)),gr=\(grCount),accB=\(isAccBtn))"
                } else {
                    diagTag = "AlignRedirect(\(shortClassName(rawTouch)),x=\(Int(centerInContainer.x)),gr=\(grCount),accB=\(isAccBtn))"
                }

                result[kind] = CustomTabBinding(
                    labelView: labelView,
                    slotRoot: slotRoot,
                    rawTouchTarget: rawTouch,
                    controlTarget: control,
                    collectionView: cvPair?.0,
                    collectionIndexPath: cvPair?.1,
                    mappedTabBarIndex: mappedIndex,
                    slotCenterInContainer: centerInContainer,
                    diagnosticTag: diagTag
                )
            }
            return result
        }
    }

    private func findActionableControlInXBand(in container: UIView, aroundX targetX: CGFloat) -> UIControl? {
        let halfBand = max(24, container.bounds.width * 0.11)
        var best: (control: UIControl, dist: CGFloat)?
        func scan(_ view: UIView, depth: Int) {
            guard depth < 6 else { return }
            if let ctrl = view as? UIControl, controlHasRealAction(ctrl) {
                let frame = ctrl.convert(ctrl.bounds, to: container)
                if frame.width >= 20 && frame.width <= container.bounds.width * 0.36 {
                    let dist = abs(frame.midX - targetX)
                    if dist <= halfBand && (best == nil || dist < best!.dist) {
                        best = (ctrl, dist)
                    }
                }
            }
            for sub in view.subviews {
                scan(sub, depth: depth + 1)
            }
        }
        scan(container, depth: 0)
        return best?.control
    }

    private func findCenterPublishControl(
        in container: UIView,
        bindings: [LKHostTabKind: CustomTabBinding]
    ) -> UIControl? {
        guard let friendsX = bindings[.friends]?.slotCenterInContainer.x,
              let messagesX = bindings[.messages]?.slotCenterInContainer.x else {
            return nil
        }
        var found: UIControl?
        let prevTransform = container.transform
        container.transform = savedContainerTransform
        defer { container.transform = prevTransform }

        func scan(_ view: UIView, depth: Int) {
            guard found == nil, depth < 5 else { return }
            if let ctrl = view as? UIControl {
                let frame = ctrl.convert(ctrl.bounds, to: container)
                if frame.width >= 24 && frame.width <= container.bounds.width * 0.32 &&
                    LKCenterControlFilter.isStrictlyBetweenFriendsAndMessages(
                        controlMidX: frame.midX,
                        friendsCenterX: friendsX,
                        messagesCenterX: messagesX
                    ) {
                    found = ctrl
                    return
                }
            }
            for sub in view.subviews {
                scan(sub, depth: depth + 1)
            }
        }
        scan(container, depth: 0)
        return found
    }

    private func countAllActionableControls(in container: UIView) -> Int {
        var count = 0
        func scan(_ view: UIView, depth: Int) {
            guard depth < 6 else { return }
            if let ctrl = view as? UIControl, controlHasRealAction(ctrl) {
                count += 1
            }
            for sub in view.subviews {
                scan(sub, depth: depth + 1)
            }
        }
        scan(container, depth: 0)
        return count
    }

    private func collectTabLabelViews(
        in root: UIView,
        into map: inout [LKHostTabKind: UIView],
        labels: inout [String],
        depth: Int
    ) {
        guard depth < 8 else { return }
        for sub in root.subviews {
            let directText = extractDirectLabelText(from: sub)
            if let text = directText, let kind = LKHostSceneClassifier.matchTabKind(from: text) {
                if map[kind] == nil {
                    map[kind] = sub
                    labels.append(text)
                }
                continue
            }
            collectTabLabelViews(in: sub, into: &map, labels: &labels, depth: depth + 1)
        }
    }

    private func extractDirectLabelText(from view: UIView) -> String? {
        if let btn = view as? UIButton, let title = btn.currentTitle, !title.isEmpty {
            return title
        }
        if let lbl = view as? UILabel, let text = lbl.text, !text.isEmpty {
            return text
        }
        if let acc = view.accessibilityLabel, !acc.isEmpty {
            return acc
        }
        return nil
    }

    private func findVerifiedActionableControl(around view: UIView, stoppingAt container: UIView) -> UIControl? {
        var cursor: UIView? = view
        while let current = cursor, current !== container {
            if let ctrl = current as? UIControl, controlHasRealAction(ctrl) {
                return ctrl
            }
            cursor = current.superview
        }
        if let parent = view.superview, parent !== container {
            for sibling in parent.subviews where sibling !== view {
                if let ctrl = sibling as? UIControl, controlHasRealAction(ctrl) {
                    return ctrl
                }
            }
        }
        return findVerifiedActionableControlInSubtree(of: view, maxDepth: 3)
    }

    private func findVerifiedActionableControlInSubtree(of root: UIView, maxDepth: Int) -> UIControl? {
        guard maxDepth > 0 else { return nil }
        for sub in root.subviews {
            if let ctrl = sub as? UIControl, controlHasRealAction(ctrl) {
                return ctrl
            }
            if let deeper = findVerifiedActionableControlInSubtree(of: sub, maxDepth: maxDepth - 1) {
                return deeper
            }
        }
        return nil
    }

    private func nearestTabSlotView(from view: UIView, stoppingAt container: UIView) -> UIView {
        var cursor: UIView? = view
        var best: UIView = view
        let maxSlotWidth = container.bounds.width * 0.34
        while let current = cursor, current !== container {
            let w = current.bounds.width
            if w >= 28 && w <= maxSlotWidth {
                best = current
            }
            if let gestures = current.gestureRecognizers, gestures.contains(where: { $0 is UITapGestureRecognizer }) {
                return current
            }
            cursor = current.superview
        }
        return best
    }

    private func findCollectionCell(from view: UIView, stoppingAt container: UIView) -> (UICollectionView, IndexPath)? {
        var cursor: UIView? = view
        var cell: UICollectionViewCell?
        while let current = cursor, current !== container {
            if let c = current as? UICollectionViewCell {
                cell = c
            } else if let cv = current as? UICollectionView, let c = cell, let ip = cv.indexPath(for: c) {
                return (cv, ip)
            }
            cursor = current.superview
        }
        return nil
    }

    private func countTapRecognizers(from view: UIView, stoppingAt container: UIView) -> Int {
        var total = 0
        var cursor: UIView? = view
        while let current = cursor {
            total += (current.gestureRecognizers?.filter { $0 is UITapGestureRecognizer }.count ?? 0)
            if current === container { break }
            cursor = current.superview
        }
        return total
    }

    private func ancestorInteractionSummary(from view: UIView, upTo window: UIWindow) -> Bool {
        var cursor: UIView? = view.superview
        while let current = cursor, current !== window {
            if current.isHidden || !current.isUserInteractionEnabled || !LKTabBarAlignmentMath.isAlphaTouchEligible(current.alpha) {
                return false
            }
            cursor = current.superview
        }
        return true
    }

    private func untransformedFrame(of view: UIView, in window: UIWindow) -> CGRect {
        let prev = view.transform
        view.transform = .identity
        let frame = view.convert(view.bounds, to: window)
        view.transform = prev
        return frame
    }

    private func inferSelectedCustomTab(
        from bindings: [LKHostTabKind: CustomTabBinding],
        backingTabVC: UITabBarController?
    ) -> LKHostTabKind? {
        if let tabVC = backingTabVC {
            for (kind, binding) in bindings {
                if let mapped = binding.mappedTabBarIndex, mapped == tabVC.selectedIndex {
                    return kind
                }
            }
        }
        for (kind, binding) in bindings {
            if let ctrl = binding.controlTarget, ctrl.isSelected {
                return kind
            }
            if let raw = binding.rawTouchTarget, raw.accessibilityTraits.contains(.selected) {
                return kind
            }
            if let lbl = binding.labelView, lbl.accessibilityTraits.contains(.selected) {
                return kind
            }
        }
        var bestKind: LKHostTabKind?
        var bestScore: CGFloat = -1
        var distinctScores = Set<Int>()
        for (kind, binding) in bindings {
            guard let lbl = binding.labelView as? UILabel else { continue }
            var alpha: CGFloat = 1.0
            lbl.textColor?.getRed(nil, green: nil, blue: nil, alpha: &alpha)
            let isBold = lbl.font.fontDescriptor.symbolicTraits.contains(.traitBold)
            let score = alpha * lbl.alpha + (isBold ? 0.25 : 0.0)
            distinctScores.insert(Int((score * 100).rounded()))
            if score > bestScore {
                bestScore = score
                bestKind = kind
            }
        }
        return distinctScores.count > 1 ? bestKind : nil
    }

    private func extractTabBadge(in binding: CustomTabBinding?) -> Int {
        guard let binding else { return 0 }
        if let raw = binding.rawTouchTarget {
            let count = extractBadgeCount(in: raw)
            if count > 0 { return count }
        }
        // Only fall back to labelView.superview when it is strictly a single-slot view (never a bar-wide row!).
        if let parent = binding.labelView?.superview,
           let barWidth = customBarContainer?.bounds.width,
           parent.bounds.width <= barWidth * 0.28 {
            return extractBadgeCount(in: parent)
        }
        return 0
    }

    private func extractBadgeCount(in tabView: UIView) -> Int {
        var bestCount = 0
        func scan(_ view: UIView, depth: Int) {
            guard depth < 5, (depth == 0 || (!view.isHidden && view.alpha > 0.05)) else { return }
            if let lbl = view as? UILabel, let text = lbl.text {
                bestCount = max(bestCount, parseBadgeCount(text))
            }
            for sub in view.subviews {
                scan(sub, depth: depth + 1)
            }
        }
        scan(tabView, depth: 0)
        return bestCount
    }

    private func parseBadgeCount(_ raw: String?) -> Int {
        guard let raw else { return 0 }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 0 }
        if trimmed.hasSuffix("+"), let base = Int(trimmed.dropLast()) {
            return max(0, base)
        }
        return max(0, Int(trimmed) ?? 0)
    }

    private func collectTopSearchCandidates(in window: UIWindow) -> [UIView] {
        var results: [UIView] = []
        func walk(_ view: UIView, depth: Int) {
            guard depth < 12, !view.isHidden, view.alpha > 0.05 else { return }
            if shortClassName(view).hasPrefix("LK") { return }

            let frame = view.convert(view.bounds, to: window)
            if frame.minY >= 0 && frame.maxY <= 170 && frame.width <= 120 && frame.height <= 64 {
                let acc = (view.accessibilityLabel ?? "").lowercased()
                let id = (view.accessibilityIdentifier ?? "").lowercased()
                if acc.contains("搜索") || acc.contains("search") || id.contains("search") {
                    if view is UIControl || (view.gestureRecognizers?.contains(where: { $0 is UITapGestureRecognizer }) == true) {
                        results.append(view)
                        return
                    }
                    if let nearby = findVerifiedActionableControl(around: view, stoppingAt: window) {
                        results.append(nearby)
                        return
                    }
                    results.append(view)
                    return
                }
            }
            for sub in view.subviews {
                walk(sub, depth: depth + 1)
            }
        }
        walk(window, depth: 0)
        return results
    }

    private func shortClassName(_ obj: AnyObject) -> String {
        String(describing: type(of: obj))
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
#endif
