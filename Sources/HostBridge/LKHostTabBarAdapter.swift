import Foundation
import CoreGraphics

/// Pure-Swift geometry helper computing the temporary `CGAffineTransform` translation needed
/// to align a hidden host tab slot directly beneath the user's actual finger coordinate.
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

    public static let invisibleTouchAliveAlpha: CGFloat = 0.012

    public static func isAlphaTouchEligible(_ alpha: CGFloat) -> Bool {
        alpha > 0.01
    }
}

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

public enum LKTabTouchRoutingPolicy {
    public static func shouldUseAlignedRedirectFallback(
        hasFailedProgrammaticDispatch: Bool,
        isCustomGestureBar: Bool
    ) -> Bool {
        isCustomGestureBar && hasFailedProgrammaticDispatch
    }
}

/// Pure-Swift filter ensuring center publish/shoot (`+`) buttons can never be bound as a navigation tab.
public enum LKTabButtonClassFilter {
    private static let excludedTokens = ["plus", "publish", "shoot", "camera", "record", "compose"]

    public static func isPublishOrPlusButton(className: String) -> Bool {
        let low = className.lowercased()
        return excludedTokens.contains { low.contains($0) }
    }
}

#if canImport(UIKit)
import UIKit
import ObjectiveC.runtime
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
    public var friendsHasDot: Bool
    public var messagesHasDot: Bool

    public init(
        mode: LKHostTabBarBindingMode,
        selectedTab: LKHostTabKind?,
        detectedLabels: [String],
        bindingDetails: String,
        friendsUnreadCount: Int,
        messagesUnreadCount: Int,
        friendsHasDot: Bool = false,
        messagesHasDot: Bool = false
    ) {
        self.mode = mode
        self.selectedTab = selectedTab
        self.detectedLabels = detectedLabels
        self.bindingDetails = bindingDetails
        self.friendsUnreadCount = max(0, friendsUnreadCount)
        self.messagesUnreadCount = max(0, messagesUnreadCount)
        self.friendsHasDot = friendsHasDot
        self.messagesHasDot = messagesHasDot
    }

    public static let unbound = LKHostTabBarSnapshot(
        mode: .unavailable(reason: "尚未扫描到根底栏"),
        selectedTab: nil,
        detectedLabels: [],
        bindingDetails: "无",
        friendsUnreadCount: 0,
        messagesUnreadCount: 0,
        friendsHasDot: false,
        messagesHasDot: false
    )
}

/// Clean, direct host tab bar adapter tailored for Douyin 41.6.0 (`AWENormalModeTabBar` +
/// `AWENormalModeTabBarController` + `AWERouter`) with standard `UITabBarController` fallback.
///
/// Key M2.11 fixes:
/// - **ZERO coordinate shifting / transform hijacking** of `AWENormalModeTabBar` (eliminates the bug where
///   all 4 left dock buttons hit Douyin's center `[+]` Camera button!).
/// - **Strictly excludes** all `Plus` / `Publish` / `Shoot` / `Camera` buttons during discovery and dispatch.
/// - Dispatches Douyin tabs directly via `-[AWENormalModeTabBarController tabBarButtonDidTouchUpInside:gestureRecognizer:]`
///   using the exact `AWENormalModeTabBarGeneralButton` instance from `tabBar.tabBarButtons`.
/// - Dispatches Search directly via `+[AWERouter transferToURLString:@"aweme://search"]` so tapping Search
///   opens Search from ANY tab and NEVER replays the current video.
@MainActor
public final class LKHostTabBarAdapter {
    private struct CustomTabBinding {
        weak var labelView: UIView?
        weak var aweTabButton: UIView?
        weak var aweTabController: AnyObject?
        weak var controlTarget: UIControl?
        weak var collectionView: UICollectionView?
        var collectionIndexPath: IndexPath?
        var aweItemType: Int?
        var slotCenterInContainer: CGPoint
        var diagnosticTag: String
    }

