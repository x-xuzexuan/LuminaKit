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
    public var friendsUnreadCount: Int
    public var messagesUnreadCount: Int

    public static let unbound = LKHostTabBarSnapshot(
        mode: .unavailable(reason: "尚未扫描到根底栏"),
        selectedTab: nil,
        detectedLabels: [],
        friendsUnreadCount: 0,
        messagesUnreadCount: 0
    )
}

/// Safe, non-invasive host tab bar discovery and forwarding adapter.
/// - Path A: Standard `UITabBarController`
/// - Path B: Custom bottom bar strip containing >= 3 of the 4 canonical tabs (`首页 / 朋友 / 消息 / 我`)
/// - Fail-Safe: Never hides any host bar unless confident binding succeeded; always restores host bar cleanly on rollback.
@MainActor
public final class LKHostTabBarAdapter {
    private weak var standardTabBarController: UITabBarController?
    private var standardTabIndexMap: [LKHostTabKind: Int] = [:]

    private weak var customBarContainer: UIView?
    private var customTabViewMap: [LKHostTabKind: UIView] = [:]
    private var inferredCustomSelectedTab: LKHostTabKind?

    private var isHostBarCurrentlyHidden = false
    private var savedHostBarAlpha: CGFloat = 1.0
    private var savedHostBarHidden: Bool = false

    public private(set) var snapshot: LKHostTabBarSnapshot = .unbound

    public init() {}

