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

/// Safe, non-invasive host tab bar discovery and forwarding adapter.
///
/// Supports EVERY standard & custom UIKit tab implementation using 100% public UIKit APIs:
/// 1. Standard `UITabBarController` (with titled items OR hidden native bar backed by a custom overlay bar)
/// 2. `UIControl` / `UIButton` discovered via synchronous `hitTest` probe (handles ancestor, sibling, and child buttons)
/// 3. `UICollectionViewCell` tabs via public `selectItem(at:)` + `delegate.collectionView(_:didSelectItemAt:)`
/// 4. Gesture/responder-only custom `UIView` tabs via **Direct Native `UITouch` Redirect** (`directTabTouchTargetIfNeeded`),
///    keeping the visually hidden host bar at `alpha = 0.015` (> 0.01) so UIKit delivers genuine hardware touches directly
///    to the host tab view with zero private APIs!
@MainActor
public final class LKHostTabBarAdapter {
    private struct CustomTabBinding {
        weak var labelView: UIView?
        weak var rawTouchTarget: UIView?
        weak var controlTarget: UIControl?
        weak var collectionView: UICollectionView?
        var collectionIndexPath: IndexPath?
        var mappedTabBarIndex: Int?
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

    public private(set) var snapshot: LKHostTabBarSnapshot = .unbound

    public init() {}

    /// Whether any bound custom tab requires direct native `UITouch` redirect (no programmatic `UIControl` / `UITabBarController`).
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
            standardTabBarController = discoveredTabVC
            standardTabIndexMap.removeAll()
            customBarContainer = match.container
            customBindings = match.bindings

            let detectedSelected = inferSelectedCustomTab(from: match.bindings, backingTabVC: discoveredTabVC) ?? inferredCustomSelectedTab
            inferredCustomSelectedTab = detectedSelected

            let friendsBadge = match.bindings[.friends]?.rawTouchTarget.map { extractBadgeCount(in: $0) }
                ?? match.bindings[.friends]?.labelView?.superview.map { extractBadgeCount(in: $0) }
                ?? 0
            let messagesBadge = match.bindings[.messages]?.rawTouchTarget.map { extractBadgeCount(in: $0) }
                ?? match.bindings[.messages]?.labelView?.superview.map { extractBadgeCount(in: $0) }
                ?? 0

            let detailsParts = LKHostTabKind.allCases.compactMap { kind -> String? in
                guard let b = match.bindings[kind] else { return nil }
                return "\(kind.displayTitle):\(b.diagnosticTag)"
            }
            let tabVCNote = discoveredTabVC.map { " | TabVC=\($0.viewControllers?.count ?? 0)" } ?? " | TabVC=none"

            snapshot = LKHostTabBarSnapshot(
                mode: .customBottomStrip,
                selectedTab: detectedSelected,
                detectedLabels: match.labels,
                bindingDetails: detailsParts.joined(separator: ", ") + tabVCNote,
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
    /// When touch-redirect is needed for gesture-only custom tabs, keeps `alpha = 0.015` (> 0.01) and
    /// `isUserInteractionEnabled = true` so UIKit delivers genuine `UITouch` events redirected from our Dock.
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
                isHostBarCurrentlyHidden = true
            }
            if needsDirectTouchRedirectForTabs {
                // Visually invisible (< 1.5% opacity) yet >= 0.01 so UIKit hitTest/gesture recognizers remain active!
                targetView.alpha = 0.015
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
        guard isHostBarCurrentlyHidden else { return }
        if let bar = standardTabBarController?.tabBar, snapshot.mode == .standardUITabBar {
            bar.alpha = savedHostBarAlpha
            bar.isHidden = savedHostBarHidden
            bar.isUserInteractionEnabled = savedHostBarInteraction
        }
        if let container = customBarContainer {
            container.alpha = savedHostBarAlpha
            container.isHidden = savedHostBarHidden
            container.isUserInteractionEnabled = savedHostBarInteraction
        }
        isHostBarCurrentlyHidden = false
    }

    /// Returns the real host tab `UIView` for direct `UITouch` redirection ONLY when programmatic dispatch
    /// (`UIControl` / `UICollectionView` / `UITabBarController`) is unavailable (e.g., `UITapGestureRecognizer`-only tabs).
    public func directTabTouchTargetIfNeeded(for kind: LKHostTabKind) -> UIView? {
        guard snapshot.mode == .customBottomStrip,
              let binding = customBindings[kind],
              !binding.hasProgrammaticTrigger,
              let rawTarget = binding.rawTouchTarget,
              rawTarget.window != nil else {
            return nil
        }
        if let container = customBarContainer {
            container.alpha = max(container.alpha, 0.015)
            container.isHidden = false
            container.isUserInteractionEnabled = true
        }
        inferredCustomSelectedTab = kind
        snapshot.selectedTab = kind
        return rawTarget
    }

