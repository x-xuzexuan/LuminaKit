#if canImport(UIKit)
import UIKit
import LuminaCore
import LKGlassKit
import FloatingDMNotification

/// Shared-element morph transition expanding a live notification banner into a floating Liquid Glass chat window
/// and reversing smoothly back into the banner -> Dynamic Island with guaranteed zero leftover veil.
/// Strictly zero audio.
@MainActor
public final class LKFloatingChatTransition: NSObject {
    public private(set) var isPresented: Bool = false

    private var backdropVeilView: UIVisualEffectView?
    private var dimTintView: UIView?
    private var panelContainerView: UIView?
    private var activeChatVC: MockFloatingChatViewController?
    private weak var activeMount: DMNotificationMount?
    private weak var sourceBannerView: LKDMNotificationCardView?
    private var sourceBannerFrame: CGRect = .zero
    private var settledPanelFrame: CGRect = .zero
    private var dismissCoordinator: FloatingChatDismissCoordinator?
    private var activeAnimator: UIViewPropertyAnimator?
    private var tuning: MotionTuningParameters = .m1InitialDefaults
    private var reduceMotion: Bool = false

    public var onDismissCompleted: (() -> Void)?

    public override init() {
        super.init()
    }

    public func presentFloatingChat(
        from banner: LKDMNotificationCardView,
        payload: DMNotificationPayload,
        on mount: DMNotificationMount,
        appearance: ResolvedInterfaceStyle,
        backdropLuminance: Double,
        tier: LKGlassInteractionTier,
        tuning: MotionTuningParameters,
        reduceMotion: Bool
    ) {
        guard !isPresented else { return }
        self.activeMount = mount
        self.sourceBannerView = banner
        banner.resetMotionTransforms()
        self.sourceBannerFrame = banner.frame
        self.tuning = tuning.clamped()
        self.reduceMotion = reduceMotion || UIAccessibility.isReduceMotionEnabled

        let container = mount.containerView
        let safeTop = max(mount.safeAreaTopInset, 44.0)
        let horizontalInset: CGFloat = 10.0
        let panelTop = safeTop + 26.0
        let panelBottomInset: CGFloat = 24.0
        let panelHeight = max(360.0, container.bounds.height - panelTop - panelBottomInset)
        self.settledPanelFrame = CGRect(
            x: horizontalInset,
            y: panelTop,
            width: container.bounds.width - horizontalInset * 2.0,
            height: panelHeight
        )

        // Progressive dim + gentle blur backdrop veil
        let veil = UIVisualEffectView(effect: nil)
        veil.frame = container.bounds
        veil.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        let dim = UIView(frame: veil.bounds)
        dim.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        dim.backgroundColor = UIColor.black.withAlphaComponent(0.0)
        veil.contentView.addSubview(dim)

        let tapVeil = UITapGestureRecognizer(target: self, action: #selector(handleBackdropTap))
        veil.addGestureRecognizer(tapVeil)
        container.addSubview(veil)
        self.backdropVeilView = veil
        self.dimTintView = dim

        // Floating glass chat controller hosted in morphing container
        let chatVC = MockFloatingChatViewController(
            peerName: payload.senderName,
            avatarSeed: payload.avatarSeed,
            latestIncomingPreview: payload.messagePreview,
            appearance: appearance,
            backdropLuminance: backdropLuminance,
            tier: tier
        )
        chatVC.onRequestClose = { [weak self] in
            self?.dismissToDynamicIsland()
        }

        let panelHost = UIView(frame: sourceBannerFrame)
        panelHost.backgroundColor = .clear
        panelHost.clipsToBounds = false
        chatVC.view.frame = panelHost.bounds
        chatVC.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        panelHost.addSubview(chatVC.view)
        panelHost.alpha = 0.01
        container.addSubview(panelHost)

        self.panelContainerView = panelHost
        self.activeChatVC = chatVC
        self.isPresented = true

        // Wire interactive pull-down dismiss coordinator on chat header
        let coordinator = FloatingChatDismissCoordinator(
            panelView: panelHost,
            settledFrame: settledPanelFrame,
            tuning: self.tuning,
            onProgressChanged: { [weak self] progress in
                guard let self else { return }
                let alpha = CGFloat(FloatingChatDismissCalculator.interpolatedVeilAlpha(progress: progress))
                self.dimTintView?.backgroundColor = UIColor.black.withAlphaComponent(0.32 * alpha)
                self.backdropVeilView?.alpha = alpha
            },
            onCommitDismiss: { [weak self] in
                self?.dismissToDynamicIsland()
            }
        )
        coordinator.attach(to: chatVC.headerDragView)
        self.dismissCoordinator = coordinator

        // Continuous shared-element expand morph: banner -> floating chat window
        let duration: TimeInterval = self.reduceMotion ? 0.22 : 0.42
        let timing: UITimingCurveProvider = self.reduceMotion
            ? UICubicTimingParameters(animationCurve: .easeOut)
            : UISpringTimingParameters(dampingRatio: 0.84, initialVelocity: CGVector(dx: 0.2, dy: 0.4))

        activeAnimator?.stopAnimation(true)
        let animator = UIViewPropertyAnimator(duration: duration, timingParameters: timing)
        animator.addAnimations {
            veil.effect = UIBlurEffect(style: appearance == .light ? .systemUltraThinMaterialLight : .systemUltraThinMaterialDark)
            dim.backgroundColor = UIColor.black.withAlphaComponent(0.32)
            banner.frame = self.settledPanelFrame
            banner.alpha = 0.0
            panelHost.frame = self.settledPanelFrame
            panelHost.alpha = 1.0
            panelHost.layoutIfNeeded()
        }
        animator.addCompletion { _ in
            banner.isHidden = true
            banner.frame = self.sourceBannerFrame
        }
        activeAnimator = animator
        animator.startAnimation()
    }

    public func updateEnvironment(
        appearance: ResolvedInterfaceStyle,
        backdropLuminance: Double,
        tier: LKGlassInteractionTier
    ) {
        activeChatVC?.applyEnvironment(
            appearance: appearance,
            backdropLuminance: backdropLuminance,
            tier: tier
        )
    }

    public func dismissToDynamicIsland() {
        guard isPresented else { return }
        isPresented = false
        activeChatVC?.view.endEditing(true)
        activeAnimator?.stopAnimation(true)

        guard let panelHost = panelContainerView else {
            teardownCompletely()
            return
        }

        let safeTop = max(activeMount?.safeAreaTopInset ?? 44.0, 44.0)
        let islandCenterY = max(safeTop - 22.0, 26.0)
        let collapseOffsetY = -max(24.0, (sourceBannerFrame.midY - islandCenterY) * 0.86)

        let phase1Duration: TimeInterval = reduceMotion ? 0.14 : 0.22
        let phase2Duration: TimeInterval = reduceMotion ? 0.10 : 0.14

        // Phase 1: Morph floating chat panel back to top notification banner shape + clear backdrop veil.
        let toBanner = UIViewPropertyAnimator(duration: phase1Duration, dampingRatio: 0.88) {
            panelHost.transform = .identity
            panelHost.frame = self.sourceBannerFrame
            panelHost.alpha = 0.88
            self.dimTintView?.backgroundColor = UIColor.black.withAlphaComponent(0.0)
            self.backdropVeilView?.effect = nil
            self.backdropVeilView?.alpha = 0.0
        }
        toBanner.addCompletion { [weak self] _ in
            guard let self else { return }
            // Phase 2: Unified transform suck-in straight into centered Dynamic Island (zero text reflow).
            let toIsland = UIViewPropertyAnimator(duration: phase2Duration, curve: .easeIn) {
                panelHost.transform = CGAffineTransform(translationX: 0, y: collapseOffsetY)
                    .scaledBy(x: 0.44, y: 0.34)
                panelHost.alpha = 0.0
            }
            toIsland.addCompletion { [weak self] _ in
                self?.teardownCompletely()
            }
            self.activeAnimator = toIsland
            toIsland.startAnimation()
        }
        activeAnimator = toBanner
        toBanner.startAnimation()
    }

    public func forceTeardownImmediately() {
        isPresented = false
        activeAnimator?.stopAnimation(true)
        activeAnimator = nil
        teardownCompletely()
    }

    private func teardownCompletely() {
        activeChatVC?.view.endEditing(true)
        dismissCoordinator?.detach()
        dismissCoordinator = nil

        panelContainerView?.isUserInteractionEnabled = false
        panelContainerView?.removeFromSuperview()
        panelContainerView = nil
        activeChatVC = nil

        backdropVeilView?.isUserInteractionEnabled = false
        backdropVeilView?.removeFromSuperview()
        backdropVeilView = nil
        dimTintView = nil

        sourceBannerView?.isHidden = true
        sourceBannerView?.removeFromSuperview()
        sourceBannerView = nil

        activeMount?.detachAndCleanup()
        activeMount = nil

        onDismissCompleted?()
    }

    @objc private func handleBackdropTap() {
        dismissToDynamicIsland()
    }
}
#endif
