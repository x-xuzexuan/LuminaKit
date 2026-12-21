#if canImport(UIKit)
import UIKit
import LuminaCore
import LKGlassKit

public enum LKDMNotificationAnimPhase: Equatable, Sendable {
    case hidden
    case poppingIn(progress: Double)
    case settled
    case collapsingForRefresh
    case dismissing
}

/// Interruptible Render-Server 120Hz decoupled dual-spring animator modeled after iOS 27's native
/// Dynamic Island notification physics:
/// 1. Fixed Full-Size Layout + Unified GPU Transform: card bounds never change during animation
///    (0 Auto Layout passes, 0 text reflow; Liquid Glass + avatar + sender + preview + timestamp
///    scale and bounce together as one solid liquid unit).
/// 2. Decoupled Anisotropic Dual Springs (`UIView.animate(springDuration:bounce:)`):
///    - Vertical (`yMotionContainer`: `translationY` + `scaleY`): fast & bouncy drop out of the
///      centered Dynamic Island with ~1.08x vertical stretch & ~9–10pt downward overshoot peaking
///      around ~180–220ms before rebounding up.
///    - Horizontal (`xScaleContainer`: `scaleX`): smoother lateral unfurl from ~0.48x to gentle
///      ~1.03x overshoot (~440ms) and crisp settle (~650ms).
/// 3. Optical Defocus Blur: 100% public CoreImage `CIGaussianBlur` content snapshot crossfades
///    into sharp focus over ~130ms on pop-in and defocuses back during the ~120ms upward suck-in.
/// Strictly zero audio and 100% public iOS 27 APIs.
@MainActor
public final class LKDMNotificationMorphAnimator: NSObject {
    public private(set) var phase: LKDMNotificationAnimPhase = .hidden

    private weak var cardView: LKDMNotificationCardView?
    private var animGeneration: UInt64 = 0
    private var tuning: MotionTuningParameters = .m1InitialDefaults
    private var reduceMotion: Bool = false

    public override init() {
        super.init()
    }

    public func isTapEligible() -> Bool {
        switch phase {
        case .settled:
            return true
        case .poppingIn(let progress):
            return progress >= 0.65
        case .hidden, .collapsingForRefresh, .dismissing:
            return false
        }
    }

    public func targetBannerFrame(in container: UIView, safeAreaTop: CGFloat, tuning: MotionTuningParameters) -> CGRect {
        let clamped = tuning.clamped()
        let width = max(240, container.bounds.width - CGFloat(clamped.bannerHorizontalInset * 2.0))
        let height = CGFloat(min(max(76.0, clamped.bannerMinHeight), clamped.bannerMaxHeight))
        let y = max(safeAreaTop, 44.0) + CGFloat(clamped.bannerTopGapBelowSafeArea)
        return CGRect(x: CGFloat(clamped.bannerHorizontalInset), y: y, width: width, height: height)
    }

    /// Exact horizontal center inside the Dynamic Island pill so notifications sprout symmetrically.
    public func dynamicIslandCenter(in container: UIView, safeAreaTop: CGFloat) -> CGPoint {
        let x = container.bounds.width * 0.50
        let y = max(safeAreaTop - 22.0, 26.0)
        return CGPoint(x: x, y: y)
    }

    public func animatePopIn(
        card: LKDMNotificationCardView,
        in container: UIView,
        safeAreaTop: CGFloat,
        tuning: MotionTuningParameters,
        tier: LKGlassInteractionTier,
        reduceMotion: Bool,
        completion: (() -> Void)? = nil
    ) {
        _ = tier
        animGeneration &+= 1
        let gen = animGeneration
        self.cardView = card
        self.tuning = tuning.clamped()
        self.reduceMotion = reduceMotion || UIAccessibility.isReduceMotionEnabled

        let finalFrame = targetBannerFrame(in: container, safeAreaTop: safeAreaTop, tuning: self.tuning)
        let islandCenter = dynamicIslandCenter(in: container, safeAreaTop: safeAreaTop)

        if card.superview !== container {
            card.removeFromSuperview()
            container.addSubview(card)
        }

        // Lay out at exact final full bounds ONCE before applying transform -> zero text reflow!
        UIView.performWithoutAnimation {
            card.isHidden = false
            card.alpha = 1.0
            card.transform = .identity
            card.resetMotionTransforms()
            card.frame = finalFrame
            card.updateAnimatedCornerRadius(CGFloat(self.tuning.bannerCornerRadius))
            card.layoutIfNeeded()
        }

        if self.reduceMotion {
            UIView.performWithoutAnimation {
                card.yMotionContainer.transform = CGAffineTransform(translationX: 0, y: -10.0)
                card.yMotionContainer.alpha = 0.0
                card.setContentDefocusProgress(0.0)
            }
            phase = .poppingIn(progress: 0.0)
            UIView.animate(
                withDuration: 0.22,
                delay: 0,
                options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]
            ) {
                card.yMotionContainer.transform = .identity
                card.yMotionContainer.alpha = 1.0
            } completion: { [weak self] _ in
                guard let self, self.animGeneration == gen else { return }
                self.phase = .settled
                completion?()
            }
            return
        }

        // Prepare lightweight CoreImage Gaussian blur snapshot of avatar + text (100% public API).
        card.prepareBlurredContentSnapshot(radius: 9.0)

        let deltaToIsland = max(28.0, finalFrame.midY - islandCenter.y)
        let initialOffsetY = -(deltaToIsland * 0.82)
        let initialScaleY: CGFloat = 0.42
        let initialScaleX: CGFloat = 0.48

