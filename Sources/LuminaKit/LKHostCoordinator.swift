#if canImport(UIKit)
import UIKit
import os
import LuminaCore
import LKGlassKit
import HostBridge
import CustomBackdrop
import LiquidGlassDock
import LuminaSettingsUI

/// Top-level M2 host coordinator wiring `HostBridge`, `CustomBackdrop`, `LiquidGlassDock`,
/// and `LuminaSettingsUI` inside a host app (e.g. Douyin) with instant zero-restart rollback.
///
/// Never activates inside `LuminaMotionDemo` or unit test processes.
@MainActor
public final class LKHostCoordinator {
    public static let shared = LKHostCoordinator()

    private let logger = Logger(subsystem: "com.luminakit", category: "HostCoordinator")
    public let configStore: LuminaConfigStore
    public let wallpaperStore: LKWallpaperStore
    public let backdropManager: LKBackdropManager
    private let lifecycle = LKHostLifecycleObserver.shared

    private let dockView = LKLiquidGlassDockView()
    private weak var mountedWindow: UIWindow?
    private weak var presentedSettingsVC: LuminaSettingsViewController?
    private var configObserverID: UUID?
    private var isStarted = false

    private init() {
        let storageURL = Self.defaultConfigURL()
        self.configStore = LuminaConfigStore(storageURL: storageURL)
        self.wallpaperStore = LKWallpaperStore.shared
        self.backdropManager = LKBackdropManager(wallpaperStore: wallpaperStore)
    }