    private weak var standardTabBarController: UITabBarController?
    private var standardTabIndexMap: [LKHostTabKind: Int] = [:]

    private weak var customBarContainer: UIView?
    private weak var aweTabController: AnyObject?
    private var customBindings: [LKHostTabKind: CustomTabBinding] = [:]
    private var inferredCustomSelectedTab: LKHostTabKind?
    private var lastFullScanAt: TimeInterval = -10
    private var lastFullScanBarSize: CGSize = .zero

    private var isHostBarCurrentlyHidden = false
    private var savedContainerTransform: CGAffineTransform = .identity

    public private(set) var snapshot: LKHostTabBarSnapshot = .unbound
    public private(set) var lastActionDiagnostic: String = "无"

    /// Currently bound native host tab bar view (used for same-layer dock mounting).
    public var boundHostBarView: UIView? {
        switch snapshot.mode {
        case .standardUITabBar: return standardTabBarController?.tabBar
        case .customBottomStrip: return customBarContainer
        case .unavailable: return nil
        }
    }

    /// Root tab container controller's loaded view (inside `UINavigationTransitionView` when nested
    /// inside a root `UINavigationController`), so pushed detail screens naturally cover the dock.
    public var boundRootTabController: UIViewController? {
        if let vc = aweTabController as? UIViewController {
            return vc
        }
        return standardTabBarController
    }

    public init() {}

    /// Direct Douyin dispatch never needs coordinate-aligned touch redirection.
    public func shouldUseAlignedTouchFallback(for kind: LKHostTabKind) -> Bool {
        false
    }

    public func prepareAlignedDirectTabTouch(
        for kind: LKHostTabKind,
        at windowPoint: CGPoint,
        in window: UIWindow,
        event: UIEvent?
    ) -> UIView? {
        nil
    }

    public func directSearchTouchTargetIfNeeded(in window: UIWindow?) -> UIView? {
        nil
    }

    public func recordActionDiagnostic(_ text: String) {
        lastActionDiagnostic = text
    }

    // MARK: - Refresh / Discovery

