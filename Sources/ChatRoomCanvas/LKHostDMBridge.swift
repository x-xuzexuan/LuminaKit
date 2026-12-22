#if canImport(UIKit)
import UIKit
import LuminaCore
import LKGlassKit
import FloatingDMNotification

/// Safe, clean-room M4 host bridge connecting `DMNotificationCoordinator`,
/// `LKFloatingChatTransition`, and `DMNotificationPolicy` inside a host app (e.g. Douyin).
///
/// Key M4-Spike guarantees:
/// - **Zero audio**, **zero private Apple APIs**, **zero global swizzles**, **zero read-receipt mutation**.
/// - **Fail-closed input classification**: walks public `isFirstResponder` so typing in Search,
///   Password, OTP, or ambiguous fields always suppresses floating banners.
/// - **Silent unread-delta pulse**: emits `"收到一条新私信"` only when `messagesUnreadCount`
///   strictly increases after cold-launch baseline settles.
/// - **Diagnostic preview trigger**: lets users test banner pop-in -> expand floating chat ->
///   pull-down dismiss -> Dynamic Island collapse live over the host app from Settings.
@MainActor
public final class LKHostDMBridge {
    public static let shared = LKHostDMBridge()

    public let coordinator = DMNotificationCoordinator(
        tuning: .m1InitialDefaults,
        mountMode: .hostOverlay
    )
    public let floatingChatTransition = LKFloatingChatTransition()

    private var unreadDetector = LKDMUnreadDeltaDetector()
    private var lastContext: DMNotificationContext = DMNotificationContext()
    private var lastSettings: DMNotificationSettings = .default
    private var lastAppearance: ResolvedInterfaceStyle = .dark
    private var lastBackdropLuminance: Double = 0.25
    private var lastStatusText: String = "idle"
    private var previewSequence: Int = 0
    private var cachedIMHints: String?

    private var isSafeAllowlistProvider: (() -> Bool)?

    private init() {
        coordinator.onStateChanged = { [weak self] _, _, detail in
            self?.lastStatusText = detail
        }
        coordinator.onTapBannerToExpand = { [weak self] payload, card, mount in
            guard let self else { return }
            self.floatingChatTransition.presentFloatingChat(
                from: card,
                payload: payload,
                on: mount,
                appearance: self.lastAppearance,
                backdropLuminance: self.lastBackdropLuminance,
                tier: LKGlassCapabilityProbe.currentTier(),
                tuning: self.coordinator.queue.tuning,
                reduceMotion: UIAccessibility.isReduceMotionEnabled
            )
        }
        floatingChatTransition.onDismissCompleted = { [weak self] in
            guard let self else { return }
            let isSafe = self.isSafeAllowlistProvider?()
                ?? DMNotificationPolicy.isSafeAllowlistScene(self.lastContext, config: self.lastSettings)
            self.coordinator.notifyFloatingChatDidClose(isSafeAllowlistScene: isSafe)
        }
    }

    public var isFloatingChatOpen: Bool {
        floatingChatTransition.isPresented
    }

    public var diagnosticSummary: String {
        let hints = cachedIMHints ?? probeIMClassHints()
        cachedIMHints = hints
        let chatState = floatingChatTransition.isPresented ? "OPEN" : "OFF"
        return "dm-bridge=\(lastSettings.enabled ? "ON" : "OFF")(state=\(lastStatusText),q=\(coordinator.queue.pendingQueue.count),chat=\(chatState),im=[\(hints)])"
    }

