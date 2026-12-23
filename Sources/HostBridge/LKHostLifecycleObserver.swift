import Foundation

/// Pure-Swift Z-order decision ensuring the Liquid Glass dock sits strictly ABOVE the host's
/// root content container and strictly BELOW any presented modal sheet/picker `UITransitionView`.
public enum LKDockZOrderDecision: Equatable, Sendable {
    case insertBelowModal(index: Int)
    case bringToFront
}

public enum LKDockZOrderPlanner {
    /// Never buries the dock below `rootContainerIndex` (fixes Douyin windows whose `subviews[0]`
    /// is an opaque background layer beneath the actual full-screen root `UITransitionView`).
    public static func plan(
        rootContainerIndex: Int?,
        modalContainerIndex: Int?
    ) -> LKDockZOrderDecision {
        guard let modalIndex = modalContainerIndex, modalIndex >= 0 else {
            return .bringToFront
        }
        if let rootIndex = rootContainerIndex, modalIndex <= rootIndex {
            return .bringToFront
        }
        return .insertBelowModal(index: modalIndex)
    }
}

#if canImport(UIKit)
import UIKit
import ObjectiveC.runtime
import LuminaCore

/// Non-invasive UIKit lifecycle bridge that observes `UIViewController.viewDidAppear(_:)`
/// and `UIApplication.didBecomeActiveNotification`, keeping `SceneContextRouter`,
/// `LKHostTabBarAdapter`, primary scroll-hide telemetry, and sanitized diagnostics synchronized.
///
/// Safety guarantees:
/// - Never activates inside `LuminaMotionDemo` (`com.luminakit.motiondemo`) or XCTest processes.
/// - Always invokes the host's original `viewDidAppear(_:)` IMP FIRST without altering arguments.
/// - Coalesces rapid transitions to 1 main-thread inspection per runloop tick.
@MainActor
public final class LKHostLifecycleObserver {
    public static let shared = LKHostLifecycleObserver()

    public let router: SceneContextRouter
    public let tabBarAdapter = LKHostTabBarAdapter()

    public var onSceneChanged: ((SceneScope, UIViewController?, UIWindow?, LKHostTabBarSnapshot) -> Void)?
    public var onScrollDirectionChanged: ((Bool) -> Void)?
    public var dockMountSummaryProvider: (() -> String)?
    public var messagesCanvasSummaryProvider: (() -> String)?
    public var profileCanvasSummaryProvider: (() -> String)?
    public var xTimelineSkinSummaryProvider: (() -> String)?
    public var chatRoomCanvasSummaryProvider: (() -> String)?
    public var dmBridgeSummaryProvider: (() -> String)?
    public var recallVaultSummaryProvider: (() -> String)?

    public private(set) var isInstalled: Bool = false
    public private(set) var isExcludedOverlayVisible: Bool = false
    /// When `true`, the dock is mounted on the same Z-layer as the host tab bar so pushed/modal
    /// panels cover it naturally; skips expensive 0.25s full-window overlay tree scans.
    public var isSameLayerDockActive: Bool = false
    public private(set) var activeViewController: UIViewController?
    public private(set) var diagnosticSnapshot: LKHostDiagnosticSnapshot = LKHostDiagnosticSnapshot()

    private var inspectionScheduled = false
    private var shieldTimer: Timer?
    private var scrollObservation: NSKeyValueObservation?
    private weak var observedScrollView: UIScrollView?
    private var lastScrollOffsetY: CGFloat = 0
    private var lastReportedScrollHidden = false

    private init() {
        self.router = SceneContextRouter(initialScope: .other)
    }