    /// Forwards a tap from `LKLiquidGlassDockView` programmatically via `UITabBarController`, `UIControl`,
    /// or `UICollectionView` (100% public UIKit APIs).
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

            // 1. Prefer direct UIControl firing (exact host button action, handles every custom event).
            if let control = binding.controlTarget {
                let fired = fireControlSafely(control, inside: customBarContainer)
                if fired {
                    inferredCustomSelectedTab = kind
                    snapshot.selectedTab = kind
                    return true
                }
            }

            // 2. Next try UICollectionViewCell selection + delegate callback.
            if let cv = binding.collectionView, let indexPath = binding.collectionIndexPath {
                cv.selectItem(at: indexPath, animated: false, scrollPosition: [])
                cv.delegate?.collectionView?(cv, didSelectItemAt: indexPath)
                inferredCustomSelectedTab = kind
                snapshot.selectedTab = kind
                return true
            }

            // 3. Next try underlying UITabBarController index mapping.
            if let tabVC = standardTabBarController, let idx = binding.mappedTabBarIndex {
                selectStandardTab(tabVC: tabVC, index: idx)
                inferredCustomSelectedTab = kind
                snapshot.selectedTab = kind
                return true
            }

            return false

        case .unavailable:
            return false
        }
    }

    /// Returns a direct native `UITouch` target for the active screen's top Search button when it is NOT a `UIControl`.
    public func directSearchTouchTargetIfNeeded(in window: UIWindow?) -> UIView? {
        guard let window else { return nil }
        let candidates = collectTopSearchCandidates(in: window)
        for candidate in candidates {
            if candidate is UIControl {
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
        let candidates = collectTopSearchCandidates(in: window)
        for candidate in candidates {
            if let control = findActionableControl(around: candidate, stoppingAt: window) {
                if fireControlSafely(control, inside: nil) {
                    return true
                }
            }
        }
        return false
    }

    // MARK: - Private Discovery & Dispatch Helpers

    private func selectStandardTab(tabVC: UITabBarController, index: Int) {
        if tabVC.selectedIndex != index {
            tabVC.selectedIndex = index
            if let targetVC = tabVC.viewControllers?[safe: index] {
                tabVC.delegate?.tabBarController?(tabVC, didSelect: targetVC)
            }
        }
    }

    private func fireControlSafely(_ control: UIControl, inside container: UIView?) -> Bool {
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
        } else if !control.allTargets.isEmpty {
            control.sendActions(for: registered)
            didFire = true
        } else {
            // Even when UIAction-backed (iOS 14+), sendActions(for: .touchUpInside) invokes primary UIAction!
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

    private struct CustomBarMatch {
        let container: UIView
        let bindings: [LKHostTabKind: CustomTabBinding]
        let labels: [String]
    }

    private func findCustomBottomBar(in window: UIWindow, backingTabVC: UITabBarController?) -> CustomBarMatch? {
        let winBounds = window.bounds
        guard winBounds.height > 200 else { return nil }

        var bestMatch: CustomBarMatch?
        var bestScore = 0

        func walk(_ view: UIView, depth: Int) {
            guard depth < 12, !view.isHidden, view.alpha > 0.0 || view === customBarContainer else { return }
            if String(describing: type(of: view)).hasPrefix("LK") { return }

            let frameInWindow = view.convert(view.bounds, to: window)
            let isBottomStrip = frameInWindow.width >= winBounds.width * 0.72 &&
                frameInWindow.height >= 40 &&
                frameInWindow.height <= 116 &&
                frameInWindow.maxY >= winBounds.height - 24

            if isBottomStrip {
                var labelViews: [LKHostTabKind: UIView] = [:]
                var labels: [String] = []
                collectTabLabelViews(in: view, into: &labelViews, labels: &labels, depth: 0)
                if labelViews.count >= 3 && labelViews.count > bestScore {
                    let bindings = resolveCustomBindings(
                        for: labelViews,
                        in: view,
                        backingTabVC: backingTabVC
                    )
                    bestScore = bindings.count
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
        // Temporarily make container hit-testable within this synchronous main-thread turn (0 visual frames rendered!)
        // so `container.hitTest(center, with: nil)` reveals the exact view Douyin itself uses to handle touches.
        let prevAlpha = container.alpha
        let prevHidden = container.isHidden
        let prevInteraction = container.isUserInteractionEnabled
        container.alpha = 1.0
        container.isHidden = false
        container.isUserInteractionEnabled = true

        defer {
            container.alpha = prevAlpha
            container.isHidden = prevHidden
            container.isUserInteractionEnabled = prevInteraction
        }

        // Order tabs left-to-right so we can safely map to a backing UITabBarController if one exists.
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
            let control = findActionableControl(around: hitView ?? labelView, stoppingAt: container)
                ?? findActionableControl(around: labelView, stoppingAt: container)
            let cvPair = findCollectionCell(from: hitView ?? labelView, stoppingAt: container)
            let rawTouch = hitView ?? nearestInteractiveAncestor(from: labelView, stoppingAt: container) ?? labelView

            // Only bind backingTabVC index when controller count cleanly matches our 4 core tabs (or 5 with center +).
            var mappedIndex: Int?
            if tabVCCount == 4 && orderIdx < 4 {
                mappedIndex = orderIdx
            } else if tabVCCount == 5 && sortedKinds.count == 4 {
                // Typical 5-slot Douyin bar: [0: 首页, 1: 朋友, 2: +, 3: 消息, 4: 我]
                mappedIndex = orderIdx < 2 ? orderIdx : (orderIdx + 1)
            }

            let diagTag: String
            if let control {
                diagTag = "UIControl(ev=\(control.allControlEvents.rawValue))"
            } else if let (_, ip) = cvPair {
                diagTag = "CVCell(\(ip.section):\(ip.item))"
            } else if let idx = mappedIndex {
                diagTag = "TabVC[\(idx)]"
            } else {
                let grCount = countTapRecognizers(from: rawTouch, stoppingAt: container)
                let shortCls = String(describing: type(of: rawTouch))
                diagTag = "TouchRedirect(\(shortCls),tapGR=\(grCount))"
            }

            result[kind] = CustomTabBinding(
                labelView: labelView,
                rawTouchTarget: rawTouch,
                controlTarget: control,
                collectionView: cvPair?.0,
                collectionIndexPath: cvPair?.1,
                mappedTabBarIndex: mappedIndex,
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
        guard depth < 7 else { return }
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

    private func findActionableControl(around view: UIView, stoppingAt container: UIView) -> UIControl? {
        // 1. Check self & ancestors up to container (never stopping early at gesture wrappers!).
        var cursor: UIView? = view
        while let current = cursor, current !== container {
            if let ctrl = current as? UIControl {
                return ctrl
            }
            cursor = current.superview
        }
        // 2. Check sibling overlay UIButtons inside the immediate tab slot superview.
        if let parent = view.superview, parent !== container {
            for sibling in parent.subviews where sibling !== view {
                if let ctrl = sibling as? UIControl {
                    return ctrl
                }
            }
        }
        // 3. Check direct descendants.
        for sub in view.subviews {
            if let ctrl = sub as? UIControl {
                return ctrl
            }
        }
        return nil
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

    private func nearestInteractiveAncestor(from view: UIView, stoppingAt container: UIView) -> UIView? {
        var cursor: UIView? = view
        var bestGestureView: UIView?
        while let current = cursor, current !== container {
            if current is UIControl {
                return current
            }
            if let gestures = current.gestureRecognizers, gestures.contains(where: { $0 is UITapGestureRecognizer }) {
                bestGestureView = bestGestureView ?? current
            }
            cursor = current.superview
        }
        return bestGestureView ?? view.superview ?? view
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

    private func inferSelectedCustomTab(
        from bindings: [LKHostTabKind: CustomTabBinding],
        backingTabVC: UITabBarController?
    ) -> LKHostTabKind? {
        // 1. Backing UITabBarController selectedIndex
        if let tabVC = backingTabVC {
            for (kind, binding) in bindings {
                if let mapped = binding.mappedTabBarIndex, mapped == tabVC.selectedIndex {
                    return kind
                }
            }
        }
        // 2. Explicit UIControl.isSelected or accessibility .selected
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
        // 3. Heuristic: highest alpha / boldest font among visible tab UILabels (standard Douyin active tab visual)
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
            if String(describing: type(of: view)).hasPrefix("LK") { return }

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
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
#endif