    /// Synchronizes environment, mount window, and live unread-delta detection.
    public func sync(
        config: LuminaConfig,
        scope: SceneScope,
        topViewController: UIViewController?,
        window: UIWindow?,
        appearance: ResolvedInterfaceStyle,
        backdropLuminance: Double,
        messagesUnreadCount: Int
    ) {
        self.lastAppearance = appearance
        self.lastBackdropLuminance = backdropLuminance
        self.lastSettings = config.dmNotification

        if !config.masterEnabled || !config.dmNotification.enabled {
            resetAll()
            return
        }

        if let window {
            coordinator.attach(to: window)
        }

        var tuning = coordinator.queue.tuning
        tuning.autoDismissDuration = config.dmNotification.autoDismissSeconds
        coordinator.updateEnvironment(
            appearance: appearance,
            backdropLuminance: backdropLuminance,
            showMessagePreview: config.dmNotification.showMessagePreview,
            tuning: tuning,
            mountMode: config.dmNotification.mountMode,
            samplingHealthy: true,
            forceTier2Fallback: false,
            reduceMotionOverride: (config.dmNotification.motionIntensity == .reduced) || UIAccessibility.isReduceMotionEnabled,
            glassStyle: .clear
        )

        let context = buildContext(
            scope: scope,
            topVC: topViewController,
            window: window
        )
        self.lastContext = context
        self.isSafeAllowlistProvider = { [weak self] in
            guard let self else { return false }
            return DMNotificationPolicy.isSafeAllowlistScene(self.lastContext, config: self.lastSettings)
        }

        // Silent unread-delta pulse (never mutates read receipts, never fires on cold-launch baseline).
        if let delta = unreadDetector.observe(count: messagesUnreadCount), delta > 0 {
            let preview = delta == 1 ? "收到一条新私信" : "收到 \(delta) 条新私信"
            let payload = DMNotificationPayload(
                id: UUID().uuidString,
                conversationID: "host-unread-pulse",
                senderName: "新私信",
                messagePreview: preview,
                timestampText: "现在",
                avatarSeed: "luminakit-dm-\(delta)",
                receivedAt: CACurrentMediaTime()
            )
            _ = coordinator.receive(
                payload: payload,
                context: context,
                config: config.dmNotification
            )
        }
    }

    /// Triggers an interactive M4 preview banner directly over the active host window so the user
    /// can test pop-in -> expand floating chat -> pull-down dismiss -> Dynamic Island collapse.
    public func triggerDiagnosticPreviewBanner(
        in window: UIWindow?,
        config: LuminaConfig,
        appearance: ResolvedInterfaceStyle,
        backdropLuminance: Double
    ) {
        guard let window else { return }
        previewSequence += 1
        self.lastAppearance = appearance
        self.lastBackdropLuminance = backdropLuminance
        self.lastSettings = config.dmNotification

        coordinator.attach(to: window)
        var tuning = coordinator.queue.tuning
        tuning.autoDismissDuration = config.dmNotification.autoDismissSeconds
        coordinator.updateEnvironment(
            appearance: appearance,
            backdropLuminance: backdropLuminance,
            showMessagePreview: config.dmNotification.showMessagePreview,
            tuning: tuning,
            mountMode: config.dmNotification.mountMode,
            samplingHealthy: true,
            forceTier2Fallback: false,
            reduceMotionOverride: (config.dmNotification.motionIntensity == .reduced) || UIAccessibility.isReduceMotionEnabled,
            glassStyle: .clear
        )
        let payload = DMNotificationPayload(
            id: "preview-\(previewSequence)",
            conversationID: "lk-preview-\(previewSequence)",
            senderName: "LuminaKit 预览",
            messagePreview: "点击展开悬浮聊天窗，下拉或点空白处收起（零音频）",
            timestampText: "刚刚",
            avatarSeed: "lk-preview-\(previewSequence)",
            receivedAt: CACurrentMediaTime()
        )
        coordinator.enqueueDirectly(payload)
    }

    public func resetAll() {
        floatingChatTransition.forceTeardownImmediately()
        coordinator.resetAll()
        unreadDetector.reset()
        lastStatusText = "reset"
    }

    // MARK: - Context & Input Classification (Public UIKit Only)

