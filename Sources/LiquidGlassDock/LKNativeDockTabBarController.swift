import Foundation
import LuminaCore
import HostBridge

/// Pure-Swift formatter mapping unread numeric counts and dot-only indicators to native `UITab.badgeValue`.
public enum LKNativeDockBadgeFormatter {
    public static func badgeString(count: Int, hasDot: Bool = false) -> String? {
        if count > 99 {
            return "99+"
        }
        if count > 0 {
            return "\(count)"
        }
        return hasDot ? "" : nil
    }
}

#if canImport(UIKit)
import UIKit

/// Strictly inert, transparent placeholder VC backing each tab inside `LKNativeDockTabBarController`.
/// Named with `LKNativeDock` prefix so `LKHostLifecycleObserver` ignores it automatically.
@MainActor
public final class LKNativeDockPlaceholderViewController: UIViewController {
    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
    }
}

/// Hosts Apple's real native iOS 26/27 `UITabBarController` (`UITab` + `UISearchTab`) strictly as a
/// floating bottom navigation bar overlay — giving 100% genuine system Liquid Glass floating capsule,
/// refractive lifting droplet lens, finger-drag scrubbing across tabs, optical refraction over icons,
/// elastic spring settle, native `badgeValue` unread counts, and detached trailing Search circle.
///
/// Zero private APIs. Never mutates the host's own `UITabBarController.tabs` or internal subviews.
/// All touches outside `tabBar` pass straight through to the host window.
@available(iOS 26.0, *)
@MainActor
public final class LKNativeDockTabBarController: UITabBarController, UITabBarControllerDelegate {
    public var onSelectTab: ((LKHostTabKind) -> Void)?
    public var onTapSearch: (() -> Void)?
    public var onDiagnosticEvent: ((String) -> Void)?

    private var kindTabs: [LKHostTabKind: UITab] = [:]
    private var tabToKind: [ObjectIdentifier: LKHostTabKind] = [:]
    private var searchTab: UISearchTab?
    private var selectedTabObservation: NSKeyValueObservation?
    private var isProgrammaticSync = false
    private var programmaticSyncGeneration = 0
    private var suppressedKVOGeneration = -1
    private var currentShowLabels = true
    private var lastDispatchedKind: LKHostTabKind?
    private var lastDispatchedTimestamp: TimeInterval = -1

    public init(showLabels: Bool = true) {
        self.currentShowLabels = showLabels
        super.init(nibName: nil, bundle: nil)
        setupNativeTabs()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.clipsToBounds = false
        tabBar.clipsToBounds = false
        tabBar.isTranslucent = true
        tabBar.backgroundColor = .clear
        tabBar.accessibilityIdentifier = "LKNativeDockTabBar"
    }

    private func setupNativeTabs() {
        delegate = self
        mode = .tabBar
        tabBarMinimizeBehavior = .never

        var builtTabs: [UITab] = []
        for kind in LKHostTabKind.allCases {
            let title = currentShowLabels ? kind.displayTitle : ""
            let icon = UIImage(systemName: kind.inactiveSymbolName)
            let tab = UITab(
                title: title,
                image: icon,
                identifier: "com.luminakit.dock.\(kind.rawValue)"
            ) { _ in
                LKNativeDockPlaceholderViewController()
            }
            if #available(iOS 26.1, *) {
                tab.selectedImage = UIImage(systemName: kind.activeSymbolName)
            }
            kindTabs[kind] = tab
            tabToKind[ObjectIdentifier(tab)] = kind
            builtTabs.append(tab)
        }

        // Native iOS 26/27 detached trailing circular Search button.
        let trailingSearch = UISearchTab { _ in
            LKNativeDockPlaceholderViewController()
        }
        trailingSearch.automaticallyActivatesSearch = false
        searchTab = trailingSearch
        builtTabs.append(trailingSearch)

        tabs = builtTabs
        if let homeTab = kindTabs[.home] {
            selectedTab = homeTab
        }