    @discardableResult
    public func refresh(in window: UIWindow?) -> LKHostTabBarSnapshot {
        guard let window, let rootVC = window.rootViewController else {
            snapshot = .unbound
            return snapshot
        }

        // Fast path: keep existing bound bar and only refresh selected tab + badges.
        let nowTs = CACurrentMediaTime()
        if snapshot.mode == .customBottomStrip,
           let alive = customBarContainer, alive.window === window,
           !customBindings.isEmpty,
           nowTs - lastFullScanAt < 2.0,
           alive.bounds.size == lastFullScanBarSize {
            let selected = inferSelectedCustomTab(from: customBindings) ?? inferredCustomSelectedTab
            inferredCustomSelectedTab = selected
            snapshot.selectedTab = selected
            let friendsBadge = extractTabBadgeInfo(in: customBindings[.friends])
            let messagesBadge = extractTabBadgeInfo(in: customBindings[.messages])
            snapshot.friendsUnreadCount = friendsBadge.count
            snapshot.friendsHasDot = friendsBadge.hasDot
            snapshot.messagesUnreadCount = messagesBadge.count
            snapshot.messagesHasDot = messagesBadge.hasDot
            return snapshot
        }

        // Path A: Direct Douyin `AWENormalModeTabBar` binding (highest priority, zero guessing).
        if let match = findDouyinTabBar(in: window, rootVC: rootVC) {
            customBarContainer = match.bar
            aweTabController = match.controller
            customBindings = match.bindings
            standardTabBarController = match.controller as? UITabBarController
            standardTabIndexMap.removeAll()
            lastFullScanAt = nowTs
            lastFullScanBarSize = match.bar.bounds.size

            let selected = inferSelectedCustomTab(from: match.bindings) ?? inferredCustomSelectedTab
            inferredCustomSelectedTab = selected
            let friendsBadge = extractTabBadgeInfo(in: match.bindings[.friends])
            let messagesBadge = extractTabBadgeInfo(in: match.bindings[.messages])

            if let plusCtrl = findPlusControl(in: match.bar) {
                LKHostTabBarSuppressor.shared.registerCenterControlToSuppress(plusCtrl)
            }
            for extraBar in match.additionalBars {
                LKHostTabBarSuppressor.shared.suppressAdditionalBar(extraBar)
                LKHostTabBarSuppressor.shared.suppressAdditionalCenterControl(findPlusControl(in: extraBar))
            }

            let ctrlName = match.controller.map { shortClassName($0) } ?? "nil"
            let btnDescCheck = match.bindings.values.allSatisfy { b in
                guard let btn = b.aweTabButton else { return true }
                return btn.isDescendant(of: match.bar)
            }
            let detailsParts = LKHostTabKind.allCases.compactMap { kind -> String? in
                guard let b = match.bindings[kind] else { return nil }
                return "\(kind.displayTitle):\(b.diagnosticTag)"
            }
            snapshot = LKHostTabBarSnapshot(
                mode: .customBottomStrip,
                selectedTab: selected,
                detectedLabels: match.labels,
                bindingDetails: "AWETabBar(ctrl=\(ctrlName),n=\(match.bindings.count),extra=\(match.additionalBars.count),inBar=\(btnDescCheck ? 1 : 0)) | " + detailsParts.joined(separator: ", "),
                friendsUnreadCount: friendsBadge.count,
                messagesUnreadCount: messagesBadge.count,
                friendsHasDot: friendsBadge.hasDot,
                messagesHasDot: messagesBadge.hasDot
            )
            return snapshot
        }

        // Path B: Standard UIKit `UITabBarController` with >= 3 labeled items.
        if let tabVC = findTabBarController(from: rootVC) {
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
                aweTabController = nil
                customBindings.removeAll()
                let selected = indexMap.first(where: { $0.value == tabVC.selectedIndex })?.key
                let friendsBadge = parseBadgeCount(indexMap[.friends].flatMap { tabVC.tabBar.items?[$0].badgeValue })
                let messagesBadge = parseBadgeCount(indexMap[.messages].flatMap { tabVC.tabBar.items?[$0].badgeValue })
                snapshot = LKHostTabBarSnapshot(
                    mode: .standardUITabBar,
                    selectedTab: selected,
                    detectedLabels: labels,
                    bindingDetails: "UITabBarController(items=\(tabVC.tabBar.items?.count ?? 0))",
                    friendsUnreadCount: friendsBadge,
                    messagesUnreadCount: messagesBadge
                )
                return snapshot
            }
        }

        // Keep existing shield during transient push/pop misses.
        if snapshot.mode == .customBottomStrip, let alive = customBarContainer, alive.window != nil,
           LKHostTabBarSuppressor.shared.isSuppressing {
            return snapshot
        }