    /// Re-scans the key window hierarchy to locate or refresh the host bottom tab bar and dynamic unread badges.
    @discardableResult
    public func refresh(in window: UIWindow?) -> LKHostTabBarSnapshot {
        guard let window, let rootVC = window.rootViewController else {
            snapshot = .unbound
            return snapshot
        }

        // Path A: Standard UITabBarController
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
                customTabViewMap.removeAll()

                let selected = indexMap.first(where: { $0.value == tabVC.selectedIndex })?.key
                let friendsBadge = parseBadgeCount(indexMap[.friends].flatMap { tabVC.tabBar.items?[$0].badgeValue })
                let messagesBadge = parseBadgeCount(indexMap[.messages].flatMap { tabVC.tabBar.items?[$0].badgeValue })

                snapshot = LKHostTabBarSnapshot(
                    mode: .standardUITabBar,
                    selectedTab: selected,
                    detectedLabels: labels,
                    friendsUnreadCount: friendsBadge,
                    messagesUnreadCount: messagesBadge
                )
                return snapshot
            }
        }

        // Path B: Custom bottom bar strip (<= 112pt height anchored to bottom edge, >= 3 canonical tab labels)
        if let match = findCustomBottomBar(in: window) {
            standardTabBarController = nil
            standardTabIndexMap.removeAll()
            customBarContainer = match.container
            customTabViewMap = match.tabViews

            let detectedSelected = inferSelectedCustomTab(from: match.tabViews) ?? inferredCustomSelectedTab
            inferredCustomSelectedTab = detectedSelected
            let friendsBadge = match.tabViews[.friends].map { extractBadgeCount(in: $0) } ?? 0
            let messagesBadge = match.tabViews[.messages].map { extractBadgeCount(in: $0) } ?? 0

            snapshot = LKHostTabBarSnapshot(
                mode: .customBottomStrip,
                selectedTab: detectedSelected,
                detectedLabels: match.labels,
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
            friendsUnreadCount: 0,
            messagesUnreadCount: 0
        )
        return snapshot
    }

    /// Safely hides or restores the bound host tab bar so our floating Liquid Glass Dock can replace it visually
    /// without removing host views from the view hierarchy.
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
                isHostBarCurrentlyHidden = true
            }
            targetView.alpha = 0.001
            targetView.isUserInteractionEnabled = false
        } else {
            restoreHostTabBarIfNeeded()
        }
    }

    public func restoreHostTabBarIfNeeded() {
        guard isHostBarCurrentlyHidden else { return }
        if let bar = standardTabBarController?.tabBar {
            bar.alpha = savedHostBarAlpha
            bar.isHidden = savedHostBarHidden
            bar.isUserInteractionEnabled = true
        }
        if let container = customBarContainer {
            container.alpha = savedHostBarAlpha
            container.isHidden = savedHostBarHidden
            container.isUserInteractionEnabled = true
        }
        isHostBarCurrentlyHidden = false
    }

    /// Forwards a tap from `LKLiquidGlassDockView` to the host's native tab switch without re-implementing navigation.
    @discardableResult
    public func selectTab(_ kind: LKHostTabKind) -> Bool {
        switch snapshot.mode {
        case .standardUITabBar:
            guard let tabVC = standardTabBarController, let targetIndex = standardTabIndexMap[kind] else {
                return false
            }
            if tabVC.selectedIndex != targetIndex {
                tabVC.selectedIndex = targetIndex
                if let targetVC = tabVC.viewControllers?[safe: targetIndex] {
                    tabVC.delegate?.tabBarController?(tabVC, didSelect: targetVC)
                }
            }
            snapshot.selectedTab = kind
            return true

        case .customBottomStrip:
            guard let tabView = customTabViewMap[kind] else { return false }
            let triggered = triggerInteractiveView(tabView)
            if triggered {
                inferredCustomSelectedTab = kind
                snapshot.selectedTab = kind
            }
            return triggered

        case .unavailable:
            return false
        }
    }

    /// Safely locates and invokes the active screen's native Search button (top chrome region, y <= 170pt).
    @discardableResult
    public func triggerHostSearch(in window: UIWindow?) -> Bool {
        guard let window else { return false }
        var candidates: [UIView] = []
        collectTopSearchCandidates(in: window, rootWindow: window, into: &candidates, depth: 0)
        for candidate in candidates {
            if triggerInteractiveView(candidate) {
                return true
            }
        }
        return false
    }

    // MARK: - Private Discovery Helpers

    private func findTabBarController(from vc: UIViewController, depth: Int = 0) -> UITabBarController? {
        guard depth < 6 else { return nil }
        if let tabVC = vc as? UITabBarController {
            return tabVC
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
        let tabViews: [LKHostTabKind: UIView]
        let labels: [String]
    }

    private func findCustomBottomBar(in window: UIWindow) -> CustomBarMatch? {
        let winBounds = window.bounds
        guard winBounds.height > 200 else { return nil }

        var bestMatch: CustomBarMatch?
        var bestScore = 0

        func walk(_ view: UIView, depth: Int) {
            guard depth < 12, !view.isHidden, view.alpha > 0.0 || view === customBarContainer else { return }
            // Skip our own LuminaKit overlay views.
            if String(describing: type(of: view)).hasPrefix("LK") { return }

            let frameInWindow = view.convert(view.bounds, to: window)
            let isBottomStrip = frameInWindow.width >= winBounds.width * 0.72 &&
                frameInWindow.height >= 40 &&
                frameInWindow.height <= 116 &&
                frameInWindow.maxY >= winBounds.height - 24

            if isBottomStrip {
                var tabMap: [LKHostTabKind: UIView] = [:]
                var labels: [String] = []
                collectTabItems(in: view, into: &tabMap, labels: &labels, depth: 0)
                if tabMap.count >= 3 && tabMap.count > bestScore {
                    bestScore = tabMap.count
                    bestMatch = CustomBarMatch(container: view, tabViews: tabMap, labels: labels)
                }
            }

            for sub in view.subviews {
                walk(sub, depth: depth + 1)
            }
        }

        walk(window, depth: 0)
        return bestMatch
    }

    private func collectTabItems(
        in root: UIView,
        into map: inout [LKHostTabKind: UIView],
        labels: inout [String],
        depth: Int
    ) {
        guard depth < 6 else { return }
        for sub in root.subviews {
            let directText = extractDirectLabelText(from: sub)
            if let text = directText, let kind = LKHostSceneClassifier.matchTabKind(from: text) {
                if map[kind] == nil {
                    map[kind] = nearestInteractiveAncestor(from: sub, stoppingAt: root) ?? sub
                    labels.append(text)
                }
                continue
            }
            collectTabItems(in: sub, into: &map, labels: &labels, depth: depth + 1)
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

    private func nearestInteractiveAncestor(from view: UIView, stoppingAt container: UIView) -> UIView? {
        var cursor: UIView? = view
        while let current = cursor, current !== container {
            if current is UIControl {
                return current
            }
            if let gestures = current.gestureRecognizers, gestures.contains(where: { $0 is UITapGestureRecognizer }) {
                return current
            }
            cursor = current.superview
        }
        return view
    }

    private func inferSelectedCustomTab(from map: [LKHostTabKind: UIView]) -> LKHostTabKind? {
        for (kind, view) in map {
            if let control = view as? UIControl, control.isSelected {
                return kind
            }
            if view.accessibilityTraits.contains(.selected) {
                return kind
            }
        }
        return nil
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

    private func collectTopSearchCandidates(
        in view: UIView,
        rootWindow: UIWindow,
        into results: inout [UIView],
        depth: Int
    ) {
        guard depth < 12, !view.isHidden, view.alpha > 0.05 else { return }
        if String(describing: type(of: view)).hasPrefix("LK") { return }

        let frame = view.convert(view.bounds, to: rootWindow)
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
            collectTopSearchCandidates(in: sub, rootWindow: rootWindow, into: &results, depth: depth + 1)
        }
    }

    private func triggerInteractiveView(_ view: UIView) -> Bool {
        if let control = view as? UIControl {
            let wasEnabled = control.isUserInteractionEnabled
            control.isUserInteractionEnabled = true
            control.sendActions(for: .touchUpInside)
            control.isUserInteractionEnabled = wasEnabled
            return true
        }
        // Fallback: check child UIControl or tap recognizer.
        for sub in view.subviews {
            if let control = sub as? UIControl {
                let wasEnabled = control.isUserInteractionEnabled
                control.isUserInteractionEnabled = true
                control.sendActions(for: .touchUpInside)
                control.isUserInteractionEnabled = wasEnabled
                return true
            }
        }
        return false
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
#endif
