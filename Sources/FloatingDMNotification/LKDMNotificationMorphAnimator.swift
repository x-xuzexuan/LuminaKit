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

/// Interruptible 3-state Liquid Glass morph animator for the floating DM notification banner:
/// 1. Fluid Pop-In: tiny glowing squircle orb emerges below Dynamic Island, glides along a curved arc down-left
///    while scaling to full avatar size as the glass droplet expands bidirectionally (left + right + down).
/// 2. Same-Conversation Refresh: rapid reverse collapse (~0.15s) -> coalesce swap -> full re-bloom (~0.54s).
/// 3. Auto / Swipe-Up Dismiss: faster reverse collapse (~0.20s) back into Dynamic Island with zero leftover layers.
/// Strictly zero audio.
@MainActor
public final class LKDMNotificationMorphAnimator: NSObject {
    public private(set) var phase: LKDMNotificationAnimPhase = .hidden
    private nonisolated(unsafe) var displayLink: CADisplayLink?
    private var animStartTime: CFTimeInterval = 0
    private var animDuration: CFTimeInterval = 0.55
    private var animKind: ActiveAnimKind = .none
    private var onAnimationFinished: (() -> Void)?

    private weak var containerView: UIView?
    private weak var cardView: LKDMNotificationCardView?
    private var flyingOrbView: LKProceduralAvatarView?
    private var tier: LKGlassInteractionTier = .nativeTier1
    private var tuning: MotionTuningParameters = .m1InitialDefaults
    private var reduceMotion: Bool = false

    // Captured geometry for current fluid trajectory
    private var sproutOrigin: CGPoint = .zero
    private var finalCardFrame: CGRect = .zero
    private var startCardFrame: CGRect = .zero
    private var finalAvatarCenter: CGPoint = .zero
    private var startOrbCenter: CGPoint = .zero
    private var startOrbSize: CGFloat = 16.0

    private enum ActiveAnimKind {
        case none
        case popIn
        case collapse(forRefresh: Bool)
    }

    public override init() {
        super.init()
    }

    deinit {
        displayLink?.invalidate()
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
        let width = max(240, container.bounds.width - CGFloat(tuning.bannerHorizontalInset * 2.0))
        let height = CGFloat(min(max(76.0, tuning.bannerMinHeight), tuning.bannerMaxHeight))
        let y = max(safeAreaTop, 44.0) + CGFloat(tuning.bannerTopGapBelowSafeArea)
        return CGRect(x: CGFloat(tuning.bannerHorizontalInset), y: y, width: width, height: height)
    }

    public func dynamicIslandSproutOrigin(in container: UIView, safeAreaTop: CGFloat) -> CGPoint {
        // Below Dynamic Island, slightly left of center as observed in the notification reference video.
        let x = container.bounds.width * 0.34
        let y = max(safeAreaTop - 6.0, 38.0)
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
        stopCurrentLoop()
        self.containerView = container
        self.cardView = card
        self.tuning = tuning.clamped()
        self.tier = tier
        self.reduceMotion = reduceMotion || UIAccessibility.isReduceMotionEnabled
        self.onAnimationFinished = completion

        finalCardFrame = targetBannerFrame(in: container, safeAreaTop: safeAreaTop, tuning: self.tuning)
        sproutOrigin = dynamicIslandSproutOrigin(in: container, safeAreaTop: safeAreaTop)
        finalAvatarCenter = CGPoint(x: finalCardFrame.minX + 14.0 + 23.0, y: finalCardFrame.midY)

        if card.superview !== container {
            card.removeFromSuperview()
            container.addSubview(card)
        }
        card.isHidden = false
        card.transform = .identity

        if self.reduceMotion {
            card.frame = finalCardFrame.offsetBy(dx: 0, dy: -8)
            card.alpha = 0.0
            card.avatarView.alpha = 1.0
            card.textContainerView.alpha = 1.0
            card.updateCornerRadius(CGFloat(self.tuning.bannerCornerRadius), tier: tier)
            phase = .poppingIn(progress: 0.0)
            UIView.animate(
                withDuration: 0.22,
                delay: 0,
                options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]
            ) {
                card.frame = self.finalCardFrame
                card.alpha = 1.0
            } completion: { [weak self] finished in
                guard let self, finished else { return }
                self.phase = .settled
                completion?()
            }
            return
        }