        restoreHostTabBarIfNeeded()
        snapshot = LKHostTabBarSnapshot(
            mode: .unavailable(reason: "未识别到宿主底栏，保留原底栏"),
            selectedTab: nil,
            detectedLabels: [],
            bindingDetails: "无",
            friendsUnreadCount: 0,
            messagesUnreadCount: 0
        )
        return snapshot
    }

    // MARK: - Suppression / Restore

    public func setHostTabBarHidden(_ hidden: Bool) {
        guard snapshot.mode.isBound else {
            restoreHostTabBarIfNeeded()
            return
        }
        let targetView: UIView?
        switch snapshot.mode {
        case .standardUITabBar: targetView = standardTabBarController?.tabBar
        case .customBottomStrip: targetView = customBarContainer
        case .unavailable: targetView = nil
        }
        guard let targetView else { return }

        if hidden {
            if !isHostBarCurrentlyHidden {
                savedContainerTransform = targetView.transform
                isHostBarCurrentlyHidden = true
            }
            LKHostTabBarSuppressor.shared.suppress(targetView, blockHitTest: true)
        } else {
            restoreHostTabBarIfNeeded()
        }
    }

    public func restoreHostTabBarIfNeeded() {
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

    // MARK: - Direct Tab Switching (ZERO coordinate shift, ZERO Camera leak)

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

            // Priority 1: Direct Douyin `-[AWENormalModeTabBarController tabBarButtonDidTouchUpInside:gestureRecognizer:]`.
            if let btn = binding.aweTabButton,
               !LKTabButtonClassFilter.isPublishOrPlusButton(className: shortClassName(btn)) {
                let controller = resolveTabController(for: btn, preferred: binding.aweTabController ?? aweTabController)
                if let controller, invokeDouyinTabTap(controller: controller, button: btn) {
                    inferredCustomSelectedTab = kind
                    snapshot.selectedTab = kind
                    recordActionDiagnostic("tab=\(kind.displayTitle) path=AWE.didTouchUpInside(\(shortClassName(btn)))")
                    return true
                }
                if let controller, let itemType = binding.aweItemType,
                   invokeDouyinUpdateSelectedItemType(controller: controller, itemType: itemType) {
                    inferredCustomSelectedTab = kind
                    snapshot.selectedTab = kind
                    recordActionDiagnostic("tab=\(kind.displayTitle) path=AWE.updateItemType(\(itemType))")
                    return true
                }
            }

            // Priority 2: Direct non-Plus UIControl.
            if let control = binding.controlTarget,
               !LKTabButtonClassFilter.isPublishOrPlusButton(className: shortClassName(control)),
               fireVerifiedControl(control) {
                inferredCustomSelectedTab = kind
                snapshot.selectedTab = kind
                recordActionDiagnostic("tab=\(kind.displayTitle) path=Ctrl(\(shortClassName(control)))")
                return true
            }

            // Priority 3: UICollectionViewCell selection.
            if let cv = binding.collectionView, let indexPath = binding.collectionIndexPath {
                cv.selectItem(at: indexPath, animated: false, scrollPosition: [])
                cv.delegate?.collectionView?(cv, didSelectItemAt: indexPath)
                inferredCustomSelectedTab = kind
                snapshot.selectedTab = kind
                recordActionDiagnostic("tab=\(kind.displayTitle) path=CV(\(indexPath.section):\(indexPath.item))")
                return true
            }

            recordActionDiagnostic("tab=\(kind.displayTitle) path=MISS(\(binding.diagnosticTag))")
            return false

        case .unavailable:
            recordActionDiagnostic("tab=\(kind.displayTitle) err=unavailable")
            return false
        }
    }

    // MARK: - Direct Search Dispatch (NEVER replays video)

    @discardableResult
    public func triggerHostSearch(in window: UIWindow?, preferRightmost: Bool = true) -> Bool {
        _ = preferRightmost

        // Priority 1: Douyin's own `+[AWERouter transferToURLString:@"aweme://search"]`.
        // Works from Home, Friends, Messages, and Profile with zero guessing.
        if invokeAWERouter(urlString: "aweme://search") {
            recordActionDiagnostic("search path=AWERouter(aweme://search)")
            return true
        }

        // Priority 2: Strictly accessibility-labeled Search button inside top chrome.
        // Never blindly picks rightmost/second-rightmost icon (which could trigger replay/menu).
        guard let window else {
            recordActionDiagnostic("search err=noWindow")
            return false
        }
        let candidates = collectTopSearchCandidates(in: window)
        for candidate in candidates {
            if let control = findVerifiedActionableControl(around: candidate, stoppingAt: window),
               fireVerifiedControl(control) {
                recordActionDiagnostic("search path=AccCtrl(\(shortClassName(control)))")
                return true
            }
            if candidate.accessibilityActivate() {
                recordActionDiagnostic("search path=Acc(\(shortClassName(candidate)))")
                return true
            }
        }
        recordActionDiagnostic("search path=MISS(cands=\(candidates.count))")
        return false
    }

    private func invokeAWERouter(urlString: String) -> Bool {
        guard let routerCls = NSClassFromString("AWERouter") as? NSObject.Type else {
            return false
        }
        let sel = NSSelectorFromString("transferToURLString:")
        guard let m = class_getClassMethod(routerCls, sel),
              method_getNumberOfArguments(m) == 3 else {
            return false
        }
        typealias Fn = @convention(c) (AnyClass, Selector, NSString) -> Bool
        let fn = unsafeBitCast(method_getImplementation(m), to: Fn.self)
        return fn(routerCls, sel, urlString as NSString)
    }

    // MARK: - Douyin Tab Bar Discovery & Invocation

    private struct DouyinBarMatch {
        let bar: UIView
        let additionalBars: [UIView]
        let controller: AnyObject?
        let bindings: [LKHostTabKind: CustomTabBinding]
        let labels: [String]
    }

    private func findDouyinTabBar(in window: UIWindow, rootVC: UIViewController) -> DouyinBarMatch? {
        guard let barClass = NSClassFromString("AWENormalModeTabBar") else {
            return nil
        }

        // Collect ALL `AWENormalModeTabBar` instances across all visible normal windows (up to depth 18)
        // so duplicate/transition/per-tab copies can never leak behind the floating Liquid Glass dock.
        var candidateWindows: [UIWindow] = [window]
        if let scene = window.windowScene {
            for w in scene.windows where w !== window && w.windowLevel == .normal && !shortClassName(w).hasPrefix("LK") {
                candidateWindows.append(w)
            }
        }

        var foundBars: [UIView] = []
        var seenIDs = Set<ObjectIdentifier>()
        func scan(_ view: UIView, depth: Int) {
            guard depth < 18 else { return }
            if shortClassName(view).hasPrefix("LK") { return }
            if view.isKind(of: barClass) {
                let id = ObjectIdentifier(view)
                if seenIDs.insert(id).inserted {
                    foundBars.append(view)
                }
                return
            }
            for sub in view.subviews {
                scan(sub, depth: depth + 1)
            }
        }
        for w in candidateWindows {
            scan(w, depth: 0)
        }
        guard !foundBars.isEmpty else { return nil }

        // Prefer the bar in the primary key window with the most valid non-Plus buttons.
        let scored = foundBars.map { candidate -> (bar: UIView, navCount: Int, inKey: Bool) in
            let navCount = extractNavButtons(from: candidate).count
            return (candidate, navCount, candidate.window === window)
        }.sorted { lhs, rhs in
            if lhs.inKey != rhs.inKey { return lhs.inKey }
            return lhs.navCount > rhs.navCount
        }
        let bar = scored[0].bar
        let additionalBars = scored.dropFirst().map(\.bar)

        let controller = resolveTabController(fromBar: bar, rootVC: rootVC)

        let navButtons = extractNavButtons(from: bar)
        guard navButtons.count >= 3 else { return nil }

        // Sort strictly left-to-right in bar coordinates.
        let ordered = navButtons.sorted { lhs, rhs in
            let lx = lhs.convert(CGPoint(x: lhs.bounds.midX, y: lhs.bounds.midY), to: bar).x
            let rx = rhs.convert(CGPoint(x: rhs.bounds.midX, y: rhs.bounds.midY), to: bar).x
            return lx < rx
        }

        var bindings: [LKHostTabKind: CustomTabBinding] = [:]
        var labels: [String] = []
        var unmatchedButtons: [UIView] = []

        for btn in ordered {
            let text = extractButtonText(from: btn)
            if let text, let kind = LKHostSceneClassifier.matchTabKind(from: text), bindings[kind] == nil {
                labels.append(text)
                bindings[kind] = makeDouyinBinding(for: btn, bar: bar, controller: controller, tag: "AWE(\(text))")
            } else {
                unmatchedButtons.append(btn)
            }
        }

        // Positional fallback ONLY among verified non-Plus navigation buttons when exactly 4 exist.
        if bindings.count < 3 && ordered.count == 4 {
            bindings.removeAll()
            labels.removeAll()
            let canonical: [LKHostTabKind] = [.home, .friends, .messages, .profile]
            for (idx, kind) in canonical.enumerated() {
                let btn = ordered[idx]
                labels.append(kind.displayTitle)
                bindings[kind] = makeDouyinBinding(for: btn, bar: bar, controller: controller, tag: "AWEPos[\(idx)]")
            }
        } else if !unmatchedButtons.isEmpty && bindings.count < 4 {
            let missingKinds = LKHostTabKind.allCases.filter { bindings[$0] == nil }
            for (kind, btn) in zip(missingKinds, unmatchedButtons) {
                labels.append(kind.displayTitle)
                bindings[kind] = makeDouyinBinding(for: btn, bar: bar, controller: controller, tag: "AWEFill")
            }
        }

        guard bindings.count >= 3 else { return nil }
        return DouyinBarMatch(bar: bar, additionalBars: additionalBars, controller: controller, bindings: bindings, labels: labels)
    }

    private func extractNavButtons(from bar: UIView) -> [UIView] {
        var rawButtons: [UIView] = []
        if let arr = LKHostFeedPresentationController.safeReadObject(from: bar, key: "tabBarButtons") as? [Any] {
            rawButtons = arr.compactMap { $0 as? UIView }
        }
        if rawButtons.isEmpty, let generalBtnCls = NSClassFromString("AWENormalModeTabBarGeneralButton") {
            rawButtons = bar.subviews.filter { $0.isKind(of: generalBtnCls) }
        }
        return rawButtons.filter { btn in
            !LKTabButtonClassFilter.isPublishOrPlusButton(className: shortClassName(btn))
        }
    }

    private func makeDouyinBinding(
        for btn: UIView,
        bar: UIView,
        controller: AnyObject?,
        tag: String
    ) -> CustomTabBinding {
        let center = btn.convert(CGPoint(x: btn.bounds.midX, y: btn.bounds.midY), to: bar)
        let itemType = LKHostFeedPresentationController.safeReadInt(from: btn, key: "type")
        let effectiveCtrl = resolveTabController(for: btn, preferred: controller)
        return CustomTabBinding(
            labelView: btn,
            aweTabButton: btn,
            aweTabController: effectiveCtrl,
            controlTarget: nil,
            collectionView: nil,
            collectionIndexPath: nil,
            aweItemType: itemType >= 0 ? itemType : nil,
            slotCenterInContainer: center,
            diagnosticTag: "\(tag)(t=\(itemType),idx=\(LKHostFeedPresentationController.safeReadInt(from: btn, key: "index")))"
        )
    }

    private func resolveTabController(fromBar bar: UIView, rootVC: UIViewController) -> AnyObject? {
        if let del = LKHostFeedPresentationController.safeReadObject(from: bar, key: "tabBarDelegate") {
            return del
        }
        if let aweCtrlCls = NSClassFromString("AWENormalModeTabBarController") {
            if rootVC.isKind(of: aweCtrlCls) { return rootVC }
            for child in rootVC.children where child.isKind(of: aweCtrlCls) {
                return child
            }
            var resp: UIResponder? = bar.next
            var hops = 0
            while let cur = resp, hops < 20 {
                if cur.isKind(of: aweCtrlCls) { return cur }
                resp = cur.next
                hops += 1
            }
        }
        return findTabBarController(from: rootVC)
    }

    private func resolveTabController(for button: UIView, preferred: AnyObject?) -> AnyObject? {
        let sel = NSSelectorFromString("tabBarButtonDidTouchUpInside:gestureRecognizer:")
        if let del = LKHostFeedPresentationController.safeReadObject(from: button, key: "delegate"),
           del.responds(to: sel) {
            return del
        }
        if let preferred, preferred.responds(to: sel) {
            return preferred
        }
        var resp: UIResponder? = button.next
        var hops = 0
        while let cur = resp, hops < 20 {
            if cur.responds(to: sel) { return cur }
            resp = cur.next
            hops += 1
        }
        return preferred
    }

    private func invokeDouyinTabTap(controller: AnyObject, button: UIView) -> Bool {
        let sel = NSSelectorFromString("tabBarButtonDidTouchUpInside:gestureRecognizer:")
        let cls: AnyClass = object_getClass(controller) ?? type(of: controller)
        guard let m = class_getInstanceMethod(cls, sel),
              method_getNumberOfArguments(m) == 4 else {
            return false
        }
        let tapGes = LKHostFeedPresentationController.safeReadObject(from: button, key: "singleTapGes")
        typealias Fn = @convention(c) (AnyObject, Selector, AnyObject, AnyObject?) -> Void
        let fn = unsafeBitCast(method_getImplementation(m), to: Fn.self)
        fn(controller, sel, button, tapGes)
        return true
    }

    private func invokeDouyinUpdateSelectedItemType(controller: AnyObject, itemType: Int) -> Bool {
        let sel = NSSelectorFromString("updateSelectedItemType:options:")
        let cls: AnyClass = object_getClass(controller) ?? type(of: controller)
        guard let m = class_getInstanceMethod(cls, sel),
              method_getNumberOfArguments(m) == 4 else {
            return false
        }
        typealias Fn = @convention(c) (AnyObject, Selector, Int, AnyObject?) -> Void
        let fn = unsafeBitCast(method_getImplementation(m), to: Fn.self)
        fn(controller, sel, itemType, nil)
        return true
    }

    private func findPlusControl(in bar: UIView) -> UIControl? {
        for sub in bar.subviews {
            if LKTabButtonClassFilter.isPublishOrPlusButton(className: shortClassName(sub)),
               let ctrl = sub as? UIControl {
                return ctrl
            }
        }
        return nil
    }

    private func extractButtonText(from btn: UIView) -> String? {
        if let lbl = btn as? UILabel, let t = lbl.text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
            return t
        }
        if let b = btn as? UIButton, let t = b.currentTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
            return t
        }
        if let acc = btn.accessibilityLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !acc.isEmpty {
            return acc
        }
        if let inner = LKHostFeedPresentationController.safeReadView(from: btn, key: "innerView") {
            if let t = findFirstLabelText(in: inner) {
                return t
            }
        }
        return findFirstLabelText(in: btn)
    }

    private func findFirstLabelText(in view: UIView, depth: Int = 0) -> String? {
        guard depth < 4 else { return nil }
        for sub in view.subviews {
            if let lbl = sub as? UILabel,
               let text = lbl.text?.trimmingCharacters(in: .whitespacesAndNewlines),
               !text.isEmpty {
                // Skip pure numeric unread badges.
                if Int(text) == nil && !text.hasSuffix("+") {
                    return text
                }
            }
            if let deeper = findFirstLabelText(in: sub, depth: depth + 1) {
                return deeper
            }
        }
        return nil
    }

    // MARK: - Helpers

    private func selectStandardTab(tabVC: UITabBarController, index: Int) -> String {
        let prevIndex = tabVC.selectedIndex
        let targetVC = tabVC.viewControllers?[safe: index]
        if let targetVC {
            _ = tabVC.delegate?.tabBarController?(tabVC, shouldSelect: targetVC)
        }
        if tabVC.selectedIndex != index {
            tabVC.selectedIndex = index
        }
        if let targetVC, tabVC.selectedViewController !== targetVC {
            tabVC.selectedViewController = targetVC
        }
        if let targetVC {
            tabVC.delegate?.tabBarController?(tabVC, didSelect: targetVC)
        }
        if let item = tabVC.tabBar.items?[safe: index] {
            tabVC.tabBar.selectedItem = item
            tabVC.tabBar.delegate?.tabBar?(tabVC.tabBar, didSelect: item)
        }
        return "prev=\(prevIndex)->\(tabVC.selectedIndex)"
    }

    private func findTabBarController(from vc: UIViewController, depth: Int = 0) -> UITabBarController? {
        guard depth < 8 else { return nil }
        if let tabVC = vc as? UITabBarController { return tabVC }
        if let nav = vc as? UINavigationController, let root = nav.viewControllers.first,
           let hit = findTabBarController(from: root, depth: depth + 1) {
            return hit
        }
        for child in vc.children {
            if let hit = findTabBarController(from: child, depth: depth + 1) {
                return hit
            }
        }
        return nil
    }

    private func controlHasRealAction(_ control: UIControl) -> Bool {
        if !control.allTargets.isEmpty && control.allControlEvents.rawValue != 0 {
            return true
        }
        var found = false
        control.enumerateEventHandlers { action, targetAction, _, stop in
            if action != nil || targetAction != nil {
                found = true
                stop = true
            }
        }
        return found
    }

    private func fireVerifiedControl(_ control: UIControl) -> Bool {
        guard controlHasRealAction(control) else { return false }
        let prev = control.isUserInteractionEnabled
        control.isUserInteractionEnabled = true
        let events = control.allControlEvents
        if events.contains(.touchUpInside) {
            control.sendActions(for: .touchUpInside)
        } else if events.contains(.primaryActionTriggered) {
            control.sendActions(for: .primaryActionTriggered)
        } else if events.rawValue != 0 {
            control.sendActions(for: events)
        } else {
            control.sendActions(for: .touchUpInside)
        }
        control.isUserInteractionEnabled = prev
        return true
    }

    private func findVerifiedActionableControl(around view: UIView, stoppingAt container: UIView) -> UIControl? {
        var cursor: UIView? = view
        while let current = cursor, current !== container {
            if let ctrl = current as? UIControl, controlHasRealAction(ctrl) {
                return ctrl
            }
            cursor = current.superview
        }
        return nil
    }

    private func inferSelectedCustomTab(from bindings: [LKHostTabKind: CustomTabBinding]) -> LKHostTabKind? {
        for (kind, binding) in bindings {
            if let btn = binding.aweTabButton,
               LKHostFeedPresentationController.safeReadInt(from: btn, key: "status") == 2 {
                return kind
            }
        }
        return nil
    }

    private func extractTabBadgeInfo(in binding: CustomTabBinding?) -> (count: Int, hasDot: Bool) {
        guard let btn = binding?.aweTabButton ?? binding?.labelView else { return (0, false) }
        return extractBadgeInfo(in: btn)
    }

    private func extractBadgeInfo(in tabView: UIView) -> (count: Int, hasDot: Bool) {
        let badgeContainerClass = NSClassFromString("AWENormalModeTabBarBadgeContainerView")
        var bestCount = 0
        var foundDot = false
        func scan(_ view: UIView, depth: Int) {
            guard depth < 6, (depth == 0 || (!view.isHidden && view.alpha > 0.05)) else { return }
            if let badgeContainerClass, view.isKind(of: badgeContainerClass), !view.isHidden && view.alpha > 0.05 {
                foundDot = true
            }
            if let lbl = view as? UILabel, let text = lbl.text {
                bestCount = max(bestCount, parseBadgeCount(text))
            }
            for sub in view.subviews {
                scan(sub, depth: depth + 1)
            }
        }
        scan(tabView, depth: 0)
        return (bestCount, foundDot && bestCount == 0)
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