    public static var isSafeToActivateInCurrentProcess: Bool {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return false
        }
        if Bundle.main.bundleIdentifier == "com.luminakit.motiondemo" {
            return false
        }
        return true
    }

    /// Installs the guarded `UIViewController.viewDidAppear(_:)` observation hook once.
    @discardableResult
    public func installIfAllowed() -> Bool {
        guard !isInstalled, Self.isSafeToActivateInCurrentProcess else {
            return false
        }
        isInstalled = true

        UIViewController.lk_installLifecycleObserverOnce()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAppBecameActive),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWindowBecameVisible),
            name: UIWindow.didBecomeVisibleNotification,
            object: nil
        )
        scheduleInspection()
        scheduleColdLaunchShieldBurst()
        startShieldGuard()
        return true
    }

    /// 0.25s lightweight guard tick: reinforces host-bar shield AND detects animated overlay panels
    /// (such as Douyin's Comment sheet) that mount without firing `viewDidAppear`.
    private func startShieldGuard() {
        guard shieldTimer == nil else { return }
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.shieldTick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        shieldTimer = timer
    }

    private func shieldTick() {
        guard isInstalled else { return }
        var needsInspect = LKHostTabBarSuppressor.shared.reinforceIfNeeded()
        if !isSameLayerDockActive, let window = activeKeyWindow() {
            let overlayNow = detectExcludedOverlay(in: window)
            if overlayNow != isExcludedOverlayVisible {
                isExcludedOverlayVisible = overlayNow
                needsInspect = true
            }
        } else if isSameLayerDockActive && isExcludedOverlayVisible {
            isExcludedOverlayVisible = false
        }
        if needsInspect {
            scheduleInspection()
        }
    }

    public func detectExcludedOverlay(in window: UIWindow?) -> Bool {
        guard let window else { return false }
        func scanVCs(_ vc: UIViewController, depth: Int) -> Bool {
            guard depth < 6 else { return false }
            let cls = NSStringFromClass(type(of: vc))
            if LKHostSceneClassifier.isExcludedOverlayClass(cls),
               let v = vc.viewIfLoaded, !v.isHidden, v.alpha > 0.05,
               v.bounds.height >= 140, v.bounds.width >= window.bounds.width * 0.60 {
                return true
            }
            if let presented = vc.presentedViewController, !presented.isBeingDismissed,
               scanVCs(presented, depth: depth + 1) {
                return true
            }
            for child in vc.children {
                if scanVCs(child, depth: depth + 1) { return true }
            }
            return false
        }
        if let root = window.rootViewController, scanVCs(root, depth: 0) {
            return true
        }
        // Also inspect overlay views added directly to `window` or root container without child VC registration.
        func scanViews(_ view: UIView, depth: Int) -> Bool {
            guard depth < 9, !view.isHidden, view.alpha > 0.05 else { return false }
            let cls = NSStringFromClass(type(of: view))
            if cls.hasPrefix("LK") { return false }
            if depth >= 1 && LKHostSceneClassifier.isExcludedOverlayClass(cls) {
                let frame = view.convert(view.bounds, to: window)
                if frame.height >= 140 && frame.width >= window.bounds.width * 0.60 && frame.maxY >= window.bounds.height * 0.55 {
                    return true
                }
            }
            for sub in view.subviews {
                if scanViews(sub, depth: depth + 1) { return true }
            }
            return false
        }
        return scanViews(window, depth: 0)
    }

    public func recordActionDiagnostic(_ text: String) {
        tabBarAdapter.recordActionDiagnostic(text)
        diagnosticSnapshot.lastActionDiagnostic = text
    }

    private func scheduleColdLaunchShieldBurst() {
        // Early scans ensure the host bar is permanently shielded BEFORE cold-start finishes rendering.
        let delays: [TimeInterval] = [0.05, 0.15, 0.35, 0.70, 1.20, 2.00]
        for delay in delays {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.isInstalled else { return }
                if !self.tabBarAdapter.snapshot.mode.isBound {
                    self.performInspection()
                } else {
                    LKHostTabBarSuppressor.shared.reinforceIfNeeded()
                }
            }
        }
    }

    @objc private func handleWindowBecameVisible() {
        guard isInstalled else { return }
        scheduleInspection()
    }

    public func teardownScrollObserver() {
        scrollObservation?.invalidate()
        scrollObservation = nil
        observedScrollView = nil
        lastReportedScrollHidden = false
    }

    internal func notifyViewControllerDidAppear(_ vc: UIViewController) {
        guard isInstalled else { return }
        let cls = NSStringFromClass(type(of: vc))
        // Ignore LuminaKit's own Settings sheet, native dock VC, and system photo picker.
        if cls.contains("LuminaSettingsViewController") || cls.contains("LKSettingsDetail") || cls.contains("PHPicker") || cls.contains("LKNativeDock") {
            return
        }
        scheduleInspection()
    }

    @objc private func handleAppBecameActive() {
        guard isInstalled else { return }
        scheduleInspection()
    }

    public func scheduleInspection() {
        guard !inspectionScheduled else { return }
        inspectionScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.inspectionScheduled = false
            self.performInspection()
        }
    }

    private var lastInspectionTime: TimeInterval = 0
    private weak var lastInspectedVC: UIViewController?

    public func performInspection() {
        let now = CACurrentMediaTime()
        let window = activeKeyWindow()
        let rawTopVC = window?.rootViewController.flatMap { topVisibleViewController(from: $0) }
        if let rawTopVC {
            let cls = NSStringFromClass(type(of: rawTopVC))
            if cls.contains("LuminaSettingsViewController") || cls.contains("LKSettingsDetail") || cls.contains("PHPicker") || cls.contains("LKNativeDock") {
                return
            }
        }
        // Avoid redundant inspections when the same VC fires repeated lifecycle callbacks.
        if rawTopVC === lastInspectedVC && (now - lastInspectionTime) < 0.12 && tabBarAdapter.snapshot.mode.isBound {
            return
        }
        lastInspectionTime = now
        lastInspectedVC = rawTopVC
        let tabSnapshot = tabBarAdapter.refresh(in: window)
        let leafVC = rawTopVC
        activeViewController = leafVC
        isExcludedOverlayVisible = isSameLayerDockActive ? false : detectExcludedOverlay(in: window)

        let scope: SceneScope
        let topClassName: String
        if let leafVC {
            let signal = buildSignal(for: leafVC, tabSnapshot: tabSnapshot)
            scope = LKHostSceneClassifier.classify(signal)
            topClassName = signal.className
        } else {
            scope = .other
            topClassName = "None"
        }

        let info = Bundle.main.infoDictionary
        let sdkVer = (info?["DTPlatformVersion"] as? String) ?? (info?["DTSDKName"] as? String) ?? "unknown"
        let compatFlag: String
        if let rawCompat = info?["UIDesignRequiresCompatibility"] as? Bool {
            compatFlag = rawCompat ? "Compat=YES" : "Compat=NO"
        } else {
            compatFlag = "Compat=unset"
        }
        let hostSDKSummary = "SDK=\(sdkVer), \(compatFlag), OS=\(ProcessInfo.processInfo.operatingSystemVersion.majorVersion).\(ProcessInfo.processInfo.operatingSystemVersion.minorVersion)"

        router.update(scope: scope)
        diagnosticSnapshot = LKHostDiagnosticSnapshot(
            activeScope: scope,
            topViewControllerClass: topClassName,
            tabBarAdapterSummary: tabSnapshot.mode.summaryText,
            tabBindingDetails: tabSnapshot.bindingDetails,
            detectedTabLabels: tabSnapshot.detectedLabels,
            selectedTab: tabSnapshot.selectedTab,
            friendsUnreadCount: tabSnapshot.friendsUnreadCount,
            messagesUnreadCount: tabSnapshot.messagesUnreadCount,
            isHostHookInstalled: isInstalled,
            hostSDKInfo: hostSDKSummary,
            lastActionDiagnostic: tabBarAdapter.lastActionDiagnostic,
            feedPresentationSummary: {
                let base = LKHostFeedPresentationController.shared.diagnosticSummary
                if let extra = dockMountSummaryProvider?(), !extra.isEmpty {
                    return "\(base) \(extra)"
                }
                return base
            }(),
            messagesCanvasSummary: messagesCanvasSummaryProvider?() ?? "",
            profileCanvasSummary: profileCanvasSummaryProvider?() ?? "",
            xTimelineSkinSummary: xTimelineSkinSummaryProvider?() ?? "",
            chatRoomCanvasSummary: chatRoomCanvasSummaryProvider?() ?? "",
            dmBridgeSummary: dmBridgeSummaryProvider?() ?? "",
            recallVaultSummary: recallVaultSummaryProvider?() ?? ""
        )

        attachPrimaryScrollObserverIfAppropriate(for: leafVC, scope: scope)
        onSceneChanged?(scope, leafVC, window, tabSnapshot)
    }

    public func activeKeyWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive }
        for scene in scenes {
            if let key = scene.windows.first(where: { $0.isKeyWindow && !String(describing: type(of: $0)).hasPrefix("LK") }) {
                return key
            }
            if let normal = scene.windows.first(where: { $0.windowLevel == .normal && !$0.isHidden }) {
                return normal
            }
        }
        return nil
    }

    // MARK: - View Controller & Scroll Introspection

    private func topVisibleViewController(from root: UIViewController, depth: Int = 0) -> UIViewController {
        guard depth < 14 else { return root }
        if let presented = root.presentedViewController, !presented.isBeingDismissed {
            return topVisibleViewController(from: presented, depth: depth + 1)
        }
        if let nav = root as? UINavigationController, let visible = nav.visibleViewController {
            return topVisibleViewController(from: visible, depth: depth + 1)
        }
        if let tab = root as? UITabBarController, let selected = tab.selectedViewController {
            return topVisibleViewController(from: selected, depth: depth + 1)
        }
        return root
    }

    private func buildSignal(for vc: UIViewController, tabSnapshot: LKHostTabBarSnapshot) -> LKHostViewSignal {
        var ancestors: [String] = []
        var parentCursor = vc.parent
        var hops = 0
        while let p = parentCursor, hops < 8 {
            ancestors.append(NSStringFromClass(type(of: p)))
            parentCursor = p.parent
            hops += 1
        }

        let navDepth = vc.navigationController?.viewControllers.count ?? 1
        let isPresented = (vc.presentingViewController != nil) || (vc.navigationController?.presentingViewController != nil)
        let isSystemModal = (vc is UIAlertController)
            || NSStringFromClass(type(of: vc)).contains("PHPicker")
            || NSStringFromClass(type(of: vc)).contains("SFSafari")

        let hasChatInput = detectBottomTextInput(in: vc.viewIfLoaded)
        let buttonLabels = collectShortButtonLabels(in: vc.viewIfLoaded)

        return LKHostViewSignal(
            className: NSStringFromClass(type(of: vc)),
            ancestorClassNames: ancestors,
            navigationTitle: vc.navigationItem.title ?? vc.title,
            tabBarTitle: vc.tabBarItem?.title,
            selectedRootTab: tabSnapshot.selectedTab,
            navigationStackDepth: navDepth,
            isPresentedModal: isPresented,
            isSystemModal: isSystemModal,
            hasChatTextInput: hasChatInput,
            visibleButtonLabels: buttonLabels
        )
    }

    private func detectBottomTextInput(in rootView: UIView?) -> Bool {
        guard let rootView else { return false }
        let height = rootView.bounds.height
        guard height > 200 else { return false }
        var found = false
        func scan(_ view: UIView, depth: Int) {
            guard !found, depth < 8, !view.isHidden, view.alpha > 0.05 else { return }
            if view is UITextView || view is UITextField {
                let frame = view.convert(view.bounds, to: rootView)
                if frame.minY >= height * 0.55 && frame.height <= 140 {
                    found = true
                    return
                }
            }
            for sub in view.subviews {
                scan(sub, depth: depth + 1)
            }
        }
        scan(rootView, depth: 0)
        return found
    }

    private func collectShortButtonLabels(in rootView: UIView?) -> [String] {
        guard let rootView else { return [] }
        var labels: [String] = []
        func scan(_ view: UIView, depth: Int) {
            guard labels.count < 24, depth < 7, !view.isHidden, view.alpha > 0.05 else { return }
            if let btn = view as? UIButton, let text = btn.currentTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
               !text.isEmpty, text.count <= 8 {
                labels.append(text)
            }
            for sub in view.subviews {
                scan(sub, depth: depth + 1)
            }
        }
        scan(rootView, depth: 0)
        return labels
    }

    private func attachPrimaryScrollObserverIfAppropriate(for vc: UIViewController?, scope: SceneScope) {
        guard scope == .messages || scope == .profileSelf || scope == .profileOther,
              let rootView = vc?.viewIfLoaded,
              let primaryScroll = findPrimaryVerticalScrollView(in: rootView) else {
            teardownScrollObserver()
            onScrollDirectionChanged?(false)
            return
        }

        if observedScrollView === primaryScroll {
            return
        }

        teardownScrollObserver()
        observedScrollView = primaryScroll
        lastScrollOffsetY = primaryScroll.contentOffset.y
        lastReportedScrollHidden = false

        scrollObservation = primaryScroll.observe(\.contentOffset, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, let scrollView = self.observedScrollView else { return }
                self.handleScrollOffsetChanged(scrollView)
            }
        }
    }

    private func handleScrollOffsetChanged(_ scrollView: UIScrollView) {
        let y = scrollView.contentOffset.y
        let delta = y - lastScrollOffsetY
        lastScrollOffsetY = y

        // Always keep dock visible near top or near bottom edge so last row & header are never trapped.
        let nearTop = y <= -scrollView.adjustedContentInset.top + 28
        let maxOffset = max(0, scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom)
        let nearBottom = maxOffset > 60 && y >= maxOffset - 36

        let shouldHide: Bool
        if nearTop || nearBottom {
            shouldHide = false
        } else if delta > 14 {
            shouldHide = true
        } else if delta < -10 {
            shouldHide = false
        } else {
            return
        }

        if shouldHide != lastReportedScrollHidden {
            lastReportedScrollHidden = shouldHide
            onScrollDirectionChanged?(shouldHide)
        }
    }

    private func findPrimaryVerticalScrollView(in root: UIView) -> UIScrollView? {
        var best: UIScrollView?
        var bestArea: CGFloat = 0
        func scan(_ view: UIView, depth: Int) {
            guard depth < 8, !view.isHidden, view.alpha > 0.05 else { return }
            if String(describing: type(of: view)).hasPrefix("LK") { return }
            if let sv = view as? UIScrollView, !sv.isPagingEnabled {
                let area = sv.bounds.width * sv.bounds.height
                if area > bestArea && sv.bounds.height >= 260 {
                    bestArea = area
                    best = sv
                }
            }
            for sub in view.subviews {
                scan(sub, depth: depth + 1)
            }
        }
        scan(root, depth: 0)
        return best
    }
}

