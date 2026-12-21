#if canImport(UIKit)
import UIKit
import LuminaCore

public enum LKGlassShape: Equatable, Sendable {
    case capsule
    case rounded(CGFloat)
}

public enum LKGlassStyleVariant: Equatable, Sendable {
    case regular
    case clear
}

/// Unified Liquid Glass surface backed by verified iOS 26/27 `UIGlassEffect` (Tier 1)
/// with clean material fallback (Tier 2).
/// - Tier 1 NEVER draws competing custom CAShapeLayer wireframes or duplicate shadowPaths over Apple's optical rim.
/// - Caches applied effect signature so frame/corner animations NEVER re-instantiate `UIGlassEffect` per frame.
/// - Preserves Tier 1 under Reduce Transparency by boosting tint opacity rather than downgrading tiers.
@MainActor
public final class LKGlassSurface: UIView {
    public let visualEffectView: UIVisualEffectView
    private let fallbackTintView: UIView
    private let rimBorderLayer: CAShapeLayer

    private var shape: LKGlassShape
    private var styleVariant: LKGlassStyleVariant
    private var tier: LKGlassInteractionTier
    private var isInteractiveGlass: Bool
    private var customTintColor: UIColor?
    private var customBorderColor: UIColor?
    private var customBorderWidth: CGFloat
    private var fallbackShadowOpacity: Float = 0.14
    private var appliedEffectKey: String?
    /// When `true` (default) and no explicit custom tint overrides it, automatically tracks
    /// `LKGlobalGlassThemeController.shared` (style `.clear`/`.regular` + adaptive tint alpha) live across the app.
    public var followsGlobalGlassMaterial: Bool = true {
        didSet {
            applyAppearance()
        }
    }

    public var contentView: UIView {
        visualEffectView.contentView
    }

    public init(
        shape: LKGlassShape = .capsule,
        style: LKGlassStyleVariant = .clear,
        tier: LKGlassInteractionTier = LKGlassCapabilityProbe.currentTier(),
        isInteractive: Bool = false,
        tintColor: UIColor? = nil,
        borderColor: UIColor? = nil,
        borderWidth: CGFloat = CGFloat(LKDesignTokens.hairlineBorderWidth)
    ) {
        self.shape = shape
        self.styleVariant = style
        self.tier = tier
        self.isInteractiveGlass = isInteractive
        self.customTintColor = tintColor
        self.customBorderColor = borderColor
        self.customBorderWidth = borderWidth
        self.visualEffectView = UIVisualEffectView(effect: nil)
        self.fallbackTintView = UIView()
        self.rimBorderLayer = CAShapeLayer()
        super.init(frame: .zero)
        commonInit()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func commonInit() {
        backgroundColor = .clear
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowRadius = 10.0
        layer.shadowOffset = CGSize(width: 0, height: 4)

        visualEffectView.translatesAutoresizingMaskIntoConstraints = false
        visualEffectView.clipsToBounds = true
        addSubview(visualEffectView)
        NSLayoutConstraint.activate([
            visualEffectView.topAnchor.constraint(equalTo: topAnchor),
            visualEffectView.leadingAnchor.constraint(equalTo: leadingAnchor),
            visualEffectView.trailingAnchor.constraint(equalTo: trailingAnchor),
            visualEffectView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        fallbackTintView.translatesAutoresizingMaskIntoConstraints = false
        fallbackTintView.isUserInteractionEnabled = false
        visualEffectView.contentView.addSubview(fallbackTintView)
        NSLayoutConstraint.activate([
            fallbackTintView.topAnchor.constraint(equalTo: visualEffectView.contentView.topAnchor),
            fallbackTintView.leadingAnchor.constraint(equalTo: visualEffectView.contentView.leadingAnchor),
            fallbackTintView.trailingAnchor.constraint(equalTo: visualEffectView.contentView.trailingAnchor),
            fallbackTintView.bottomAnchor.constraint(equalTo: visualEffectView.contentView.bottomAnchor),
        ])

        rimBorderLayer.fillColor = UIColor.clear.cgColor
        layer.addSublayer(rimBorderLayer)

        if #available(iOS 17.0, *) {
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: LKGlassSurface, _) in
                self.applyAppearance()
                self.setNeedsLayout()
            }
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleGlobalGlassChanged),
            name: LKGlobalGlassThemeController.didChangeNotification,
            object: nil
        )

