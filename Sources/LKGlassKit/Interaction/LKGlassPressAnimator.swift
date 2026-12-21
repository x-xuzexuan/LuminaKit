#if canImport(UIKit)
import UIKit
import LuminaCore

public enum LKGlassControlGeometry: Sendable {
    case circle
    case pill
}

/// Tier 2 custom Liquid Glass press feedback animator (ONLY executed when Tier 1 native glass is unavailable/forced off).
/// Approximates Apple Liquid Glass press physics: outward swell (NEVER 0.95x shrink), milky optical brightening,
/// outer luminous halo, transient foreground softness, and interruptible spring rebound. Strictly zero audio.
@MainActor
public final class LKGlassPressAnimator {
    private weak var targetView: UIView?
    private weak var foregroundView: UIView?
    private let glowOverlayLayer: CAGradientLayer
    private let geometry: LKGlassControlGeometry
    private var activeAnimator: UIViewPropertyAnimator?
    private var tuning: MotionTuningParameters

    public init(
        targetView: UIView,
        foregroundView: UIView?,
        geometry: LKGlassControlGeometry,
        tuning: MotionTuningParameters = .m1InitialDefaults
    ) {
        self.targetView = targetView
        self.foregroundView = foregroundView
        self.geometry = geometry
        self.tuning = tuning.clamped()

        // Single reusable milky luminous overlay layer — prevents ghost stacking under rapid taps.
        let glow = CAGradientLayer()
        glow.colors = [
            UIColor.white.withAlphaComponent(0.72).cgColor,
            UIColor.white.withAlphaComponent(0.36).cgColor,
            UIColor.white.withAlphaComponent(0.18).cgColor,
        ]
        glow.startPoint = CGPoint(x: 0.5, y: 0.0)
        glow.endPoint = CGPoint(x: 0.5, y: 1.0)
        glow.opacity = 0.0
        glow.masksToBounds = true
        self.glowOverlayLayer = glow

        targetView.layer.addSublayer(glow)
    }

    public func updateTuning(_ newTuning: MotionTuningParameters) {
        tuning = newTuning.clamped()
    }

    public func layoutGlowLayer(bounds: CGRect, cornerRadius: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glowOverlayLayer.frame = bounds
        glowOverlayLayer.cornerRadius = cornerRadius
        glowOverlayLayer.cornerCurve = .continuous
        CATransaction.commit()
    }

    public func apply(_ command: LKGlassPressEffectCommand) {
        guard command.useTier2Animator, let target = targetView else { return }

        switch command.visualEffect {
        case .none:
            return
        case .swell:
            animateSwell(on: target)
        case .reboundCancel, .reboundCommit:
            animateRebound(on: target)
        }
    }

    public func resetImmediately() {
        activeAnimator?.stopAnimation(true)
        activeAnimator = nil
        targetView?.transform = .identity
        foregroundView?.alpha = 1.0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glowOverlayLayer.opacity = 0.0
        targetView?.layer.shadowOpacity = 0.14
        targetView?.layer.shadowRadius = 8.0
        CATransaction.commit()
    }

    private func animateSwell(on target: UIView) {
        activeAnimator?.stopAnimation(true)

        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        let targetScale: CGFloat
        if reduceMotion {
            targetScale = 1.05
        } else {
            switch geometry {
            case .circle:
                targetScale = CGFloat(tuning.pressSwellScaleCircle)
            case .pill:
                targetScale = CGFloat(tuning.pressSwellScalePill)
            }
        }

        let duration = reduceMotion ? 0.09 : tuning.pressDownDuration
        let timing = UISpringTimingParameters(dampingRatio: 0.78, initialVelocity: CGVector(dx: 0.5, dy: 0.5))
        let animator = UIViewPropertyAnimator(duration: duration, timingParameters: timing)

        animator.addAnimations { [weak self, weak target] in
            guard let self, let target else { return }
            target.transform = CGAffineTransform(scaleX: targetScale, y: targetScale)
            // Transient optical softening while thick glass swells.
            self.foregroundView?.alpha = 0.70
        }

        CATransaction.begin()
        CATransaction.setAnimationDuration(duration)
        glowOverlayLayer.opacity = 0.88
        target.layer.shadowColor = UIColor.white.cgColor
        target.layer.shadowOpacity = 0.42
        target.layer.shadowRadius = 16.0
        target.layer.shadowOffset = .zero
        CATransaction.commit()

        activeAnimator = animator
        animator.startAnimation()
    }

    private func animateRebound(on target: UIView) {
        activeAnimator?.stopAnimation(true)

        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        let duration = reduceMotion ? 0.12 : tuning.pressReleaseDuration
        let damping = reduceMotion ? 0.96 : CGFloat(tuning.pressReleaseDamping)
        let timing = UISpringTimingParameters(dampingRatio: damping, initialVelocity: .zero)
        let animator = UIViewPropertyAnimator(duration: duration, timingParameters: timing)

        // Foreground snaps crisp rapidly on release.
        UIView.animate(withDuration: 0.09, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) { [weak self] in
            self?.foregroundView?.alpha = 1.0
        }

        animator.addAnimations { [weak target] in
            target?.transform = .identity
        }

        CATransaction.begin()
        CATransaction.setAnimationDuration(duration)
        glowOverlayLayer.opacity = 0.0
        target.layer.shadowColor = UIColor.black.cgColor
        target.layer.shadowOpacity = 0.14
        target.layer.shadowRadius = 8.0
        target.layer.shadowOffset = CGSize(width: 0, height: 3)
        CATransaction.commit()

        activeAnimator = animator
        animator.startAnimation()
    }
}
#endif
