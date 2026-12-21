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
        weak var rawTouchTarget: UIView?
        weak var controlTarget: UIControl?
        weak var collectionView: UICollectionView?
        var collectionIndexPath: IndexPath?
        var mappedTabBarIndex: Int?
        /// Center of this tab slot in `customBarContainer`'s local untransformed coordinate space.
        var slotCenterInContainer: CGPoint
        var diagnosticTag: String

        var hasProgrammaticTrigger: Bool {
            controlTarget != nil || (collectionView != nil && collectionIndexPath != nil) || mappedTabBarIndex != nil
        }
    }

    private weak var standardTabBarController: UITabBarController?
    private var standardTabIndexMap: [LKHostTabKind: Int] = [:]

    private weak var customBarContainer: UIView?
    private var customBindings: [LKHostTabKind: CustomTabBinding] = [:]
    private var inferredCustomSelectedTab: LKHostTabKind?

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

    public init() {}

    /// Whether any bound custom tab uses coordinate-aligned native `UITouch` redirect.
    private var needsDirectTouchRedirectForTabs: Bool {
        guard snapshot.mode == .customBottomStrip else { return false }
        return customBindings.values.contains { !$0.hasProgrammaticTrigger }
    }

    /// Re-scans the key window hierarchy to locate or refresh the host bottom tab bar and dynamic unread badges.
    @discardableResult
    public func refresh(in window: UIWindow?) -> LKHostTabBarSnapshot {
        guard let window, let rootVC = window.rootViewController else {
            snapshot = .unbound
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

            let detectedSelected = inferSelectedCustomTab(from: match.bindings, backingTabVC: effectiveTabVC) ?? inferredCustomSelectedTab
            inferredCustomSelectedTab = detectedSelected

            let friendsBadge = extractTabBadge(in: match.bindings[.friends])
            let messagesBadge = extractTabBadge(in: match.bindings[.messages])

            let barFrame = untransformedFrame(of: match.container, in: window)
            let ancestorInfo = ancestorInteractionSummary(from: match.container, upTo: window)
            let header = "bar=\(shortClassName(match.container))(y=\(Int(barFrame.minY)),h=\(Int(barFrame.height)),a=\(String(format: "%.3f", match.container.alpha)),ue=\(match.container.isUserInteractionEnabled ? 1 : 0),ancOK=\(ancestorInfo ? 1 : 0))"
            let detailsParts = LKHostTabKind.allCases.compactMap { kind -> String? in
                guard let b = match.bindings[kind] else { return nil }
                return "\(kind.displayTitle):\(b.diagnosticTag)"
            }
            let tabVCNote = effectiveTabVC.map { "TabVC=\(shortClassName($0))(\($0.viewControllers?.count ?? 0),sel=\($0.selectedIndex))" } ?? "TabVC=none"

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
                savedHostBarAlpha = targetView.alpha
                savedHostBarHidden = targetView.isHidden
                savedHostBarInteraction = targetView.isUserInteractionEnabled
                savedContainerTransform = targetView.transform
                isHostBarCurrentlyHidden = true
            }
            if needsDirectTouchRedirectForTabs {
                targetView.alpha = LKTabBarAlignmentMath.invisibleTouchAliveAlpha
                targetView.isHidden = false
                targetView.isUserInteractionEnabled = true
            } else {
                targetView.alpha = 0.001
                targetView.isUserInteractionEnabled = false
            }
        } else {
            restoreHostTabBarIfNeeded()
        }
    }

    public func restoreHostTabBarIfNeeded() {
        resetContainerAlignmentImmediately()
        guard isHostBarCurrentlyHidden else { return }
        if let bar = standardTabBarController?.tabBar, snapshot.mode == .standardUITabBar {
            bar.alpha = savedHostBarAlpha
            bar.isHidden = savedHostBarHidden
            bar.isUserInteractionEnabled = savedHostBarInteraction
            bar.transform = savedContainerTransform
        }
        if let container = customBarContainer {
            container.alpha = savedHostBarAlpha
            container.isHidden = savedHostBarHidden
            container.isUserInteractionEnabled = savedHostBarInteraction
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
              !binding.hasProgrammaticTrigger,
              container.window != nil else {
            return nil
        }

        let ts = event?.timestamp ?? CACurrentMediaTime()
        if lastRedirectTab == kind, abs(ts - lastRedirectTimestamp) <= 0.06, let cached = lastRedirectView {
            return cached
        }

        // Keep container invisible yet touch-eligible (alpha = 0.012 > 0.01).
        container.alpha = max(container.alpha, LKTabBarAlignmentMath.invisibleTouchAliveAlpha)
        container.isHidden = false
        container.isUserInteractionEnabled = true

        // Reset any previous alignment transform before computing exact untransformed delta.
        container.transform = savedContainerTransform
        let slotCenterInWindow = container.convert(binding.slotCenterInContainer, to: window)
        let delta = LKTabBarAlignmentMath.translationDelta(fromHostSlotCenter: slotCenterInWindow, toTouchPoint: windowPoint)
        container.transform = savedContainerTransform.translatedBy(x: delta.x, y: delta.y)

        let pointInContainer = container.convert(windowPoint, from: window)
        let alignedHit = container.hitTest(pointInContainer, with: event) ?? binding.rawTouchTarget

        lastRedirectTimestamp = ts
        lastRedirectTab = kind
        lastRedirectView = alignedHit
        inferredCustomSelectedTab = kind
        snapshot.selectedTab = kind

        scheduleContainerAlignmentRestore()
        return alignedHit
    }

    private func scheduleContainerAlignmentRestore() {
        alignmentRestoreGeneration += 1
        let gen = alignmentRestoreGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.40) { [weak self] in
            guard let self, self.alignmentRestoreGeneration == gen else { return }
            self.resetContainerAlignmentImmediately()
        }
    }

    private func resetContainerAlignmentImmediately() {
        alignmentRestoreGeneration += 1
        lastRedirectTab = nil
        lastRedirectView = nil
        if let container = customBarContainer, container.transform != savedContainerTransform {
            container.transform = savedContainerTransform
        }
    }

    /// Forwards a tap from `LKLiquidGlassDockView` programmatically via verified `UITabBarController`,
    /// action-bearing `UIControl`, `UICollectionView`, or `accessibilityActivate()`.
    @discardableResult
    public func selectTab(_ kind: LKHostTabKind) -> Bool {
        switch snapshot.mode {
        case .standardUITabBar:
            guard let tabVC = standardTabBarController, let targetIndex = standardTabIndexMap[kind] else {
                return false
            }
            selectStandardTab(tabVC: tabVC, index: targetIndex)
            snapshot.selectedTab = kind
            return true

        case .customBottomStrip:
            guard let binding = customBindings[kind] else { return false }

            // 1. Verified UIControl with real targets / UIAction handlers.
            if let control = binding.controlTarget, fireVerifiedControl(control, inside: customBarContainer) {
                inferredCustomSelectedTab = kind
                snapshot.selectedTab = kind
                return true
            }

            // 2. UICollectionViewCell selection + delegate callback.
            if let cv = binding.collectionView, let indexPath = binding.collectionIndexPath {
                cv.selectItem(at: indexPath, animated: false, scrollPosition: [])
                cv.delegate?.collectionView?(cv, didSelectItemAt: indexPath)
                inferredCustomSelectedTab = kind
                snapshot.selectedTab = kind
                return true
            }

            // 3. Backing UITabBarController index mapping.
            if let tabVC = standardTabBarController, let idx = binding.mappedTabBarIndex {
                selectStandardTab(tabVC: tabVC, index: idx)
                inferredCustomSelectedTab = kind
                snapshot.selectedTab = kind
                return true
            }

            // 4. Last-resort accessibilityActivate() on the slot view if supported.
            if let target = binding.rawTouchTarget, target.accessibilityActivate() {
                inferredCustomSelectedTab = kind
                snapshot.selectedTab = kind
                return true
            }
            return false

        case .unavailable:
            return false
        }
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
    public func triggerHostSearch(in window: UIWindow?) -> Bool {
        guard let window else { return false }
        for candidate in collectTopSearchCandidates(in: window) {
            if let control = findVerifiedActionableControl(around: candidate, stoppingAt: window),
               fireVerifiedControl(control, inside: nil) {
                return true
            }
            if candidate.accessibilityActivate() {
                return true
            }
        }
        return false
    }

    // MARK: - Private Discovery & Strict Validation Helpers

    private func selectStandardTab(tabVC: UITabBarController, index: Int) {
        if tabVC.selectedIndex != index {
            tabVC.selectedIndex = index
            if let targetVC = tabVC.viewControllers?[safe: index] {
                tabVC.delegate?.tabBarController?(tabVC, didSelect: targetVC)
            }
        }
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
            guard depth < 14, !view.isHidden, view.alpha > 0.0 || view === customBarContainer else { return }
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
        let prevAlpha = container.alpha
        let prevHidden = container.isHidden
        let prevInteraction = container.isUserInteractionEnabled
        let prevTransform = container.transform
        container.alpha = 1.0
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
                ?? findVerifiedActionableControlInSubtree(of: slotRoot, maxDepth: 4)
            let cvPair = findCollectionCell(from: hitView ?? labelView, stoppingAt: container)
            let rawTouch = hitView ?? slotRoot

            var mappedIndex: Int?
            if tabVCCount == 4 && orderIdx < 4 {
                mappedIndex = orderIdx
            } else if tabVCCount == 5 && sortedKinds.count == 4 {
                mappedIndex = orderIdx < 2 ? orderIdx : (orderIdx + 1)
            }

            let grCount = countTapRecognizers(from: rawTouch, stoppingAt: container)
            let diagTag: String
            if let control {
                diagTag = "Ctrl(\(shortClassName(control)),ev=\(control.allControlEvents.rawValue),t=\(control.allTargets.count))"
            } else if let (_, ip) = cvPair {
                diagTag = "CV(\(ip.section):\(ip.item))"
            } else if let idx = mappedIndex {
                diagTag = "TabVC[\(idx)]"
            } else {
                diagTag = "AlignRedirect(\(shortClassName(rawTouch)),x=\(Int(centerInContainer.x)),gr=\(grCount))"
            }

            result[kind] = CustomTabBinding(
                labelView: labelView,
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
        if let parent = binding.labelView?.superview {
            return extractBadgeCount(in: parent)
        }
        return 0
    }

    private func extractBadgeCount(in tabView: UIView) -> Int {
        var bestCount = 0
        func scan(_ view: UIView, depth: Int) {
            guard depth < 5, !view.isHidden, view.alpha > 0.05 else { return }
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