    private func buildContext(
        scope: SceneScope,
        topVC: UIViewController?,
        window: UIWindow?
    ) -> DMNotificationContext {
        let isForeground = UIApplication.shared.applicationState == .active
        let safeScene: ForegroundSafeScene
        switch scope {
        case .homeFeed: safeScene = .homeFeedPortrait
        case .messages: safeScene = .messagesList
        case .profileSelf: safeScene = .profileSelf
        case .chatRoom: safeScene = .normalChatRoom
        case .profileOther, .other: safeScene = .unknown
        }

        var hardOverlays = Set<HardSuppressedOverlay>()
        var defaultSuppressed = Set<DefaultSuppressedState>()
        var hasUnrecognizedModal = false

        if let topVC {
            let cls = NSStringFromClass(type(of: topVC)).lowercased()
            if cls.contains("login") || cls.contains("oauth") || cls.contains("auth") {
                hardOverlays.insert(.loginOrAuth)
            }
            if cls.contains("captcha") || cls.contains("verify") {
                hardOverlays.insert(.verificationOrOTP)
            }
            if cls.contains("pay") || cls.contains("checkout") || cls.contains("cashier") {
                hardOverlays.insert(.paymentOrCheckout)
            }
            if cls.contains("liveroom") || cls.contains("liveaudience") || cls.contains("livebroadcast") {
                defaultSuppressed.insert(.liveStreaming)
            }
            if cls.contains("camera") || cls.contains("record") || cls.contains("shoot") || cls.contains("videoedit") {
                defaultSuppressed.insert(.cameraOrRecordingOrEditing)
            }
            if topVC is UIAlertController || cls.contains("activityview") {
                defaultSuppressed.insert(.systemAlertOrActionOrShareSheet)
            } else if topVC.presentingViewController != nil && safeScene == .unknown {
                hasUnrecognizedModal = true
            }
        }

        if let window, window.bounds.width > window.bounds.height {
            defaultSuppressed.insert(.landscapeFullscreenVideo)
        }

        let inputClass = detectActiveInput(in: window, scope: scope)

        return DMNotificationContext(
            isAppForeground: isForeground,
            safeScene: safeScene,
            activeConversationID: nil,
            isFloatingChatWindowOpen: floatingChatTransition.isPresented,
            inputClassification: inputClass,
            activeHardOverlays: hardOverlays,
            activeDefaultSuppressedStates: defaultSuppressed,
            hasUnrecognizedModalPresented: hasUnrecognizedModal
        )
    }

    private func detectActiveInput(in window: UIWindow?, scope: SceneScope) -> ActiveInputClassification {
        guard let window, let responder = findFirstResponder(in: window, depth: 0) else {
            return .none
        }
        if let tf = responder as? UITextField {
            return LKHostInputClassifier.classify(
                isEditingText: true,
                isSecureTextEntry: tf.isSecureTextEntry,
                contentTypeToken: tf.textContentType?.rawValue,
                placeholder: tf.placeholder,
                accessibilityLabel: tf.accessibilityLabel,
                scope: scope
            )
        }
        if let tv = responder as? UITextView {
            return LKHostInputClassifier.classify(
                isEditingText: true,
                isSecureTextEntry: tv.isSecureTextEntry,
                contentTypeToken: tv.textContentType?.rawValue,
                placeholder: nil,
                accessibilityLabel: tv.accessibilityLabel,
                scope: scope
            )
        }
        return .none
    }

    private func findFirstResponder(in view: UIView, depth: Int) -> UIView? {
        guard depth < 14, !view.isHidden else { return nil }
        if view.isFirstResponder {
            return view
        }
        for sub in view.subviews {
            if let hit = findFirstResponder(in: sub, depth: depth + 1) {
                return hit
            }
        }
        return nil
    }

    /// Read-only existence probe for generic IM class names (zero invocation, zero swizzling).
    private func probeIMClassHints() -> String {
        let candidates = [
            "AWEIMChatViewController",
            "AWEIMConversationViewController",
            "AWEIMMessageListViewController",
            "AWEIMSessionListViewController",
            "AWEIMMessageService",
            "AWEIMConversationService",
            "TIMXOMessage",
            "TIMXOConversation",
        ]
        let hits = candidates.filter { NSClassFromString($0) != nil }
        return hits.isEmpty ? "none" : hits.joined(separator: ",")
    }
}
#endif