        // Initial small glass droplet centered around P0.
        startCardFrame = CGRect(
            x: sproutOrigin.x - 20.0,
            y: sproutOrigin.y - 16.0,
            width: 40.0,
            height: 32.0
        )
        card.frame = startCardFrame
        card.alpha = 0.0
        card.avatarView.alpha = 0.0 // Hidden while flying orb travels along arc, then handoff at settle.
        card.textContainerView.alpha = 0.0
        card.textContainerView.transform = CGAffineTransform(translationX: -10, y: 0).scaledBy(x: 0.94, y: 0.96)
        card.updateCornerRadius(16.0, tier: tier)

        // Sprouting glowing squircle orb at P0.
        let orb = ensureFlyingOrb(in: container, matching: card)
        startOrbCenter = sproutOrigin
        startOrbSize = 14.0
        orb.bounds = CGRect(x: 0, y: 0, width: startOrbSize, height: startOrbSize)
        orb.center = startOrbCenter
        orb.alpha = 0.25
        orb.layer.shadowColor = orb.accentColor.cgColor
        orb.layer.shadowOpacity = 0.72
        orb.layer.shadowRadius = 10.0
        orb.layer.shadowOffset = .zero

        animKind = .popIn
        animDuration = self.tuning.popInDuration
        animStartTime = CACurrentMediaTime()
        phase = .poppingIn(progress: 0.0)
        startDisplayLink()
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
        stopCurrentLoop()
        self.containerView = container
        self.cardView = card
        self.tuning = tuning.clamped()
        self.tier = tier
        self.reduceMotion = reduceMotion || UIAccessibility.isReduceMotionEnabled
        self.onAnimationFinished = completion

        sproutOrigin = dynamicIslandSproutOrigin(in: container, safeAreaTop: safeAreaTop)
        startCardFrame = card.frame
        finalCardFrame = CGRect(
            x: sproutOrigin.x - 16.0,
            y: sproutOrigin.y - 14.0,
            width: 32.0,
            height: 28.0
        )
        startOrbCenter = CGPoint(x: startCardFrame.minX + 14.0 + 23.0, y: startCardFrame.midY)
        finalAvatarCenter = sproutOrigin
        startOrbSize = 46.0

        phase = forRefresh ? .collapsingForRefresh : .dismissing

        if self.reduceMotion {
            removeFlyingOrb()
            UIView.animate(
                withDuration: forRefresh ? 0.12 : 0.16,
                delay: 0,
                options: [.curveEaseIn, .beginFromCurrentState]
            ) {
                card.alpha = 0.0
                card.frame = self.startCardFrame.offsetBy(dx: 0, dy: -6)
            } completion: { [weak self] _ in
                guard let self else { return }
                if !forRefresh {
                    self.phase = .hidden
                    card.isHidden = true
                }
                completion?()
            }
            return
        }

        let orb = ensureFlyingOrb(in: container, matching: card)
        orb.bounds = CGRect(x: 0, y: 0, width: 46, height: 46)
        orb.center = startOrbCenter
        orb.alpha = 1.0
        card.avatarView.alpha = 0.0

