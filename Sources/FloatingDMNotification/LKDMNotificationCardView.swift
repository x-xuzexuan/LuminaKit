#if canImport(UIKit)
import UIKit
import CoreImage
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
///
/// Architecture matching native iOS 27 notification banners:
/// - Card always stays laid out at its full final `bounds` (zero mid-animation Auto Layout text reflow).
/// - Two lightweight transparent motion containers (`yMotionContainer` -> `xScaleContainer`) wrap the single
///   `LKGlassSurface` so vertical spring (`T(0, dy) * S(1, sy)`) and horizontal unfurl spring (`S(sx, 1)`)
///   compose into unified GPU transform scaling glass + avatar + sender + preview + timestamp in lockstep.
/// - Public CoreImage `CIGaussianBlur` pre-rendered snapshot of `contentContainerView` delivers smooth
///   ~120ms optical defocus-to-sharp transitions on pop-in and collapse with zero private APIs and zero frame hitches.
@MainActor
public final class LKDMNotificationCardView: UIView {
    private static let blurCIContext = CIContext(options: [.useSoftwareRenderer: false])
    private static let blurPadding: CGFloat = 14.0

    public let yMotionContainer: UIView
    public let xScaleContainer: UIView
    public let glassSurface: LKGlassSurface
    public let contentContainerView: UIView
    public let blurredContentOverlayView: UIImageView
    public let avatarView: LKProceduralAvatarView
    public let textContainerView: UIView
    public let senderLabel: UILabel
    public let timestampLabel: UILabel
    public let previewLabel: UILabel

    public private(set) var currentPayload: DMNotificationPayload?
    private var cornerRadius: CGFloat
    private var glassStyle: LKGlassStyleVariant
    private var lastAppearance: ResolvedInterfaceStyle = .dark
    private var lastBackdropLuminance: Double = 0.25
    private var lastTier: LKGlassInteractionTier = LKGlassCapabilityProbe.currentTier()
    private var hasConfiguredContrast = false