        UIView.performWithoutAnimation {
            card.yMotionContainer.transform = CGAffineTransform(translationX: 0, y: initialOffsetY)
                .scaledBy(x: 1.0, y: initialScaleY)
            card.xScaleContainer.transform = CGAffineTransform(scaleX: initialScaleX, y: 1.0)
            card.yMotionContainer.alpha = 0.0
            card.setContentDefocusProgress(1.0)
        }

        let yDuration = self.tuning.verticalPopInDuration
        let yBounce = CGFloat(self.tuning.verticalPopInBounce)
        let xDuration = self.tuning.horizontalPopInDuration
        let xBounce = CGFloat(self.tuning.horizontalPopInBounce)

        phase = .poppingIn(progress: 0.0)

        // Allow quick tap-to-expand once banner reaches readable scale (~200ms).
        let tapUnlockDelay = min(0.20, yDuration * 0.42)
        DispatchQueue.main.asyncAfter(deadline: .now() + tapUnlockDelay) { [weak self] in
            guard let self, self.animGeneration == gen else { return }
            if case .poppingIn = self.phase {
                self.phase = .poppingIn(progress: 0.75)
            }
        }

        // 1. Vertical Spring (fast drop out of Dynamic Island + elastic height/Y overshoot & rebound).
        UIView.animate(
            springDuration: yDuration,
            bounce: yBounce,
            initialSpringVelocity: 0.45,
            delay: 0.0,
            options: [.beginFromCurrentState, .allowUserInteraction]
        ) {
            card.yMotionContainer.transform = .identity
        }

        // 2. Horizontal Spring (smooth symmetrical unfurl + gentle late width overshoot & settle).
        UIView.animate(
            springDuration: xDuration,
            bounce: xBounce,
            initialSpringVelocity: 0.0,
            delay: 0.0,
            options: [.beginFromCurrentState, .allowUserInteraction]
        ) {
            card.xScaleContainer.transform = .identity
        } completion: { [weak self] _ in
            guard let self, self.animGeneration == gen else { return }
            self.phase = .settled
            completion?()
        }

        // 3. Fast optical emergence: glass alpha + content focus-pull from Gaussian blur to razor sharp (~130ms).
        UIView.animate(
            withDuration: min(0.14, yDuration * 0.28),
            delay: 0.0,
            options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]
        ) {
            card.yMotionContainer.alpha = 1.0
            card.setContentDefocusProgress(0.0)
        }
    }

    public func animateCollapse(
        card: LKDMNotificationCardView,
        in container: UIView,
        safeAreaTop: CGFloat,
        tuning: MotionTuningParameters,
        tier: LKGlassInteractionTier,
        forRefresh: Bool,
        reduceMotion: Bool,
        completion: (() -> Void)? = nil
    ) {
        _ = tier
        animGeneration &+= 1
        let gen = animGeneration
        self.cardView = card
        self.tuning = tuning.clamped()
        self.reduceMotion = reduceMotion || UIAccessibility.isReduceMotionEnabled

        phase = forRefresh ? .collapsingForRefresh : .dismissing

        let duration = forRefresh
            ? self.tuning.sameConversationCollapseDuration
            : self.tuning.dismissDuration

        if self.reduceMotion {
            UIView.animate(
                withDuration: max(0.10, duration),
                delay: 0,
                options: [.curveEaseIn, .beginFromCurrentState]
            ) {
                card.yMotionContainer.alpha = 0.0
                card.yMotionContainer.transform = CGAffineTransform(translationX: 0, y: -8.0)
            } completion: { [weak self] _ in
                guard let self, self.animGeneration == gen else { return }
                if !forRefresh {
                    card.isHidden = true
                    card.resetMotionTransforms()
                    self.phase = .hidden
                }
                completion?()
            }
            return
        }

        if card.blurredContentOverlayView.image == nil {
            card.prepareBlurredContentSnapshot(radius: 9.0)
        }

        let islandCenter = dynamicIslandCenter(in: container, safeAreaTop: safeAreaTop)
        let deltaToIsland = max(24.0, card.frame.midY - islandCenter.y)
        let collapseOffsetY = -(deltaToIsland * 0.86)

        // Rapid unified shrink + optical defocus straight up into the centered Dynamic Island (~120–140ms).
        UIView.animate(
            withDuration: duration,
            delay: 0.0,
            options: [.curveEaseIn, .beginFromCurrentState]
        ) {
            card.yMotionContainer.transform = CGAffineTransform(translationX: 0, y: collapseOffsetY)
                .scaledBy(x: 1.0, y: 0.34)
            card.xScaleContainer.transform = CGAffineTransform(scaleX: 0.44, y: 1.0)
            card.yMotionContainer.alpha = 0.0
        } completion: { [weak self] _ in
            guard let self, self.animGeneration == gen else { return }
            if !forRefresh {
                card.isHidden = true
                card.resetMotionTransforms()
                self.phase = .hidden
            }
            completion?()
        }

        UIView.animate(
            withDuration: max(0.06, duration * 0.72),
            delay: 0.0,
            options: [.curveEaseIn, .beginFromCurrentState]
        ) {
            card.setContentDefocusProgress(1.0)
        }
    }

    public func cancelAndReset() {
        animGeneration &+= 1
        cardView?.resetMotionTransforms()
        cardView?.transform = .identity
        cardView?.alpha = 1.0
        phase = .hidden
    }
}
#endif