        animKind = .collapse(forRefresh: forRefresh)
        animDuration = forRefresh
            ? self.tuning.sameConversationCollapseDuration
            : self.tuning.dismissDuration
        animStartTime = CACurrentMediaTime()
        startDisplayLink()
    }

    public func cancelAndReset() {
        stopCurrentLoop()
        removeFlyingOrb()
        cardView?.avatarView.alpha = 1.0
        cardView?.textContainerView.alpha = 1.0
        cardView?.textContainerView.transform = .identity
        cardView?.transform = .identity
        phase = .hidden
    }

    // MARK: - DisplayLink Frame Stepping (60/120Hz ProMotion Fluid Interpolation)

    private func startDisplayLink() {
        let link = CADisplayLink(target: self, selector: #selector(handleFrame(_:)))
        if #available(iOS 15.0, *) {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        }
        link.add(to: .main, forMode: .common)
        self.displayLink = link
    }

    private func stopCurrentLoop() {
        displayLink?.invalidate()
        displayLink = nil
        animKind = .none
    }

    private func ensureFlyingOrb(in container: UIView, matching card: LKDMNotificationCardView) -> LKProceduralAvatarView {
        if let existing = flyingOrbView {
            existing.apply(seed: card.avatarView.seed, displayName: card.senderLabel.text ?? "")
            if existing.superview !== container {
                container.addSubview(existing)
            }
            container.bringSubviewToFront(existing)
            return existing
        }
        let orb = LKProceduralAvatarView(showSourceSubBadge: true)
        orb.isUserInteractionEnabled = false
        orb.apply(seed: card.avatarView.seed, displayName: card.senderLabel.text ?? "")
        container.addSubview(orb)
        self.flyingOrbView = orb
        return orb
    }

    private func removeFlyingOrb() {
        flyingOrbView?.removeFromSuperview()
        flyingOrbView = nil
    }

    @objc private func handleFrame(_ link: CADisplayLink) {
        guard let card = cardView else {
            stopCurrentLoop()
            return
        }

        let elapsed = max(0, CACurrentMediaTime() - animStartTime)
        let rawT = min(1.0, elapsed / max(0.01, animDuration))

        switch animKind {
        case .none:
            stopCurrentLoop()

        case .popIn:
            stepPopIn(rawT: rawT, card: card)

        case .collapse(let forRefresh):
            stepCollapse(rawT: rawT, card: card, forRefresh: forRefresh)
        }
    }

    private func stepPopIn(rawT: Double, card: LKDMNotificationCardView) {
        // Lightly damped analytic spring curve: rapid expansion in first ~0.25s, micro-overshoot <= 1.5%, crisp settle.
        let springU = Self.fluidSpringProgress(t: rawT)
        let clampedU = min(max(springU, 0.0), 1.015)
        let monotoneU = Self.easeOutQuint(t: rawT)

        // Bidirectional glass expansion from P0 droplet -> full near-edge-to-edge banner.
        let currentFrame = Self.lerpRect(from: startCardFrame, to: finalCardFrame, t: clampedU)
        card.frame = currentFrame
        card.alpha = CGFloat(min(1.0, rawT / 0.16))

        let radius = Self.lerp(16.0, tuning.bannerCornerRadius, min(1.0, monotoneU))
        card.updateCornerRadius(CGFloat(radius), tier: tier)

        // Text fades & sharpens progressively once glass opens past ~20%.
        let textT = min(max((rawT - 0.18) / 0.58, 0.0), 1.0)
        let textEase = Self.easeOutCubic(t: textT)
        card.textContainerView.alpha = CGFloat(textEase)
        let dx = CGFloat((1.0 - textEase) * -8.0)
        let sx = CGFloat(0.95 + 0.05 * textEase)
        card.textContainerView.transform = CGAffineTransform(translationX: dx, y: 0).scaledBy(x: sx, y: 1.0)

        // Quadratic Bézier arc for sprouting avatar orb: P0 -> curved control point -> final avatar slot.
        if let orb = flyingOrbView {
            let control = CGPoint(
                x: min(startOrbCenter.x, finalAvatarCenter.x) - 24.0,
                y: (startOrbCenter.y + finalAvatarCenter.y) * 0.5 + 16.0
            )
            let arcT = min(1.0, monotoneU)
            let pos = Self.quadraticBezier(p0: startOrbCenter, p1: control, p2: finalAvatarCenter, t: arcT)
            let size = CGFloat(Self.lerp(Double(startOrbSize), tuning.avatarFinalSize, clampedU))
            orb.bounds = CGRect(x: 0, y: 0, width: max(10, size), height: max(10, size))
            orb.center = pos
            orb.alpha = CGFloat(min(1.0, 0.25 + 0.75 * (rawT / 0.28)))
            // Soft glow dissipates as orb stabilizes inside the glass card.
            orb.layer.shadowOpacity = Float(max(0.0, 0.72 * (1.0 - textEase)))
            orb.layer.shadowRadius = CGFloat(max(0.0, 10.0 * (1.0 - textEase)))
        }

        phase = .poppingIn(progress: rawT)

        if rawT >= 1.0 {
            stopCurrentLoop()
            card.frame = finalCardFrame
            card.alpha = 1.0
            card.avatarView.alpha = 1.0
            card.textContainerView.alpha = 1.0
            card.textContainerView.transform = .identity
            card.updateCornerRadius(CGFloat(tuning.bannerCornerRadius), tier: tier)
            removeFlyingOrb()
            phase = .settled
            let callback = onAnimationFinished
            onAnimationFinished = nil
            callback?()
        }
    }

    private func stepCollapse(rawT: Double, card: LKDMNotificationCardView, forRefresh: Bool) {
        let ease = Self.easeInCubic(t: rawT)
        let currentFrame = Self.lerpRect(from: startCardFrame, to: finalCardFrame, t: ease)
        card.frame = currentFrame

        // Text vanishes quickly in the first half of collapse.
        let textAlpha = max(0.0, 1.0 - (rawT / 0.45))
        card.textContainerView.alpha = CGFloat(textAlpha)

        // Card shrinks and fades out as it reaches Dynamic Island P0.
        let cardAlpha = max(0.0, 1.0 - max(0.0, (rawT - 0.55) / 0.45))
        card.alpha = CGFloat(cardAlpha)
        let radius = Self.lerp(tuning.bannerCornerRadius, 14.0, ease)
        card.updateCornerRadius(CGFloat(radius), tier: tier)

        if let orb = flyingOrbView {
            let control = CGPoint(
                x: min(startOrbCenter.x, finalAvatarCenter.x) - 18.0,
                y: (startOrbCenter.y + finalAvatarCenter.y) * 0.5 + 10.0
            )
            let pos = Self.quadraticBezier(p0: startOrbCenter, p1: control, p2: finalAvatarCenter, t: ease)
            let size = CGFloat(Self.lerp(Double(startOrbSize), 12.0, ease))
            orb.bounds = CGRect(x: 0, y: 0, width: max(8, size), height: max(8, size))
            orb.center = pos
            orb.alpha = CGFloat(max(0.0, 1.0 - max(0.0, (rawT - 0.60) / 0.40)))
            orb.layer.shadowOpacity = Float(0.55 * ease * (1.0 - rawT))
        }

        if rawT >= 1.0 {
            stopCurrentLoop()
            removeFlyingOrb()
            card.alpha = 0.0
            card.avatarView.alpha = 1.0
            card.textContainerView.alpha = 1.0
            if !forRefresh {
                card.isHidden = true
                phase = .hidden
            }
            let callback = onAnimationFinished
            onAnimationFinished = nil
            callback?()
        }
    }

    // MARK: - Math Helpers

    private static func fluidSpringProgress(t: Double) -> Double {
        if t <= 0 { return 0 }
        if t >= 1 { return 1 }
        // Fast initial acceleration + tiny <=1.4% settle overshoot (damping ~0.82).
        let decay = exp(-6.2 * t)
        let wave = cos(6.8 * t) + 0.35 * sin(6.8 * t)
        let raw = 1.0 - decay * wave
        return min(max(raw, 0.0), 1.015)
    }

    private static func easeOutQuint(t: Double) -> Double {
        1.0 - pow(1.0 - t, 5.0)
    }

    private static func easeOutCubic(t: Double) -> Double {
        1.0 - pow(1.0 - t, 3.0)
    }

    private static func easeInCubic(t: Double) -> Double {
        t * t * t
    }

    private static func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double {
        a + (b - a) * t
    }

    private static func lerpRect(from a: CGRect, to b: CGRect, t: Double) -> CGRect {
        CGRect(
            x: CGFloat(lerp(Double(a.origin.x), Double(b.origin.x), t)),
            y: CGFloat(lerp(Double(a.origin.y), Double(b.origin.y), t)),
            width: CGFloat(max(1.0, lerp(Double(a.size.width), Double(b.size.width), t))),
            height: CGFloat(max(1.0, lerp(Double(a.size.height), Double(b.size.height), t)))
        )
    }

    private static func quadraticBezier(p0: CGPoint, p1: CGPoint, p2: CGPoint, t: Double) -> CGPoint {
        let oneMinusT = 1.0 - t
        let x = oneMinusT * oneMinusT * Double(p0.x) + 2.0 * oneMinusT * t * Double(p1.x) + t * t * Double(p2.x)
        let y = oneMinusT * oneMinusT * Double(p0.y) + 2.0 * oneMinusT * t * Double(p1.y) + t * t * Double(p2.y)
        return CGPoint(x: x, y: y)
    }
}
#endif
