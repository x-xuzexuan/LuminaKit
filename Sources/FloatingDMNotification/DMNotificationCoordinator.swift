#if canImport(UIKit)
import UIKit
import LuminaCore
import LKGlassKit

/// Coordinates foreground DM notification banners, short FIFO queue, swipe-up dismiss,
/// tap-to-expand floating chat suspension, and safe allowlist resume. Strictly zero audio.
@MainActor
public final class DMNotificationCoordinator: NSObject {
    public var onTapBannerToExpand: ((DMNotificationPayload, LKDMNotificationCardView, DMNotificationMount) -> Void)?
    public var onStateChanged: ((DMQueueState, Int, String) -> Void)?

    public let queue: DMNotificationQueue
    public let mountManager: DMNotificationMountManager
    public private(set) var cardView: LKDMNotificationCardView?

    private let animator = LKDMNotificationMorphAnimator()
    private var rebloomGeneration: UInt64 = 0
    private weak var hostWindow: UIWindow?
    private var tickTimer: Timer?
    private var showMessagePreview: Bool = true
    private var appearance: ResolvedInterfaceStyle = .dark
    private var backdropLuminance: Double = 0.25
    private var glassStyle: LKGlassStyleVariant = .clear
    private var glassTier: LKGlassInteractionTier = LKGlassCapabilityProbe.currentTier()
    private var reduceMotionOverride: Bool = false
    private var panStartFrame: CGRect = .zero

    public init(
        tuning: MotionTuningParameters = .m1InitialDefaults,
        mountMode: NotificationMountMode = .hostOverlay
    ) {
        self.queue = DMNotificationQueue(tuning: tuning)
        self.mountManager = DMNotificationMountManager(requestedMode: mountMode)
        super.init()
    }

    public func attach(to window: UIWindow) {
        self.hostWindow = window
        syncTickTimerLifecycle()
    }

    public func updateEnvironment(
        appearance: ResolvedInterfaceStyle,
        backdropLuminance: Double,
        showMessagePreview: Bool,
        tuning: MotionTuningParameters,
        mountMode: NotificationMountMode,
        samplingHealthy: Bool,
        forceTier2Fallback: Bool,
        reduceMotionOverride: Bool,
        glassStyle: LKGlassStyleVariant = .clear
    ) {
        self.appearance = appearance
        self.backdropLuminance = backdropLuminance
        self.showMessagePreview = showMessagePreview
        self.reduceMotionOverride = reduceMotionOverride
        self.glassStyle = glassStyle
        queue.updateTuning(tuning)
        mountManager.configure(requestedMode: mountMode, samplingHealthy: samplingHealthy)
        self.glassTier = LKGlassCapabilityProbe.resolveTier(
            nativeAvailable: LKGlassCapabilityProbe.isRuntimeNativeGlassSupported,
            samplingHealthy: samplingHealthy,
            forceFallback: forceTier2Fallback,
            reduceTransparency: UIAccessibility.isReduceTransparencyEnabled
        )

        cardView?.updateMaterialContrast(
            appearance: appearance,
            backdropLuminance: backdropLuminance,
            glassStyle: glassStyle,
            tier: glassTier
        )
    }

    @discardableResult
    public func receive(
        payload: DMNotificationPayload,
        context: DMNotificationContext,
        config: DMNotificationSettings
    ) -> DMNotificationDecision {
        let decision = DMNotificationPolicy.evaluate(
            context: context,
            incomingConversationID: payload.conversationID,
            config: config
        )
        guard case .allow = decision else {
            notifyStatus("Suppressed: \(decision)")
            return decision
        }

        let action = queue.enqueue(payload, now: CACurrentMediaTime())
        execute(action: action)
        return decision
    }

    /// Direct demo trigger bypassing host scene detection (for M1 standalone verification).
    public func enqueueDirectly(_ payload: DMNotificationPayload) {
        let stamped = DMNotificationPayload(
            id: payload.id,
            conversationID: payload.conversationID,
            senderName: payload.senderName,
            messagePreview: payload.messagePreview,
            timestampText: payload.timestampText,
            avatarSeed: payload.avatarSeed,
            receivedAt: CACurrentMediaTime()
        )
        let action = queue.enqueue(stamped, now: stamped.receivedAt)
        execute(action: action)
    }