        applyAppearance()
    }

    @objc private func handleGlobalGlassChanged() {
        guard followsGlobalGlassMaterial else { return }
        applyAppearance()
    }

    /// Fast animation-safe corner shape update that NEVER recreates `UIGlassEffect` (0 GPU pipeline stalls).
    public func updateShapeOnly(_ newShape: LKGlassShape) {
        guard shape != newShape else { return }
        shape = newShape
        applyCornerGeometry()
    }

    public func configure(
        shape: LKGlassShape? = nil,
        style: LKGlassStyleVariant? = nil,
        tier: LKGlassInteractionTier? = nil,
        isInteractive: Bool? = nil,
        tintColor: UIColor? = nil,
        updateTint: Bool = false,
        borderColor: UIColor? = nil,
        updateBorder: Bool = false,
        borderWidth: CGFloat? = nil,
        shadowOpacity: Float? = nil
    ) {
        if let shape { self.shape = shape }
        if let style { self.styleVariant = style }
        if let tier { self.tier = tier }
        if let isInteractive { self.isInteractiveGlass = isInteractive }
        if updateTint { self.customTintColor = tintColor }
        if updateBorder { self.customBorderColor = borderColor }
        if let borderWidth { self.customBorderWidth = borderWidth }
        if let shadowOpacity { self.fallbackShadowOpacity = shadowOpacity }
        applyAppearance()
        setNeedsLayout()
    }

    public var resolvedCornerRadius: CGFloat {
        let maxHalf = min(bounds.width, bounds.height) * 0.5
        switch shape {
        case .capsule:
            return maxHalf
        case .rounded(let radius):
            return min(radius, maxHalf > 0 ? maxHalf : radius)
        }
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        applyCornerGeometry()
    }

    private func applyCornerGeometry() {
        let radius = resolvedCornerRadius

        if #available(iOS 26.0, *), tier == .nativeTier1 {
            switch shape {
            case .capsule:
                visualEffectView.cornerConfiguration = .capsule()
            case .rounded(let fixedRadius):
                visualEffectView.cornerConfiguration = .capsule(maximumRadius: fixedRadius)
            }
            // Native UIGlassEffect renders its own optical refractive rim & shadow; never overlay a second wireframe.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            rimBorderLayer.isHidden = true
            rimBorderLayer.path = nil
            layer.shadowOpacity = 0.0
            layer.shadowPath = nil
            CATransaction.commit()
        } else {
            visualEffectView.layer.cornerRadius = radius
            visualEffectView.layer.cornerCurve = .continuous

            let inset = max(customBorderWidth * 0.5, 0.25)
            let pathRect = bounds.insetBy(dx: inset, dy: inset)
            let path = UIBezierPath(roundedRect: pathRect, cornerRadius: max(0, radius - inset))
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            rimBorderLayer.isHidden = false
            rimBorderLayer.frame = bounds
            rimBorderLayer.path = path.cgPath
            rimBorderLayer.lineWidth = customBorderWidth
            rimBorderLayer.strokeColor = (customBorderColor ?? defaultRimColor).cgColor
            layer.shadowOpacity = fallbackShadowOpacity
            layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: radius).cgPath
            CATransaction.commit()
        }
    }

    private var defaultRimColor: UIColor {
        traitCollection.userInterfaceStyle == .dark
            ? UIColor.white.withAlphaComponent(0.22)
            : UIColor.white.withAlphaComponent(0.68)
    }

    private func colorSignature(_ color: UIColor?) -> String {
        guard let color else { return "nil" }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        if color.getRed(&r, green: &g, blue: &b, alpha: &a) {
            return String(format: "%.3f,%.3f,%.3f,%.3f", r, g, b, a)
        }
        return "\(color.hashValue)"
    }

    private func applyAppearance() {
        let reduceTransparency = UIAccessibility.isReduceTransparencyEnabled
        let isDark = traitCollection.userInterfaceStyle == .dark
        let globalCtrl = LKGlobalGlassThemeController.shared
        let globalPercent = followsGlobalGlassMaterial ? globalCtrl.transparencyPercent : -1
        let optics = globalCtrl.resolvedOptics(isDark: isDark, reduceTransparency: reduceTransparency)

        let effectiveStyleVariant: LKGlassStyleVariant
        if followsGlobalGlassMaterial && customTintColor == nil {
            effectiveStyleVariant = optics.useClearGlassStyle ? .clear : .regular
        } else {
            effectiveStyleVariant = styleVariant
        }

        let effectKey = "\(tier.rawValue)|\(effectiveStyleVariant)|\(isInteractiveGlass)|\(reduceTransparency)|\(isDark)|\(globalPercent)|\(colorSignature(customTintColor))"
        guard effectKey != appliedEffectKey else { return }
        appliedEffectKey = effectKey

        if #available(iOS 26.0, *), tier == .nativeTier1 {
            let effectStyle: UIGlassEffect.Style = (effectiveStyleVariant == .clear) ? .clear : .regular
            let glassEffect = UIGlassEffect(style: effectStyle)
            glassEffect.isInteractive = isInteractiveGlass

            if let tint = customTintColor {
                glassEffect.tintColor = reduceTransparency
                    ? tint.withAlphaComponent(min(1.0, tint.cgColor.alpha + 0.28))
                    : tint
            } else if followsGlobalGlassMaterial {
                glassEffect.tintColor = globalCtrl.resolvedAdaptiveTintColor(
                    isDark: isDark,
                    reduceTransparency: reduceTransparency
                )
            } else if reduceTransparency {
                glassEffect.tintColor = isDark
                    ? UIColor(white: 0.14, alpha: 0.82)
                    : UIColor(white: 0.96, alpha: 0.86)
            } else {
                glassEffect.tintColor = nil
            }

            visualEffectView.effect = glassEffect
            fallbackTintView.backgroundColor = .clear
            rimBorderLayer.isHidden = true
            layer.shadowOpacity = 0.0
            layer.shadowPath = nil
        } else {
            let blurStyle: UIBlurEffect.Style = isDark ? .systemUltraThinMaterialDark : .systemUltraThinMaterialLight
            visualEffectView.effect = UIBlurEffect(style: blurStyle)

            if let tint = customTintColor {
                fallbackTintView.backgroundColor = reduceTransparency
                    ? tint.withAlphaComponent(min(1.0, tint.cgColor.alpha + 0.25))
                    : tint
            } else if followsGlobalGlassMaterial {
                fallbackTintView.backgroundColor = isDark
                    ? UIColor(white: 0.10, alpha: optics.tier2TintAlpha)
                    : UIColor(white: 0.97, alpha: optics.tier2TintAlpha)
            } else {
                let defaultAlpha: CGFloat = reduceTransparency ? 0.84 : (effectiveStyleVariant == .clear ? 0.14 : 0.26)
                fallbackTintView.backgroundColor = isDark
                    ? UIColor(white: 0.12, alpha: defaultAlpha)
                    : UIColor(white: 0.97, alpha: defaultAlpha)
            }
            rimBorderLayer.isHidden = false
            layer.shadowOpacity = fallbackShadowOpacity
        }
    }
}

/// Wraps verified iOS 26/27 `UIGlassContainerEffect` so adjacent Liquid Glass views merge seamlessly.
@MainActor
public final class LKGlassContainerView: UIView {
    private let effectView: UIVisualEffectView

    public var contentView: UIView {
        effectView.contentView
    }

    public init(spacing: CGFloat = 12.0, tier: LKGlassInteractionTier = LKGlassCapabilityProbe.currentTier()) {
        if #available(iOS 26.0, *), tier == .nativeTier1 {
            let containerEffect = UIGlassContainerEffect()
            containerEffect.spacing = spacing
            self.effectView = UIVisualEffectView(effect: containerEffect)
        } else {
            self.effectView = UIVisualEffectView(effect: nil)
        }
        super.init(frame: .zero)
        backgroundColor = .clear
        effectView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(effectView)
        NSLayoutConstraint.activate([
            effectView.topAnchor.constraint(equalTo: topAnchor),
            effectView.leadingAnchor.constraint(equalTo: leadingAnchor),
            effectView.trailingAnchor.constraint(equalTo: trailingAnchor),
            effectView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }
}
#endif