    public init(
        cornerRadius: CGFloat = CGFloat(LKDesignTokens.bannerCornerRadius),
        glassStyle: LKGlassStyleVariant = .clear,
        tier: LKGlassInteractionTier = LKGlassCapabilityProbe.currentTier()
    ) {
        self.cornerRadius = cornerRadius
        self.glassStyle = glassStyle
        self.yMotionContainer = UIView()
        self.xScaleContainer = UIView()
        self.glassSurface = LKGlassSurface(
            shape: .rounded(cornerRadius),
            style: glassStyle,
            tier: tier,
            isInteractive: false
        )
        self.contentContainerView = UIView()
        self.blurredContentOverlayView = UIImageView()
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

        yMotionContainer.translatesAutoresizingMaskIntoConstraints = false
        yMotionContainer.backgroundColor = .clear
        yMotionContainer.clipsToBounds = false
        addSubview(yMotionContainer)

        xScaleContainer.translatesAutoresizingMaskIntoConstraints = false
        xScaleContainer.backgroundColor = .clear
        xScaleContainer.clipsToBounds = false
        yMotionContainer.addSubview(xScaleContainer)

        glassSurface.translatesAutoresizingMaskIntoConstraints = false
        xScaleContainer.addSubview(glassSurface)

        contentContainerView.translatesAutoresizingMaskIntoConstraints = false
        contentContainerView.backgroundColor = .clear
        contentContainerView.clipsToBounds = false
        glassSurface.contentView.addSubview(contentContainerView)

        blurredContentOverlayView.translatesAutoresizingMaskIntoConstraints = false
        blurredContentOverlayView.contentMode = .scaleToFill
        blurredContentOverlayView.isUserInteractionEnabled = false
        blurredContentOverlayView.alpha = 0.0
        glassSurface.contentView.addSubview(blurredContentOverlayView)

        let pad = Self.blurPadding
        NSLayoutConstraint.activate([
            yMotionContainer.topAnchor.constraint(equalTo: topAnchor),
            yMotionContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            yMotionContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            yMotionContainer.bottomAnchor.constraint(equalTo: bottomAnchor),

            xScaleContainer.topAnchor.constraint(equalTo: yMotionContainer.topAnchor),
            xScaleContainer.leadingAnchor.constraint(equalTo: yMotionContainer.leadingAnchor),
            xScaleContainer.trailingAnchor.constraint(equalTo: yMotionContainer.trailingAnchor),
            xScaleContainer.bottomAnchor.constraint(equalTo: yMotionContainer.bottomAnchor),

            glassSurface.topAnchor.constraint(equalTo: xScaleContainer.topAnchor),
            glassSurface.leadingAnchor.constraint(equalTo: xScaleContainer.leadingAnchor),
            glassSurface.trailingAnchor.constraint(equalTo: xScaleContainer.trailingAnchor),
            glassSurface.bottomAnchor.constraint(equalTo: xScaleContainer.bottomAnchor),

            contentContainerView.topAnchor.constraint(equalTo: glassSurface.contentView.topAnchor),
            contentContainerView.leadingAnchor.constraint(equalTo: glassSurface.contentView.leadingAnchor),
            contentContainerView.trailingAnchor.constraint(equalTo: glassSurface.contentView.trailingAnchor),
            contentContainerView.bottomAnchor.constraint(equalTo: glassSurface.contentView.bottomAnchor),

            blurredContentOverlayView.topAnchor.constraint(equalTo: contentContainerView.topAnchor, constant: -pad),
            blurredContentOverlayView.leadingAnchor.constraint(equalTo: contentContainerView.leadingAnchor, constant: -pad),
            blurredContentOverlayView.trailingAnchor.constraint(equalTo: contentContainerView.trailingAnchor, constant: pad),
            blurredContentOverlayView.bottomAnchor.constraint(equalTo: contentContainerView.bottomAnchor, constant: pad),
        ])

        avatarView.translatesAutoresizingMaskIntoConstraints = false
        contentContainerView.addSubview(avatarView)

        textContainerView.translatesAutoresizingMaskIntoConstraints = false
        textContainerView.backgroundColor = .clear
        contentContainerView.addSubview(textContainerView)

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
            avatarView.leadingAnchor.constraint(equalTo: contentContainerView.leadingAnchor, constant: 14),
            avatarView.centerYAnchor.constraint(equalTo: contentContainerView.centerYAnchor),
            avatarView.widthAnchor.constraint(equalToConstant: 46),
            avatarView.heightAnchor.constraint(equalToConstant: 46),

            textContainerView.leadingAnchor.constraint(equalTo: avatarView.trailingAnchor, constant: 12),
            textContainerView.trailingAnchor.constraint(equalTo: contentContainerView.trailingAnchor, constant: -16),
            textContainerView.centerYAnchor.constraint(equalTo: contentContainerView.centerYAnchor),
            textContainerView.topAnchor.constraint(greaterThanOrEqualTo: contentContainerView.topAnchor, constant: 8),
            textContainerView.bottomAnchor.constraint(lessThanOrEqualTo: contentContainerView.bottomAnchor, constant: -8),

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

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleGlobalGlassChanged),
            name: LKGlobalGlassThemeController.didChangeNotification,
            object: nil
        )
    }

    @objc private func handleGlobalGlassChanged() {
        guard hasConfiguredContrast else { return }
        updateMaterialContrast(
            appearance: lastAppearance,
            backdropLuminance: lastBackdropLuminance,
            glassStyle: glassStyle,
            tier: lastTier
        )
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
        blurredContentOverlayView.image = nil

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
        self.lastAppearance = appearance
        self.lastBackdropLuminance = backdropLuminance
        self.glassStyle = glassStyle
        self.lastTier = tier
        self.hasConfiguredContrast = true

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

        let optics = LKGlobalGlassThemeController.shared.resolvedOptics(
            isDark: !useDarkInk,
            reduceTransparency: UIAccessibility.isReduceTransparencyEnabled
        )
        let resolvedStyle: LKGlassStyleVariant = optics.useClearGlassStyle ? .clear : .regular

        if useDarkInk {
            senderLabel.textColor = UIColor(red: 0.067, green: 0.075, blue: 0.082, alpha: 1.0)
            previewLabel.textColor = UIColor(red: 0.11, green: 0.13, blue: 0.16, alpha: 0.94)
            timestampLabel.textColor = UIColor(red: 0.22, green: 0.25, blue: 0.30, alpha: 0.80)
            applyTextLegibilityShadow(enabled: false)

            let tint: UIColor?
            if tier == .nativeTier1 {
                let extraBrightFloor: Double = (clampedLum < 0.68 && optics.tintDensity > 0.03) ? 0.06 : 0.0
                let alpha = min(0.86, optics.tier1TintAlpha + extraBrightFloor)
                tint = alpha > 0.004 ? UIColor(white: 0.99, alpha: alpha) : nil
            } else {
                tint = UIColor(white: 0.98, alpha: max(0.32, optics.tier2TintAlpha))
            }

            glassSurface.configure(
                shape: .rounded(cornerRadius),
                style: resolvedStyle,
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

            let tint: UIColor?
            if tier == .nativeTier1 {
                tint = optics.tier1TintAlpha > 0.004 ? UIColor(white: 0.09, alpha: optics.tier1TintAlpha) : nil
            } else {
                tint = UIColor(white: 0.08, alpha: max(0.28, optics.tier2TintAlpha))
            }

            glassSurface.configure(
                shape: .rounded(cornerRadius),
                style: resolvedStyle,
                tier: tier,
                tintColor: tint,
                updateTint: true,
                borderColor: tier == .fallbackTier2 ? UIColor.white.withAlphaComponent(0.24) : nil,
                updateBorder: true,
                shadowOpacity: 0.22
            )
        }
    }

    /// Pre-renders a lightweight 2x Gaussian-blurred snapshot of `contentContainerView` (avatar + text only)
    /// using 100% public `CoreImage` (`CIGaussianBlur`) for zero-hitch 120Hz optical defocus pop-in/collapse.
    public func prepareBlurredContentSnapshot(radius: CGFloat = 9.0) {
        let contentBounds = contentContainerView.bounds
        guard contentBounds.width > 1.0, contentBounds.height > 1.0 else {
            blurredContentOverlayView.image = nil
            return
        }

        let prevAlpha = contentContainerView.alpha
        let prevOverlayHidden = blurredContentOverlayView.isHidden
        contentContainerView.alpha = 1.0
        blurredContentOverlayView.isHidden = true

        let pad = Self.blurPadding
        let paddedSize = CGSize(
            width: contentBounds.width + pad * 2.0,
            height: contentBounds.height + pad * 2.0
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2.0
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: paddedSize, format: format)
        let rawImage = renderer.image { ctx in
            ctx.cgContext.translateBy(x: pad, y: pad)
            contentContainerView.layer.render(in: ctx.cgContext)
        }

        contentContainerView.alpha = prevAlpha
        blurredContentOverlayView.isHidden = prevOverlayHidden

        guard let ciInput = CIImage(image: rawImage),
              let filter = CIFilter(name: "CIGaussianBlur") else {
            blurredContentOverlayView.image = nil
            return
        }
        filter.setValue(ciInput, forKey: kCIInputImageKey)
        filter.setValue(radius, forKey: kCIInputRadiusKey)

        guard let ciOutput = filter.outputImage,
              let cgBlurred = Self.blurCIContext.createCGImage(ciOutput, from: ciInput.extent) else {
            blurredContentOverlayView.image = nil
            return
        }
        blurredContentOverlayView.image = UIImage(cgImage: cgBlurred, scale: 2.0, orientation: .up)
    }

    /// Crossfades between crisp content (`defocus = 0`) and optical defocus snapshot (`defocus = 1`).
    /// Safe fallback: if snapshot is unavailable, keeps crisp content visible.
    public func setContentDefocusProgress(_ defocus: CGFloat) {
        let clamped = min(max(defocus, 0.0), 1.0)
        guard blurredContentOverlayView.image != nil else {
            contentContainerView.alpha = 1.0
            blurredContentOverlayView.alpha = 0.0
            return
        }
        contentContainerView.alpha = 1.0 - clamped
        blurredContentOverlayView.alpha = clamped * 0.94
    }

    /// Resets nested motion transforms cleanly before layout capture or shared-element chat expansion.
    public func resetMotionTransforms() {
        yMotionContainer.layer.removeAllAnimations()
        xScaleContainer.layer.removeAllAnimations()
        contentContainerView.layer.removeAllAnimations()
        blurredContentOverlayView.layer.removeAllAnimations()
        yMotionContainer.transform = .identity
        xScaleContainer.transform = .identity
        yMotionContainer.alpha = 1.0
        setContentDefocusProgress(0.0)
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
