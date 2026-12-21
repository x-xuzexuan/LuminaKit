#if canImport(UIKit)
import UIKit
import LuminaCore
import LKGlassKit

/// Original procedural squircle avatar view (zero bundled images or third-party app icons).
@MainActor
public final class LKProceduralAvatarView: UIView {
    private let gradientLayer = CAGradientLayer()
    private let symbolView = UIImageView()
    private let badgeView = UIView()
    private let badgeIconView = UIImageView()

    public private(set) var seed: String = "default"
    public private(set) var accentColor: UIColor = .systemBlue

    public init(showSourceSubBadge: Bool = true) {
        super.init(frame: .zero)
        clipsToBounds = false

        gradientLayer.startPoint = CGPoint(x: 0.0, y: 0.0)
        gradientLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        gradientLayer.cornerCurve = .continuous
        gradientLayer.masksToBounds = true
        layer.addSublayer(gradientLayer)

        symbolView.translatesAutoresizingMaskIntoConstraints = false
        symbolView.contentMode = .scaleAspectFit
        symbolView.tintColor = .white
        addSubview(symbolView)
        NSLayoutConstraint.activate([
            symbolView.centerXAnchor.constraint(equalTo: centerXAnchor),
            symbolView.centerYAnchor.constraint(equalTo: centerYAnchor),
            symbolView.widthAnchor.constraint(equalTo: widthAnchor, multiplier: 0.54),
            symbolView.heightAnchor.constraint(equalTo: heightAnchor, multiplier: 0.54),
        ])

        badgeView.translatesAutoresizingMaskIntoConstraints = false
        badgeView.backgroundColor = UIColor(white: 0.08, alpha: 0.88)
        badgeView.layer.borderColor = UIColor.white.withAlphaComponent(0.7).cgColor
        badgeView.layer.borderWidth = 1.0
        badgeView.isHidden = !showSourceSubBadge
        addSubview(badgeView)

        badgeIconView.translatesAutoresizingMaskIntoConstraints = false
        badgeIconView.image = UIImage(
            systemName: "bubble.left.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 7.5, weight: .bold)
        )
        badgeIconView.tintColor = .white
        badgeIconView.contentMode = .scaleAspectFit
        badgeView.addSubview(badgeIconView)

        NSLayoutConstraint.activate([
            badgeView.widthAnchor.constraint(equalToConstant: 15),
            badgeView.heightAnchor.constraint(equalToConstant: 15),
            badgeView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: 2),
            badgeView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: 2),
            badgeIconView.centerXAnchor.constraint(equalTo: badgeView.centerXAnchor),
            badgeIconView.centerYAnchor.constraint(equalTo: badgeView.centerYAnchor),
        ])

        apply(seed: "default", displayName: "A")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    public func apply(seed: String, displayName: String) {
        self.seed = seed
        let palettes: [(UIColor, UIColor, String)] = [
            (UIColor(red: 0.24, green: 0.56, blue: 0.98, alpha: 1), UIColor(red: 0.45, green: 0.28, blue: 0.95, alpha: 1), "person.fill"),
            (UIColor(red: 0.95, green: 0.44, blue: 0.36, alpha: 1), UIColor(red: 0.96, green: 0.68, blue: 0.26, alpha: 1), "sparkles"),
            (UIColor(red: 0.16, green: 0.74, blue: 0.62, alpha: 1), UIColor(red: 0.18, green: 0.52, blue: 0.88, alpha: 1), "paperplane.fill"),
            (UIColor(red: 0.86, green: 0.36, blue: 0.76, alpha: 1), UIColor(red: 0.48, green: 0.32, blue: 0.92, alpha: 1), "star.fill"),
        ]
        let hash = abs(seed.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) })
        let chosen = palettes[hash % palettes.count]
        accentColor = chosen.0
        gradientLayer.colors = [chosen.0.cgColor, chosen.1.cgColor]
        symbolView.image = UIImage(
            systemName: chosen.2,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)
        )
        accessibilityLabel = displayName
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        let corner = min(bounds.width, bounds.height) * 0.27
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.frame = bounds
        gradientLayer.cornerRadius = corner
        CATransaction.commit()
        badgeView.layer.cornerRadius = 7.5
    }
}

/// Floating Liquid Glass DM notification card positioned directly below the Dynamic Island.
/// Uses pure native iOS 27 `UIGlassEffect(.clear)` by default (zero opaque white frost washout,
/// zero competing inner corner wireframe) so true liquid refraction shines directly through the card.
@MainActor
public final class LKDMNotificationCardView: UIView {
    public let glassSurface: LKGlassSurface
    public let avatarView: LKProceduralAvatarView
    public let textContainerView: UIView
    public let senderLabel: UILabel
    public let timestampLabel: UILabel
    public let previewLabel: UILabel