    public func triggerManualDismiss(advanceQueue: Bool = false) {
        let action = queue.dismissActive(now: CACurrentMediaTime(), advanceQueue: advanceQueue)
        if action == .noop {
            // Even if mid-animation or idle, ensure clean visual teardown.
            collapseAndUnmountCard()
            notifyStatus("Dismissed")
        } else {
            execute(action: action)
        }
    }

    public func notifyFloatingChatDidClose(isSafeAllowlistScene: Bool) {
        let action = queue.resumeAfterFloatingChatExit(
            now: CACurrentMediaTime(),
            isSafeAllowlistScene: isSafeAllowlistScene
        )
        execute(action: action)
    }

    public func resetAll() {
        rebloomGeneration &+= 1
        animator.cancelAndReset()
        queue.reset()
        cardView?.removeFromSuperview()
        cardView = nil
        mountManager.detachAll()
        syncTickTimerLifecycle()
        notifyStatus("Reset")
    }

    // MARK: - Internal Action Execution

    private func execute(action: DMQueueAction) {
        switch action {
        case .noop:
            notifyStatus("Idle/Noop")

        case .enqueuedSilently(let count):
            notifyStatus("Queued (\(count) waiting)")

        case .presentNow(let payload):
            presentFluidPopIn(payload: payload)
            notifyStatus("Presenting \(payload.senderName)")

        case .collapseAndRebloomSameConversation(let payload):
            rebloomSameConversation(payload: payload)
            notifyStatus("Same-Conv Rebloom: \(payload.senderName)")

        case .transitionToNext(let nextPayload):
            rebloomSameConversation(payload: nextPayload)
            notifyStatus("FIFO Switch -> \(nextPayload.senderName)")

        case .scheduleResumeHead(let head, let delay):
            notifyStatus("Resuming \(head.senderName) in \(String(format: "%.2fs", delay))")

        case .dismissCurrent:
            collapseAndUnmountCard()
            notifyStatus("Auto/Manual Dismissed")
        }
        syncTickTimerLifecycle()
    }