    public func start() {
        guard !isStarted, LKHostLifecycleObserver.isSafeToActivateInCurrentProcess else {
            return
        }
        isStarted = true

        // Sync persisted global Liquid Glass transparency immediately on launch.
        let initialConfig = configStore.config
        LKGlobalGlassThemeController.shared.setTransparency(initialConfig.glassMaterial.transparency)

        wireDockCallbacks()
        wireLifecycleCallbacks()

        configObserverID = configStore.addObserver { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reconcileAll()
            }
        }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleExternalStateChanged),
            name: LKWallpaperStore.didChangeNotification,
            object: wallpaperStore
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleExternalStateChanged),
            name: LKGlobalGlassThemeController.didChangeNotification,
            object: nil
        )

        Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await self.wallpaperStore.loadSavedIfNeeded()
            self.reconcileAll()
        }

        let hooked = lifecycle.installIfAllowed()
        logger.info("LuminaKit M2 HostCoordinator started (lifecycleHooked=\(hooked, privacy: .public))")
    }

    // MARK: - Wiring

    private func wireDockCallbacks() {
        dockView.translatesAutoresizingMaskIntoConstraints = false
        dockView.onSelectTab = { [weak self] kind in
            guard let self else { return }
            self.dockView.setScrollHidden(false, animated: true)
            let switched = self.lifecycle.tabBarAdapter.selectTab(kind)
            if switched {
                self.lifecycle.scheduleInspection()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
                    self?.lifecycle.performInspection()
                }
            }
        }
        dockView.resolveAlignedTabTouchTarget = { [weak self] kind, windowPoint, window, event in
            self?.lifecycle.tabBarAdapter.prepareAlignedDirectTabTouch(
                for: kind,
                at: windowPoint,
                in: window,
                event: event
            )
        }
        dockView.onDirectTabTouchForwarded = { [weak self] _ in
            guard let self else { return }
            self.dockView.setScrollHidden(false, animated: true)
            // Wait long enough for Douyin's tab transition to finish before reconciling selection highlight.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.50) { [weak self] in
                self?.lifecycle.performInspection()
            }
        }
        dockView.resolveDirectSearchTouchTarget = { [weak self] in
            guard let self else { return nil }
            return self.lifecycle.tabBarAdapter.directSearchTouchTargetIfNeeded(in: self.lifecycle.activeKeyWindow())
        }
        dockView.onTapSearch = { [weak self] in
            guard let self else { return }
            _ = self.lifecycle.tabBarAdapter.triggerHostSearch(in: self.lifecycle.activeKeyWindow())
        }
        dockView.onTapSettings = { [weak self] in
            self?.presentUnifiedSettings()
        }
    }

    private func wireLifecycleCallbacks() {
        lifecycle.onSceneChanged = { [weak self] scope, leafVC, window, tabSnapshot in
            self?.applySceneState(scope: scope, leafVC: leafVC, window: window, tabSnapshot: tabSnapshot)
        }
        lifecycle.onScrollDirectionChanged = { [weak self] shouldHide in
            guard let self else { return }
            let cfg = self.configStore.config
            let allowHide = cfg.masterEnabled && cfg.glassDockEnabled && cfg.dockAutoHideOnScroll && self.dockView.isDockBarVisible
            self.dockView.setScrollHidden(allowHide ? shouldHide : false, animated: true)
        }
    }

    @objc private func handleExternalStateChanged() {
        reconcileAll()
    }

    private func reconcileAll() {
        let window = lifecycle.activeKeyWindow()
        let tabSnapshot = lifecycle.tabBarAdapter.snapshot
        applySceneState(
            scope: lifecycle.router.currentScope,
            leafVC: lifecycle.activeViewController,
            window: window,
            tabSnapshot: tabSnapshot
        )
    }

    // MARK: - Scene Reconciliation & Rollback

    private func applySceneState(
        scope: SceneScope,
        leafVC: UIViewController?,
        window: UIWindow?,
        tabSnapshot: LKHostTabBarSnapshot
    ) {
        let config = configStore.config

        // Sync global transparency back if user adjusted it outside configStore.
        if let window {
            switch config.appearanceMode {
            case .system:
                if window.overrideUserInterfaceStyle != .unspecified {
                    window.overrideUserInterfaceStyle = .unspecified
                }
            case .light:
                window.overrideUserInterfaceStyle = .light
            case .dark:
                window.overrideUserInterfaceStyle = .dark
            }
        }

        let isSettingsPresented = (
            presentedSettingsVC != nil
                && presentedSettingsVC?.presentingViewController != nil
                && presentedSettingsVC?.isBeingDismissed == false
        )

        // Instant zero-restart rollback when masterEnabled == false:
        // restore host tab bar & all cleared backgrounds, keeping only the compact `功能` pill to re-enable.
        if !config.masterEnabled {
            backdropManager.detachAndRestore()
            lifecycle.tabBarAdapter.restoreHostTabBarIfNeeded()
            if let window {
                ensureDockMounted(in: window, belowModal: isSettingsPresented)
                dockView.setDockBarVisible(false)
                dockView.setSettingsPillVisible(shouldShowSettingsEntryPill(scope: scope, leafVC: leafVC, isSettingsPresented: false))
                dockView.setScrollHidden(false, animated: false)
            } else {
                dockView.removeFromSuperview()
                mountedWindow = nil
            }
            return
        }

        // While our own Settings sheet is visible, keep the Liquid Glass dock & hidden host bar untouched
        // cleanly BEHIND the sheet so opening & dismissing never flash Douyin's raw original bar!
        if isSettingsPresented {
            if let window {
                ensureDockMounted(in: window, belowModal: true)
            }
            return
        }

        let resolvedAppearance = resolveAppearance(config: config, window: window)
        let backdropDecision = backdropManager.sync(
            config: config,
            scope: scope,
            targetViewController: leafVC,
            appearance: resolvedAppearance,
            isDynamicVideoPlaying: (scope == .homeFeed)
        )

        guard let window else {
            return
        }

        ensureDockMounted(in: window, belowModal: false)

        let isRootTabScreen = (scope == .homeFeed || scope == .messages || scope == .profileSelf)
            || (scope == .other && tabSnapshot.selectedTab == .friends && !isPushedOrModal(leafVC))
        let shouldShowDock = config.glassDockEnabled && tabSnapshot.mode.isBound && isRootTabScreen

        if shouldShowDock {
            lifecycle.tabBarAdapter.setHostTabBarHidden(true)
            dockView.setDockBarVisible(true)
            if let activeTab = tabSnapshot.selectedTab {
                dockView.setSelectedTab(activeTab, animated: true)
            }
            dockView.setBadges(
                friends: tabSnapshot.friendsUnreadCount,
                messages: tabSnapshot.messagesUnreadCount
            )
            dockView.updateBottomPolarity(backdropDecision.zonePolarity.bottomDock)
            if !config.dockAutoHideOnScroll {
                dockView.setScrollHidden(false, animated: true)
            }
        } else {
            lifecycle.tabBarAdapter.restoreHostTabBarIfNeeded()
            dockView.setDockBarVisible(false)
            dockView.setScrollHidden(false, animated: false)
        }

        let showPill = shouldShowSettingsEntryPill(
            scope: scope,
            leafVC: leafVC,
            isSettingsPresented: isSettingsPresented
        )
        dockView.setSettingsPillVisible(showPill)
    }

    /// Mounts `dockView` directly above the window's root content container and strictly BELOW
    /// any presented modal `UITransitionView` (e.g. `LuminaSettingsViewController` pageSheet),
    /// eliminating dock hide/show flicker & original-bar flash during sheet transitions.
    private func ensureDockMounted(in window: UIWindow, belowModal: Bool) {
        let nonDockSubviews = window.subviews.filter { $0 !== dockView }
        let rootContainer = nonDockSubviews.first

        if mountedWindow !== window || dockView.superview !== window {
            dockView.removeFromSuperview()
            mountedWindow = window
            if let rootContainer, belowModal || nonDockSubviews.count > 1 {
                window.insertSubview(dockView, aboveSubview: rootContainer)
            } else {
                window.addSubview(dockView)
            }
            NSLayoutConstraint.activate([
                dockView.topAnchor.constraint(equalTo: window.topAnchor),
                dockView.leadingAnchor.constraint(equalTo: window.leadingAnchor),
                dockView.trailingAnchor.constraint(equalTo: window.trailingAnchor),
                dockView.bottomAnchor.constraint(equalTo: window.bottomAnchor),
            ])
        } else if belowModal || window.rootViewController?.presentedViewController != nil {
            if let rootContainer {
                window.insertSubview(dockView, aboveSubview: rootContainer)
            }
        } else if window.subviews.last !== dockView {
            window.bringSubviewToFront(dockView)
        }
    }

    private func shouldShowSettingsEntryPill(
        scope: SceneScope,
        leafVC: UIViewController?,
        isSettingsPresented: Bool
    ) -> Bool {
        guard !isSettingsPresented else { return false }
        if scope == .chatRoom || scope == .profileOther {
            return false
        }
        if isPushedOrModal(leafVC) {
            return false
        }
        // Hide on any sensitive/camera/live/payment screen.
        if let leafVC {
            let cls = NSStringFromClass(type(of: leafVC)).lowercased()
            let blocked = ["alert", "login", "oauth", "authenticate", "authorization", "verify", "pay", "checkout", "liveroom", "livebroadcast", "camera", "videorecord", "shoot", "scanner", "qrcode", "phpicker", "safari"]
            if blocked.contains(where: { cls.contains($0) }) {
                return false
            }
        }
        return true
    }

    private func isPushedOrModal(_ vc: UIViewController?) -> Bool {
        guard let vc else { return false }
        if (vc.navigationController?.viewControllers.count ?? 1) > 1 { return true }
        if vc.presentingViewController != nil || vc.navigationController?.presentingViewController != nil { return true }
        return false
    }

    private func resolveAppearance(config: LuminaConfig, window: UIWindow?) -> ResolvedInterfaceStyle {
        switch config.appearanceMode {
        case .light: return .light
        case .dark: return .dark
        case .system:
            let style = window?.windowScene?.traitCollection.userInterfaceStyle ?? .dark
            return style == .light ? .light : .dark
        }
    }

    public func presentUnifiedSettings() {
        guard presentedSettingsVC == nil || presentedSettingsVC?.presentingViewController == nil,
              let window = lifecycle.activeKeyWindow(),
              let presenter = topmostPresenter(from: window.rootViewController) else {
            return
        }

        let settingsVC = LuminaSettingsViewController(
            configStore: configStore,
            wallpaperStore: wallpaperStore,
            diagnosticProvider: { [weak self] in
                self?.lifecycle.diagnosticSnapshot ?? LKHostDiagnosticSnapshot()
            }
        )
        settingsVC.onRequestClose = { [weak self, weak settingsVC] in
            settingsVC?.dismiss(animated: true) {
                self?.handleSettingsDismissed()
            }
        }
        settingsVC.onDidDismiss = { [weak self] in
            self?.handleSettingsDismissed()
        }
        if let sheet = settingsVC.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
            sheet.delegate = settingsVC
        }
        presentedSettingsVC = settingsVC
        // Keep dockView visible right below the sliding pageSheet (zero disappearance, zero original-bar flash!).
        ensureDockMounted(in: window, belowModal: true)
        presenter.present(settingsVC, animated: true)
    }

    private func handleSettingsDismissed() {
        presentedSettingsVC = nil
        lifecycle.performInspection()
        reconcileAll()
    }

    private func topmostPresenter(from root: UIViewController?) -> UIViewController? {
        var cursor = root
        var hops = 0
        while let next = cursor?.presentedViewController, !next.isBeingDismissed, hops < 10 {
            cursor = next
            hops += 1
        }
        return cursor
    }

    private static func defaultConfigURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let dir = appSupport.appendingPathComponent("LuminaKit", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var mutableDir = dir
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutableDir.setResourceValues(values)
        return dir.appendingPathComponent("config.json")
    }
}
#endif