private extension UIViewController {
    static func lk_installLifecycleObserverOnce() {
        let pairs: [(Selector, Selector)] = [
            (#selector(UIViewController.viewWillAppear(_:)), #selector(UIViewController.lk_swizzled_viewWillAppear(_:))),
            (#selector(UIViewController.viewDidAppear(_:)), #selector(UIViewController.lk_swizzled_viewDidAppear(_:))),
        ]
        for (originalSel, swizzledSel) in pairs {
            guard let originalMethod = class_getInstanceMethod(UIViewController.self, originalSel),
                  let swizzledMethod = class_getInstanceMethod(UIViewController.self, swizzledSel) else {
                continue
            }
            method_exchangeImplementations(originalMethod, swizzledMethod)
        }
    }

    @objc func lk_swizzled_viewWillAppear(_ animated: Bool) {
        // Always execute original host implementation first.
        lk_swizzled_viewWillAppear(animated)
        LKHostLifecycleObserver.shared.notifyViewControllerDidAppear(self)
    }

    @objc func lk_swizzled_viewDidAppear(_ animated: Bool) {
        // Always execute original host implementation first.
        lk_swizzled_viewDidAppear(animated)
        LKHostLifecycleObserver.shared.notifyViewControllerDidAppear(self)
    }
}
#endif
