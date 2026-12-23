#if canImport(UIKit)
import UIKit
import os
import LuminaCore
import LKGlassKit
import HostBridge
import CustomBackdrop
import MessagesCanvas
import ProfileCanvas
import XTimelineSkin
import LiquidGlassDock
import LuminaSettingsUI
import FloatingDMNotification
import ChatRoomCanvas
#if ENABLE_RECALL_VAULT
import LocalRecallVault
#endif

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

    public var recallBadgeProvider: any RecallBadgeProviding {
        #if ENABLE_RECALL_VAULT
        return LKLocalRecallVault.shared
        #else
        return DisabledRecallBadgeProvider()
        #endif
    }

    private let dockView = LKLiquidGlassDockView()
    private weak var mountedWindow: UIWindow?
    private weak var mountedHostContainer: UIView?
    private var currentDockMountMode: LKDockMountMode = .windowFallback
    private var dockMountSummary: String = "dock=none"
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
        LKHostTabBarSuppressor.shared.onHostDesiredVisibilityChanged = { [weak self] _ in
            self?.reconcileAll()
        }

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
        lifecycle.dockMountSummaryProvider = { [weak self] in
            self?.dockMountSummary ?? ""
        }
        lifecycle.messagesCanvasSummaryProvider = {
            LKMessagesCanvasManager.shared.diagnosticSummary
        }
        lifecycle.profileCanvasSummaryProvider = {
            LKProfileCanvasManager.shared.diagnosticSummary
        }
        lifecycle.xTimelineSkinSummaryProvider = {
            LKXTimelineSkinManager.shared.diagnosticSummary
        }
        lifecycle.chatRoomCanvasSummaryProvider = {
            LKChatRoomCanvasManager.shared.diagnosticSummary
        }
        lifecycle.dmBridgeSummaryProvider = {
            LKHostDMBridge.shared.diagnosticSummary
        }
        #if ENABLE_RECALL_VAULT
        lifecycle.recallVaultSummaryProvider = {
            LKLocalRecallVault.shared.diagnosticSummary
        }
        #endif
        LKHostSettingsEntryInjector.shared.onOpenSettings = { [weak self] hostSettingsVC in
            self?.openUnifiedSettings(from: hostSettingsVC)
        }
        let settingsEntryHooked = LKHostSettingsEntryInjector.shared.installIfAvailable()
        logger.info("LuminaKit M2 HostCoordinator started (lifecycleHooked=\(hooked, privacy: .public), settingsEntryHooked=\(settingsEntryHooked, privacy: .public))")
    }

    // MARK: - Wiring

    private func wireDockCallbacks() {
        dockView.translatesAutoresizingMaskIntoConstraints = false
        dockView.onSelectTab = { [weak self] kind in
            guard let self else { return }
            let src = self.lifecycle.tabBarAdapter.lastActionDiagnostic
            self.dockView.setScrollHidden(false, animated: true)
            let switched = self.lifecycle.tabBarAdapter.selectTab(kind)
            if src.hasPrefix("native:") {
                self.lifecycle.recordActionDiagnostic("\(src) -> \(self.lifecycle.tabBarAdapter.lastActionDiagnostic)")
            } else {
                self.lifecycle.recordActionDiagnostic(self.lifecycle.tabBarAdapter.lastActionDiagnostic)
            }
            if switched {
                self.lifecycle.scheduleInspection()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
                    self?.lifecycle.performInspection()
                }
            }
        }
        dockView.shouldUseAlignedTouchFallback = { [weak self] kind in
            self?.lifecycle.tabBarAdapter.shouldUseAlignedTouchFallback(for: kind) ?? false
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
            // Wait strictly longer than the 0.55s aligned-touch window so we never cut off an in-flight tap.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.68) { [weak self] in
                self?.lifecycle.performInspection()
            }
        }
        dockView.resolveDirectSearchTouchTarget = { nil }
        dockView.onTapSearch = { [weak self] in
            guard let self else { return }
            let src = self.lifecycle.tabBarAdapter.lastActionDiagnostic
            let preferRightmost = (self.lifecycle.router.currentScope == .homeFeed)
            _ = self.lifecycle.tabBarAdapter.triggerHostSearch(
                in: self.lifecycle.activeKeyWindow(),
                preferRightmost: preferRightmost
            )
            if src.hasPrefix("native:") {
                self.lifecycle.recordActionDiagnostic("\(src) -> \(self.lifecycle.tabBarAdapter.lastActionDiagnostic)")
            } else {
                self.lifecycle.recordActionDiagnostic(self.lifecycle.tabBarAdapter.lastActionDiagnostic)
            }
        }
        dockView.onTapSettings = { [weak self] in
            self?.presentUnifiedSettings()
        }
        dockView.onDiagnosticEvent = { [weak self] msg in
            self?.lifecycle.recordActionDiagnostic(msg)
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

        let activeModalVC = presentedSettingsVC ?? window.flatMap { topmostPresentedVC(from: $0.rootViewController) }

        // Instant zero-restart rollback when masterEnabled == false:
        // restore host tab bar, feed media frames/masks & all cleared backgrounds, keeping only the compact `功能` pill.
        if !config.masterEnabled {
            #if ENABLE_RECALL_VAULT
            LKLocalRecallVault.shared.setEnabled(false)
            #endif
            LKHostDMBridge.shared.resetAll()
            LKChatRoomCanvasManager.shared.restoreAll()
            LKXTimelineSkinManager.shared.restoreAll()
            LKProfileCanvasManager.shared.restoreAll()
            LKMessagesCanvasManager.shared.restoreAll()
            LKHostFeedPresentationController.shared.setEnabled(false, window: window)
            backdropManager.detachAndRestore()
            lifecycle.tabBarAdapter.restoreHostTabBarIfNeeded()
            if let window {
                ensureDockMounted(in: window, modalVC: activeModalVC)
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
        // strictly BELOW the sheet's actual modal container view (and above Douyin's root container).
        if isSettingsPresented {
            if LKHostBarSuppressionPolicy.shouldSuppressHostTabBar(
                masterEnabled: config.masterEnabled,
                glassDockEnabled: config.glassDockEnabled,
                isHostBarBound: tabSnapshot.mode.isBound
            ) {
                lifecycle.tabBarAdapter.setHostTabBarHidden(true)
            }
            if let window {
                ensureDockMounted(in: window, modalVC: activeModalVC)
            }
            return
        }

        let isExcludedScreen: Bool = {
            var cursor = leafVC
            var hops = 0
            while let current = cursor, hops < 10 {
                if LKHostSceneClassifier.isExcludedClass(NSStringFromClass(type(of: current))) {
                    return true
                }
                cursor = current.parent
                hops += 1
            }
            return false
        }()

        let effectiveScope: SceneScope
        if scope == .other,
           let tab = tabSnapshot.selectedTab,
           !isPushedOrModal(leafVC),
           !isExcludedScreen,
           !lifecycle.isExcludedOverlayVisible {
            switch tab {
            case .home: effectiveScope = .homeFeed
            case .messages: effectiveScope = .messages
            case .profile: effectiveScope = .profileSelf
            case .friends: effectiveScope = .other
            }
        } else {
            effectiveScope = scope
        }

        let isOverlayBlocked = isExcludedScreen || lifecycle.isExcludedOverlayVisible
        let xSkinScope: SceneScope = isOverlayBlocked ? .other : effectiveScope
        // On root Messages/Profile screens, do not tear down the backdrop solely for transient
        // non-replacing overlay heuristics that cause visible white/black background flashes.
        let backdropScope: SceneScope
        if effectiveScope == .homeFeed && isOverlayBlocked {
            backdropScope = .other
        } else if (effectiveScope == .messages || effectiveScope == .profileSelf) && !isExcludedScreen && !isPushedOrModal(leafVC) {
            backdropScope = effectiveScope
        } else {
            backdropScope = effectiveScope
        }

        let resolvedAppearance = resolveAppearance(config: config, window: window)
        let hasMessagesWallpaper = config.masterEnabled
            && config.backdropMasterEnabled
            && wallpaperStore.hasWallpaper
            && config.backdrop.isEnabled(for: .messages)
        let isMessagesCanvasWillRun = LKMessagesCanvasPolicy.resolveMode(
            masterEnabled: config.masterEnabled,
            messagesCanvasEnabled: config.messagesCanvasEnabled,
            hasWallpaper: hasMessagesWallpaper,
            scope: effectiveScope
        ) != .inactive
        let opaqueBottomLum = detectOpaqueBottomSurfaceLuminance(
            scope: effectiveScope,
            leafVC: leafVC,
            in: window,
            isMessagesTransparentized: isMessagesCanvasWillRun
        )
        let backdropDecision = backdropManager.sync(
            config: config,
            scope: backdropScope,
            targetViewController: leafVC,
            appearance: resolvedAppearance,
            isDynamicVideoPlaying: (effectiveScope == .homeFeed),
            opaqueBottomSurfaceLuminance: opaqueBottomLum
        )

        LKMessagesCanvasManager.shared.sync(
            config: config,
            scope: effectiveScope,
            targetViewController: leafVC,
            window: window,
            appearance: resolvedAppearance,
            middlePolarity: backdropDecision.zonePolarity.middleContent,
            hasWallpaper: backdropDecision.shouldDisplayBackdrop
        )

        LKProfileCanvasManager.shared.sync(
            config: config,
            scope: effectiveScope,
            targetViewController: leafVC,
            window: window,
            appearance: resolvedAppearance,
            middlePolarity: backdropDecision.zonePolarity.middleContent,
            hasWallpaper: backdropDecision.shouldDisplayBackdrop
        )

        LKXTimelineSkinManager.shared.sync(
            config: config,
            scope: xSkinScope,
            targetViewController: leafVC,
            window: window,
            appearance: resolvedAppearance
        )

        LKChatRoomCanvasManager.shared.sync(
            config: config,
            scope: effectiveScope,
            targetViewController: leafVC,
            window: window,
            hasWallpaper: backdropDecision.shouldDisplayBackdrop
        )

        LKHostDMBridge.shared.sync(
            config: config,
            scope: effectiveScope,
            topViewController: leafVC,
            window: window,
            appearance: resolvedAppearance,
            backdropLuminance: backdropDecision.effectiveZones.topChrome,
            messagesUnreadCount: tabSnapshot.messagesUnreadCount
        )

        #if ENABLE_RECALL_VAULT
        LKLocalRecallVault.shared.configure(
            isEnabled: config.masterEnabled && config.recallVaultEnabled,
            settings: config.recallVault
        )
        #endif

        guard let window else {
            return
        }

        ensureDockMounted(in: window, modalVC: activeModalVC)

        let shouldSuppressHostBar = LKHostBarSuppressionPolicy.shouldSuppressHostTabBar(
            masterEnabled: config.masterEnabled,
            glassDockEnabled: config.glassDockEnabled,
            isHostBarBound: tabSnapshot.mode.isBound
        )
        let hostBarDesiredVisible = LKHostTabBarSuppressor.shared.hostDesiredVisibility.isVisible
        let overlayBlocksDock = (currentDockMountMode == .sameLayerAsHostBar)
            ? isExcludedScreen
            : (isExcludedScreen || lifecycle.isExcludedOverlayVisible)
        let shouldShowDock = LKDockVisibilityPolicy.shouldShowDock(
            shouldSuppressHostBar: shouldSuppressHostBar,
            scope: scope,
            selectedTab: tabSnapshot.selectedTab,
            isPushedOrModal: isPushedOrModal(leafVC),
            isExcludedScreen: overlayBlocksDock,
            mountMode: currentDockMountMode,
            hostBarDesiredVisible: hostBarDesiredVisible
        )

        // Keep the host bar permanently suppressed even while modals/Camera/pushed pages sit above it,
        // so dismissing Camera never flashes the native 5-slot bar back onto screen!
        if shouldSuppressHostBar {
            lifecycle.tabBarAdapter.setHostTabBarHidden(true)
        } else {
            lifecycle.tabBarAdapter.restoreHostTabBarIfNeeded()
        }

        // Extend vertical feed media & clear bottom black bar / blur slabs / snapshots behind Liquid Glass.
        let shouldExpandFeed = LKFeedPresentationPolicy.shouldExpandMedia(
            masterEnabled: config.masterEnabled,
            glassDockEnabled: config.glassDockEnabled,
            layoutMode: config.homePortraitLayoutMode
        )
        LKHostFeedPresentationController.shared.setEnabled(shouldExpandFeed, window: window, leafVC: leafVC)

        if shouldShowDock {
            dockView.setRenderStyle(config.dockRenderStyle)
            dockView.setShowsLabels(config.dockShowLabels)
            dockView.setDockBarVisible(true)
            if let activeTab = tabSnapshot.selectedTab {
                dockView.setSelectedTab(activeTab, animated: true)
            }
            dockView.setBadges(
                friends: tabSnapshot.friendsUnreadCount,
                messages: tabSnapshot.messagesUnreadCount,
                friendsHasDot: tabSnapshot.friendsHasDot,
                messagesHasDot: tabSnapshot.messagesHasDot
            )
            dockView.updateBottomPolarity(backdropDecision.zonePolarity.bottomDock)
            if !config.dockAutoHideOnScroll {
                dockView.setScrollHidden(false, animated: true)
            }
        } else {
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

    /// Mounts `dockView` physically INSIDE the root tab page container (strictly inside any
    /// `UINavigationTransitionView`), so pushed detail screens (Chat Room, Settings, Others' Profile)
    /// naturally cover it with zero polling delay and interactive swipe-back reveals it cleanly
    /// only on the left root-tab half of the screen.
    private func ensureDockMounted(in window: UIWindow, modalVC: UIViewController?) {
        let hostBar = lifecycle.tabBarAdapter.boundHostBarView
        let sameLayerTarget = resolveDockRootTabTarget(for: hostBar, in: window)
        let nextMode = LKDockHostContainerPlanner.resolveMountMode(
            hasValidHostContainer: sameLayerTarget != nil,
            isHostBarInWindow: hostBar?.window === window || sameLayerTarget?.container.window === window
        )

        if nextMode == .sameLayerAsHostBar, let target = sameLayerTarget {
            let needsAttach = (dockView.superview !== target.container)
            if needsAttach {
                dockView.removeFromSuperview()
                mountedWindow = window
                mountedHostContainer = target.container
                if let anchor = target.anchor, anchor.superview === target.container {
                    target.container.insertSubview(dockView, aboveSubview: anchor)
                } else {
                    target.container.addSubview(dockView)
                }
                NSLayoutConstraint.activate([
                    dockView.topAnchor.constraint(equalTo: target.container.topAnchor),
                    dockView.leadingAnchor.constraint(equalTo: target.container.leadingAnchor),
                    dockView.trailingAnchor.constraint(equalTo: target.container.trailingAnchor),
                    dockView.bottomAnchor.constraint(equalTo: target.container.bottomAnchor),
                ])
            } else if let anchor = target.anchor, anchor.superview === target.container {
                if let anchorIdx = target.container.subviews.firstIndex(of: anchor),
                   let dockIdx = target.container.subviews.firstIndex(of: dockView),
                   dockIdx != anchorIdx + 1 {
                    target.container.insertSubview(dockView, aboveSubview: anchor)
                }
            } else if target.container.subviews.last !== dockView {
                target.container.bringSubviewToFront(dockView)
            }
            currentDockMountMode = .sameLayerAsHostBar
            lifecycle.isSameLayerDockActive = true
            dockMountSummary = "dock=rootTab[\(Self.shortSuperviewChain(of: target.container, stoppingAt: window))]"
            return
        }

        // Window-level fallback (e.g. unbound fail-safe, master kill-switch pill, or exotic hierarchy).
        currentDockMountMode = .windowFallback
        lifecycle.isSameLayerDockActive = false
        mountedHostContainer = nil
        dockMountSummary = "dock=winFallback"

        if mountedWindow !== window || dockView.superview !== window {
            dockView.removeFromSuperview()
            mountedWindow = window
            window.addSubview(dockView)
            NSLayoutConstraint.activate([
                dockView.topAnchor.constraint(equalTo: window.topAnchor),
                dockView.leadingAnchor.constraint(equalTo: window.leadingAnchor),
                dockView.trailingAnchor.constraint(equalTo: window.trailingAnchor),
                dockView.bottomAnchor.constraint(equalTo: window.bottomAnchor),
            ])
        }

        let rootChild = directWindowChild(containing: window.rootViewController?.viewIfLoaded, in: window)
        let modalViewCandidate = modalVC?.presentationController?.containerView ?? modalVC?.viewIfLoaded
        let modalChild = directWindowChild(containing: modalViewCandidate, in: window)

        let rootIndex = rootChild.flatMap { window.subviews.firstIndex(of: $0) }
        let modalIndex = modalChild.flatMap { window.subviews.firstIndex(of: $0) }

        switch LKDockZOrderPlanner.plan(rootContainerIndex: rootIndex, modalContainerIndex: modalIndex) {
        case .insertBelowModal(let targetIndex):
            if window.subviews.indices.contains(targetIndex) {
                let modalSubview = window.subviews[targetIndex]
                if modalSubview !== dockView {
                    window.insertSubview(dockView, belowSubview: modalSubview)
                    return
                }
            }
            window.bringSubviewToFront(dockView)
        case .bringToFront:
            if window.subviews.last !== dockView {
                window.bringSubviewToFront(dockView)
            }
        }
    }

    private func resolveDockRootTabTarget(
        for hostBar: UIView?,
        in window: UIWindow
    ) -> (container: UIView, anchor: UIView?)? {
        // Priority 1: Root tab controller's view itself (never an outer UINavigationController wrapper!).
        if let rootTabVC = lifecycle.tabBarAdapter.boundRootTabController {
            let candidateVC: UIViewController
            if let nav = rootTabVC as? UINavigationController, let first = nav.viewControllers.first {
                candidateVC = first
            } else {
                candidateVC = rootTabVC
            }
            if let v = candidateVC.viewIfLoaded,
               v.window === window,
               !Self.hasNavigationTransitionSubview(v),
               LKDockHostContainerPlanner.canHostSameLayerDock(containerSize: v.bounds.size, windowSize: window.bounds.size) {
                let anchor: UIView? = (hostBar?.superview === v) ? hostBar : nil
                return (v, anchor)
            }
        }

        // Priority 2: Root navigation controller's bottommost VC (`viewControllers.first`),
        // guaranteed to sit strictly INSIDE `UINavigationTransitionView`.
        if let rootNav = window.rootViewController as? UINavigationController,
           let firstVC = rootNav.viewControllers.first,
           let v = firstVC.viewIfLoaded,
           v.window === window,
           !Self.hasNavigationTransitionSubview(v),
           LKDockHostContainerPlanner.canHostSameLayerDock(containerSize: v.bounds.size, windowSize: window.bounds.size) {
            let anchor: UIView? = (hostBar?.superview === v) ? hostBar : nil
            return (v, anchor)
        }

        // Priority 3: Walk up from `hostBar`, explicitly skipping outer `UILayoutContainerView`
        // wrappers that own a `UINavigationTransitionView` (root cause of dock crossing chat swipe-back!).
        if let hostBar, hostBar.window === window {
            var anchor: UIView = hostBar
            var hops = 0
            while let parent = anchor.superview, parent !== window, hops < 6 {
                let isOuterNav = LKDockHostContainerPlanner.isOuterNavigationContainer(
                    hasNavigationTransitionChild: Self.hasNavigationTransitionSubview(parent)
                )
                let allowsGlassLift = !parent.clipsToBounds || parent.bounds.height >= window.bounds.height * 0.90
                if !isOuterNav
                    && allowsGlassLift
                    && LKDockHostContainerPlanner.canHostSameLayerDock(
                        containerSize: parent.bounds.size,
                        windowSize: window.bounds.size
                    ) {
                    return (parent, anchor)
                }
                anchor = parent
                hops += 1
            }
        }
        return nil
    }

    private static func hasNavigationTransitionSubview(_ view: UIView) -> Bool {
        view.subviews.contains { String(describing: type(of: $0)).contains("NavigationTransitionView") }
    }

    private static func shortSuperviewChain(of view: UIView, stoppingAt window: UIWindow) -> String {
        var names: [String] = []
        var cursor: UIView? = view
        var hops = 0
        while let cur = cursor, cur !== window, hops < 5 {
            names.append(String(describing: type(of: cur)))
            cursor = cur.superview
            hops += 1
        }
        return names.joined(separator: "<")
    }

    private func directWindowChild(containing candidate: UIView?, in window: UIWindow) -> UIView? {
        guard var cursor = candidate else { return nil }
        var hops = 0
        while hops < 24 {
            if cursor === window || cursor === dockView {
                return nil
            }
            if cursor.superview === window {
                return cursor
            }
            guard let parent = cursor.superview else {
                return nil
            }
            cursor = parent
            hops += 1
        }
        return nil
    }

    private func topmostPresentedVC(from root: UIViewController?) -> UIViewController? {
        var cursor = root?.presentedViewController
        var lastValid: UIViewController?
        var hops = 0
        while let current = cursor, hops < 10 {
            lastValid = current
            cursor = current.presentedViewController
            hops += 1
        }
        return lastValid
    }

    /// Detects opaque native host backgrounds physically covering the bottom dock region on un-skinned
    /// screens (e.g. M2 Douyin `消息` pure-white rows sitting on top of a dark custom wallpaper).
    /// Returns `nil` for `.homeFeed` (dynamic video stays locked) or when wallpaper shows through directly.
    private func detectOpaqueBottomSurfaceLuminance(
        scope: SceneScope,
        leafVC: UIViewController?,
        in window: UIWindow?,
        isMessagesTransparentized: Bool = false
    ) -> Double? {
        guard scope != .homeFeed, let leafVC, let rootView = leafVC.viewIfLoaded, let window else {
            return nil
        }

        // When M3 MessagesCanvas is active with a custom wallpaper, transparentized cells reveal the
        // wallpaper behind the dock — evaluate dock polarity against the wallpaper itself.
        if scope == .messages {
            let hasVisibleMessagesWallpaper = isMessagesTransparentized
                && wallpaperStore.hasWallpaper
                && configStore.config.backdropMasterEnabled
                && configStore.config.backdrop.isEnabled(for: .messages)
            if hasVisibleMessagesWallpaper {
                return nil
            }
            let bottomBandY = window.bounds.height - 96
            if let lum = sampleOpaqueBottomBackground(in: rootView, window: window, bandMinY: bottomBandY) {
                return lum
            }
            if leafVC.preferredStatusBarStyle == .darkContent || leafVC.traitCollection.userInterfaceStyle == .light {
                return 0.94
            }
            return nil
        }

        // When no custom wallpaper is displayed on other non-home root tabs, honor the VC's own
        // light/dark appearance (Douyin can run in-app Light theme while system is Dark).
        if !wallpaperStore.hasWallpaper || !configStore.config.backdropMasterEnabled || !configStore.config.backdrop.isEnabled(for: scope) {
            if leafVC.preferredStatusBarStyle == .darkContent {
                return 0.92
            }
            if leafVC.preferredStatusBarStyle == .lightContent {
                return 0.14
            }
            return leafVC.traitCollection.userInterfaceStyle == .light ? 0.90 : 0.14
        }
        return nil
    }

    private func sampleOpaqueBottomBackground(in rootView: UIView, window: UIWindow, bandMinY: CGFloat) -> Double? {
        var found: Double?
        func scan(_ view: UIView, depth: Int) {
            guard depth < 6, !view.isHidden, view.alpha >= 0.7 else { return }
            if String(describing: type(of: view)).hasPrefix("LK") { return }

            let frame = view.convert(view.bounds, to: window)
            let overlapsBottomBand = frame.width >= window.bounds.width * 0.65
                && frame.maxY >= bandMinY
                && frame.minY <= window.bounds.height - 20

            if overlapsBottomBand {
                if let tv = view as? UITableView,
                   let cell = tv.visibleCells.last,
                   let cellLum = luminanceIfOpaque(cell.contentView.backgroundColor)
                    ?? luminanceIfOpaque(cell.backgroundColor)
                    ?? luminanceIfOpaque(tv.backgroundColor) {
                    found = cellLum
                    return
                }
                if let lum = luminanceIfOpaque(view.backgroundColor) {
                    found = lum
                }
            }
            for sub in view.subviews {
                scan(sub, depth: depth + 1)
            }
        }
        scan(rootView, depth: 0)
        return found
    }

    private func luminanceIfOpaque(_ color: UIColor?) -> Double? {
        guard let color else { return nil }
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        guard color.getRed(&r, green: &g, blue: &b, alpha: &a), a >= 0.75 else {
            return nil
        }
        return WCAGContrastChecker.relativeLuminance(r: Double(r), g: Double(g), b: Double(b))
    }

    private func shouldShowSettingsEntryPill(
        scope: SceneScope,
        leafVC: UIViewController?,
        isSettingsPresented: Bool
    ) -> Bool {
        guard !isSettingsPresented else { return false }
        // Hide the floating `功能` pill by default once the native Douyin Settings entry is installed.
        // Keep it visible automatically if the user opts in or if the host Settings class was unavailable.
        let showPillPreference = configStore.config.showFloatingSettingsPill
        if !showPillPreference && LKHostSettingsEntryInjector.shared.isInstalled {
            return false
        }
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

    private func resolveHostSettingsStyle(from hostVC: UIViewController) -> UIUserInterfaceStyle? {
        if let screenStyle = hostVC.view.window?.windowScene?.screen.traitCollection.userInterfaceStyle,
           screenStyle != .unspecified {
            return screenStyle
        }
        if hostVC.preferredStatusBarStyle == .darkContent {
            return .light
        }
        if hostVC.preferredStatusBarStyle == .lightContent {
            return .dark
        }
        if let lum = luminanceIfOpaque(hostVC.viewIfLoaded?.backgroundColor) {
            return lum >= 0.55 ? .light : .dark
        }
        return hostVC.traitCollection.userInterfaceStyle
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

    public func openUnifiedSettings(from hostSettingsVC: UIViewController) {
        if let nav = hostSettingsVC.navigationController {
            let settingsVC = LuminaSettingsViewController(
                configStore: configStore,
                wallpaperStore: wallpaperStore,
                diagnosticProvider: { [weak self] in
                    self?.lifecycle.diagnosticSnapshot ?? LKHostDiagnosticSnapshot()
                }
            )
            settingsVC.preferredHostInterfaceStyle = resolveHostSettingsStyle(from: hostSettingsVC)
            settingsVC.onPreviewDMBanner = { [weak self] in
                self?.triggerDMBannerPreviewFromSettings()
            }
            settingsVC.onDidDismiss = { [weak self] in
                self?.handleSettingsDismissed()
            }
            // Hide dock cleanly before pushing onto Douyin's Settings navigation stack.
            dockView.setDockBarVisible(false)
            dockView.setSettingsPillVisible(false)
            nav.pushViewController(settingsVC, animated: true)
            return
        }
        presentUnifiedSettings()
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
        settingsVC.onPreviewDMBanner = { [weak self] in
            self?.triggerDMBannerPreviewFromSettings()
        }
        settingsVC.onRequestClose = { [weak self, weak settingsVC] in
            settingsVC?.dismiss(animated: true) {
                self?.handleSettingsDismissed()
            }
        }
        settingsVC.onWillAppear = { [weak self, weak window, weak settingsVC] in
            guard let self, let window else { return }
            self.ensureDockMounted(in: window, modalVC: settingsVC)
        }
        settingsVC.onDidAppear = { [weak self, weak window, weak settingsVC] in
            guard let self, let window else { return }
            self.ensureDockMounted(in: window, modalVC: settingsVC)
        }
        settingsVC.onWillDisappear = { [weak self, weak window, weak settingsVC] in
            guard let self, let window else { return }
            self.ensureDockMounted(in: window, modalVC: settingsVC)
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
        // Present FIRST while dock remains strictly in front; then place dock strictly BELOW the modal
        // containerView once UIKit attaches it (zero frame buried behind Douyin's root container!).
        presenter.present(settingsVC, animated: true)
        ensureDockMounted(in: window, modalVC: settingsVC)
        DispatchQueue.main.async { [weak self, weak window, weak settingsVC] in
            guard let self, let window else { return }
            self.ensureDockMounted(in: window, modalVC: settingsVC)
        }
    }

    private func handleSettingsDismissed() {
        presentedSettingsVC = nil
        lifecycle.performInspection()
        reconcileAll()
    }

    private func triggerDMBannerPreviewFromSettings() {
        let cfg = configStore.config
        let window = lifecycle.activeKeyWindow()
        let appearance = resolveAppearance(config: cfg, window: window)
        let lum = backdropManager.currentDecision.effectiveZones.topChrome
        LKHostDMBridge.shared.triggerDiagnosticPreviewBanner(
            in: window,
            config: cfg,
            appearance: appearance,
            backdropLuminance: lum
        )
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