    public private(set) var currentPayload: DMNotificationPayload?
    private var cornerRadius: CGFloat
    private var glassStyle: LKGlassStyleVariant

    public init(
        cornerRadius: CGFloat = CGFloat(LKDesignTokens.bannerCornerRadius),
        glassStyle: LKGlassStyleVariant = .clear,
        tier: LKGlassInteractionTier = LKGlassCapabilityProbe.currentTier()
    ) {
        self.cornerRadius = cornerRadius
        self.glassStyle = glassStyle
        self.glassSurface = LKGlassSurface(
            shape: .rounded(cornerRadius),
            style: glassStyle,
            tier: tier,
            isInteractive: false
        )
        self.avatarView = LKProceduralAvatarView(showSourceSubBadge: true)
        self.textContainerView = UIView()
        self.senderLabel = UILabel()
        self.timestampLabel = UILabel()
        self.previewLabel = UILabel()
        super.init(frame: .zero)
        setupViews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func setupViews() {
        backgroundColor = .clear
        clipsToBounds = false

        glassSurface.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glassSurface)
        NSLayoutConstraint.activate([
            glassSurface.topAnchor.constraint(equalTo: topAnchor),
            glassSurface.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassSurface.trailingAnchor.constraint(equalTo: trailingAnchor),
            glassSurface.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        avatarView.translatesAutoresizingMaskIntoConstraints = false
        glassSurface.contentView.addSubview(avatarView)

        textContainerView.translatesAutoresizingMaskIntoConstraints = false
        textContainerView.backgroundColor = .clear
        glassSurface.contentView.addSubview(textContainerView)

        senderLabel.translatesAutoresizingMaskIntoConstraints = false
        senderLabel.font = .systemFont(ofSize: 15.5, weight: .semibold)
        senderLabel.numberOfLines = 1
        senderLabel.lineBreakMode = .byTruncatingTail
        senderLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        timestampLabel.translatesAutoresizingMaskIntoConstraints = false
        timestampLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        timestampLabel.numberOfLines = 1
        timestampLabel.setContentHuggingPriority(.required, for: .horizontal)
        timestampLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        previewLabel.translatesAutoresizingMaskIntoConstraints = false
        previewLabel.font = .systemFont(ofSize: 13.5, weight: .regular)
        previewLabel.numberOfLines = 2
        previewLabel.lineBreakMode = .byTruncatingTail

        textContainerView.addSubview(senderLabel)
        textContainerView.addSubview(timestampLabel)
        textContainerView.addSubview(previewLabel)

        NSLayoutConstraint.activate([
            avatarView.leadingAnchor.constraint(equalTo: glassSurface.contentView.leadingAnchor, constant: 14),
            avatarView.centerYAnchor.constraint(equalTo: glassSurface.contentView.centerYAnchor),
            avatarView.widthAnchor.constraint(equalToConstant: 46),
            avatarView.heightAnchor.constraint(equalToConstant: 46),

            textContainerView.leadingAnchor.constraint(equalTo: avatarView.trailingAnchor, constant: 12),
            textContainerView.trailingAnchor.constraint(equalTo: glassSurface.contentView.trailingAnchor, constant: -16),
            textContainerView.centerYAnchor.constraint(equalTo: glassSurface.contentView.centerYAnchor),
            textContainerView.topAnchor.constraint(greaterThanOrEqualTo: glassSurface.contentView.topAnchor, constant: 8),
            textContainerView.bottomAnchor.constraint(lessThanOrEqualTo: glassSurface.contentView.bottomAnchor, constant: -8),

            senderLabel.topAnchor.constraint(equalTo: textContainerView.topAnchor),
            senderLabel.leadingAnchor.constraint(equalTo: textContainerView.leadingAnchor),

            timestampLabel.centerYAnchor.constraint(equalTo: senderLabel.centerYAnchor),
            timestampLabel.leadingAnchor.constraint(greaterThanOrEqualTo: senderLabel.trailingAnchor, constant: 8),
            timestampLabel.trailingAnchor.constraint(equalTo: textContainerView.trailingAnchor),

            previewLabel.topAnchor.constraint(equalTo: senderLabel.bottomAnchor, constant: 2),
            previewLabel.leadingAnchor.constraint(equalTo: textContainerView.leadingAnchor),
            previewLabel.trailingAnchor.constraint(equalTo: textContainerView.trailingAnchor),
            previewLabel.bottomAnchor.constraint(equalTo: textContainerView.bottomAnchor),
        ])
    }

    public func configure(
        payload: DMNotificationPayload,
        showMessagePreview: Bool,
        appearance: ResolvedInterfaceStyle,
        backdropLuminance: Double,
        cornerRadius: CGFloat,
        glassStyle: LKGlassStyleVariant,
        tier: LKGlassInteractionTier
    ) {
        self.currentPayload = payload
        self.cornerRadius = cornerRadius
        self.glassStyle = glassStyle
        avatarView.apply(seed: payload.avatarSeed, displayName: payload.senderName)
        senderLabel.text = payload.senderName
        timestampLabel.text = payload.timestampText
        previewLabel.text = payload.displayedPreview(showMessagePreview: showMessagePreview)

        updateMaterialContrast(
            appearance: appearance,
            backdropLuminance: backdropLuminance,
            glassStyle: glassStyle,
            tier: tier
        )
    }

    public func updateMaterialContrast(
        appearance: ResolvedInterfaceStyle,
        backdropLuminance: Double,
        glassStyle: LKGlassStyleVariant,
        tier: LKGlassInteractionTier
    ) {
        self.glassStyle = glassStyle
        let clampedLum = min(max(backdropLuminance, 0.0), 1.0)
        // Determine ink polarity from actual backdrop luminance (and appearance when backdrop is neutral).
        let useDarkInk: Bool
        if clampedLum >= 0.56 {
            useDarkInk = true
        } else if clampedLum <= 0.34 {
            useDarkInk = false
        } else {
            useDarkInk = (appearance == .light)
        }

        if useDarkInk {
            senderLabel.textColor = UIColor(red: 0.067, green: 0.075, blue: 0.082, alpha: 1.0)
            previewLabel.textColor = UIColor(red: 0.11, green: 0.13, blue: 0.16, alpha: 0.94)
            timestampLabel.textColor = UIColor(red: 0.22, green: 0.25, blue: 0.30, alpha: 0.80)
            applyTextLegibilityShadow(enabled: false)

            // Keep Tier 1 pure crystal Liquid Glass (nil or ultra-subtle tint <= 0.10, NEVER 0.56 opaque frost).
            let tint: UIColor? = (tier == .nativeTier1)
                ? (clampedLum < 0.68 ? UIColor(white: 1.0, alpha: 0.10) : nil)
                : UIColor(white: 1.0, alpha: 0.42)

            glassSurface.configure(
                shape: .rounded(cornerRadius),
                style: glassStyle,
                tier: tier,
                tintColor: tint,
                updateTint: true,
                borderColor: tier == .fallbackTier2 ? UIColor.white.withAlphaComponent(0.65) : nil,
                updateBorder: true,
                shadowOpacity: 0.14
            )
        } else {
            senderLabel.textColor = UIColor.white
            previewLabel.textColor = UIColor.white.withAlphaComponent(0.94)
            timestampLabel.textColor = UIColor.white.withAlphaComponent(0.76)
            applyTextLegibilityShadow(enabled: true)

            // Pure clear/regular Liquid Glass with nil tint on dark scenes so colorful refraction stays rich!
            let tint: UIColor? = (tier == .nativeTier1)
                ? nil
                : UIColor(white: 0.08, alpha: 0.36)

            glassSurface.configure(
                shape: .rounded(cornerRadius),
                style: glassStyle,
                tier: tier,
                tintColor: tint,
                updateTint: true,
                borderColor: tier == .fallbackTier2 ? UIColor.white.withAlphaComponent(0.24) : nil,
                updateBorder: true,
                shadowOpacity: 0.22
            )
        }
    }

    private func applyTextLegibilityShadow(enabled: Bool) {
        let opacity: Float = enabled ? 0.30 : 0.0
        for lbl in [senderLabel, previewLabel, timestampLabel] {
            lbl.layer.shadowColor = UIColor.black.cgColor
            lbl.layer.shadowOffset = CGSize(width: 0, height: 0.8)
            lbl.layer.shadowRadius = 2.2
            lbl.layer.shadowOpacity = opacity
        }
    }

    /// Animation-safe corner radius update that NEVER recreates `UIGlassEffect`.
    public func updateAnimatedCornerRadius(_ radius: CGFloat) {
        self.cornerRadius = radius
        glassSurface.updateShapeOnly(.rounded(radius))
    }
}
#endif