    private func ensureCard(on mount: DMNotificationMount) -> LKDMNotificationCardView {
        if let existing = cardView {
            if existing.superview !== mount.containerView {
                existing.removeFromSuperview()
                mount.containerView.addSubview(existing)
            }
            return existing
        }
        let card = LKDMNotificationCardView(
            cornerRadius: CGFloat(queue.tuning.bannerCornerRadius),
            glassStyle: glassStyle,
            tier: glassTier
        )
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleCardTap))
        card.addGestureRecognizer(tap)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleCardPan(_:)))
        card.addGestureRecognizer(pan)
        mount.containerView.addSubview(card)
        self.cardView = card
        return card
    }

    private func presentFluidPopIn(payload: DMNotificationPayload) {
        rebloomGeneration &+= 1
        guard let hostWindow else { return }
        let mount = mountManager.attachActiveMount(to: hostWindow)
        let card = ensureCard(on: mount)
        card.configure(
            payload: payload,
            showMessagePreview: showMessagePreview,
            appearance: appearance,
            backdropLuminance: backdropLuminance,
            cornerRadius: CGFloat(queue.tuning.bannerCornerRadius),
            glassStyle: glassStyle,
            tier: glassTier
        )
        animator.animatePopIn(
            card: card,
            in: mount.containerView,
            safeAreaTop: mount.safeAreaTopInset,
            tuning: queue.tuning,
            tier: glassTier,
            reduceMotion: reduceMotionOverride
        )
    }

    private func rebloomSameConversation(payload: DMNotificationPayload) {
        rebloomGeneration &+= 1
        let gen = rebloomGeneration
        guard let hostWindow else { return }
        let mount = mountManager.attachActiveMount(to: hostWindow)
        let card = ensureCard(on: mount)

        animator.animateCollapse(
            card: card,
            in: mount.containerView,
            safeAreaTop: mount.safeAreaTopInset,
            tuning: queue.tuning,
            tier: glassTier,
            forRefresh: true,
            reduceMotion: reduceMotionOverride
        ) { [weak self, weak card] in
            guard let self, let card, self.rebloomGeneration == gen else { return }
            // ~55ms clean beat matching native iOS 27 collapse -> re-bloom cadence.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.055) { [weak self, weak card] in
                guard let self, let card, self.rebloomGeneration == gen, let hostWindow = self.hostWindow else { return }
                let activeMount = self.mountManager.attachActiveMount(to: hostWindow)
                card.configure(
                    payload: payload,
                    showMessagePreview: self.showMessagePreview,
                    appearance: self.appearance,
                    backdropLuminance: self.backdropLuminance,
                    cornerRadius: CGFloat(self.queue.tuning.bannerCornerRadius),
                    glassStyle: self.glassStyle,
                    tier: self.glassTier
                )
                var rebloomTuning = self.queue.tuning
                rebloomTuning.popInDuration = rebloomTuning.sameConversationRebloomDuration
                self.animator.animatePopIn(
                    card: card,
                    in: activeMount.containerView,
                    safeAreaTop: activeMount.safeAreaTopInset,
                    tuning: rebloomTuning,
                    tier: self.glassTier,
                    reduceMotion: self.reduceMotionOverride
                )
            }
        }
    }

    private func collapseAndUnmountCard() {
        rebloomGeneration &+= 1
        guard let card = cardView else {
            mountManager.detachAll()
            return
        }
        let mount = mountManager.activeMount
        animator.animateCollapse(
            card: card,
            in: mount.containerView,
            safeAreaTop: mount.safeAreaTopInset,
            tuning: queue.tuning,
            tier: glassTier,
            forRefresh: false,
            reduceMotion: reduceMotionOverride
        ) { [weak self] in
            guard let self else { return }
            if case .idle = self.queue.state {
                self.cardView?.removeFromSuperview()
                self.cardView = nil
                self.mountManager.detachAll()
            }
        }
    }

    // MARK: - Gestures

    @objc private func handleCardTap() {
        guard animator.isTapEligible(),
              let card = cardView,
              let payload = card.currentPayload else {
            return
        }
        rebloomGeneration &+= 1
        animator.cancelAndReset()
        queue.suspendForFloatingChat(conversationID: payload.conversationID)
        notifyStatus("SuspendedForChat (\(payload.senderName))")
        onTapBannerToExpand?(payload, card, mountManager.activeMount)
    }

    @objc private func handleCardPan(_ gesture: UIPanGestureRecognizer) {
        guard let card = cardView else { return }
        let translation = gesture.translation(in: card.superview)
        let velocity = gesture.velocity(in: card.superview)

        switch gesture.state {
        case .began:
            panStartFrame = card.frame
        case .changed:
            // Upward swipe tracks 1:1; slight downward drag rubber-bands gently.
            let dy: CGFloat = translation.y < 0 ? translation.y : translation.y * 0.22
            card.frame = panStartFrame.offsetBy(dx: 0, dy: dy)
        case .ended, .cancelled:
            if translation.y < -26.0 || velocity.y < -260.0 {
                let action = queue.dismissActive(now: CACurrentMediaTime(), advanceQueue: true)
                execute(action: action)
            } else {
                UIView.animate(
                    withDuration: 0.28,
                    delay: 0,
                    usingSpringWithDamping: 0.78,
                    initialSpringVelocity: 0.3,
                    options: [.allowUserInteraction, .beginFromCurrentState]
                ) {
                    card.frame = self.panStartFrame
                }
            }
        default:
            break
        }
    }

    // MARK: - Demand-Driven Tick Loop (0Hz when idle for zero battery/CPU drain)

    private func syncTickTimerLifecycle() {
        let needsTick: Bool
        switch queue.state {
        case .idle:
            needsTick = !queue.pendingQueue.isEmpty
        case .showing, .suspendedForChat, .pendingResume:
            needsTick = true
        }
        if needsTick {
            guard tickTimer == nil else { return }
            let timer = Timer(timeInterval: 0.10, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let action = self.queue.tick(now: CACurrentMediaTime())
                    if action != .noop {
                        self.execute(action: action)
                    } else {
                        self.syncTickTimerLifecycle()
                    }
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.tickTimer = timer
        } else {
            tickTimer?.invalidate()
            tickTimer = nil
        }
    }

    private func notifyStatus(_ detail: String) {
        onStateChanged?(queue.state, queue.pendingQueue.count, detail)
    }
}
#endif