        // Dual-path selection fallback: suppress ONLY the specific KVO hop emitted by
        // `setSelectedKind(_:)` (never permanently swallowing later user taps back to that tab!).
        selectedTabObservation = observe(\.selectedTab, options: [.old, .new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isProgrammaticSync, let current = self.selectedTab else { return }
                if self.suppressedKVOGeneration == self.programmaticSyncGeneration {
                    return
                }
                if let search = self.searchTab, current === search { return }
                if let kind = self.tabToKind[ObjectIdentifier(current)] {
                    self.dispatchUserSelection(kind, source: "kvo")
                }
            }
        }
    }

    public func setShowsLabels(_ showLabels: Bool) {
        guard currentShowLabels != showLabels else { return }
        currentShowLabels = showLabels
        let apply = {
            for kind in LKHostTabKind.allCases {
                self.kindTabs[kind]?.title = showLabels ? kind.displayTitle : ""
            }
        }
        if #available(iOS 27.0, *) {
            performBatchUpdates(apply)
        } else {
            apply()
        }
    }

    public func setSelectedKind(_ kind: LKHostTabKind) {
        guard let target = kindTabs[kind], selectedTab !== target else { return }
        programmaticSyncGeneration += 1
        let gen = programmaticSyncGeneration
        isProgrammaticSync = true
        suppressedKVOGeneration = gen
        selectedTab = target
        isProgrammaticSync = false
        DispatchQueue.main.async { [weak self] in
            guard let self, self.suppressedKVOGeneration == gen else { return }
            self.suppressedKVOGeneration = -1
        }
    }

    public func setBadges(friends: Int, messages: Int, friendsHasDot: Bool = false, messagesHasDot: Bool = false) {
        kindTabs[.friends]?.badgeValue = LKNativeDockBadgeFormatter.badgeString(count: friends, hasDot: friendsHasDot)
        kindTabs[.messages]?.badgeValue = LKNativeDockBadgeFormatter.badgeString(count: messages, hasDot: messagesHasDot)
    }

    public func applyPolarity(_ polarity: TextPolarity) {
        let isDarkInk = (polarity == .darkInkOnLightGlass)
        overrideUserInterfaceStyle = isDarkInk ? .light : .dark
        let primaryInk: UIColor = isDarkInk
            ? UIColor(red: 0.07, green: 0.08, blue: 0.10, alpha: 1.0)
            : .white
        let secondaryInk: UIColor = isDarkInk
            ? UIColor(red: 0.07, green: 0.08, blue: 0.10, alpha: 0.68)
            : UIColor.white.withAlphaComponent(0.78)
        tabBar.tintColor = primaryInk
        tabBar.unselectedItemTintColor = secondaryInk
    }

    // MARK: - UITabBarControllerDelegate

    public func tabBarController(_ tabBarController: UITabBarController, shouldSelectTab tab: UITab) -> Bool {
        if let searchTab, tab === searchTab {
            onDiagnosticEvent?("native:searchShouldSelect")
            // Forward straight to host Search without opening an empty system search field overlay.
            onTapSearch?()
            return false
        }
        return true
    }

    public func tabBarController(
        _ tabBarController: UITabBarController,
        didSelectTab selectedTab: UITab,
        previousTab: UITab?
    ) {
        guard !isProgrammaticSync else { return }
        guard let kind = tabToKind[ObjectIdentifier(selectedTab)] else {
            return
        }
        dispatchUserSelection(kind, source: "didSelectTab")
    }

    private func dispatchUserSelection(_ kind: LKHostTabKind, source: String) {
        let now = CACurrentMediaTime()
        if lastDispatchedKind == kind && (now - lastDispatchedTimestamp) < 0.08 {
            return
        }
        lastDispatchedKind = kind
        lastDispatchedTimestamp = now
        onDiagnosticEvent?("native:\(source)(\(kind.displayTitle))")
        onSelectTab?(kind)
    }
}
#endif
