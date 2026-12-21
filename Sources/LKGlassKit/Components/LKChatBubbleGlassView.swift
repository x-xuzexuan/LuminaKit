#if canImport(UIKit)
import UIKit
import LuminaCore

/// Liquid Glass chat bubble strictly implementing unified Light/Dark polarity:
/// - Light Mode: BOTH incoming & outgoing render #111315 near-black ink over milky-white Liquid Glass.
/// - Dark Mode: BOTH incoming & outgoing render #F5F7FA crisp white ink over smoked dark Liquid Glass.
@MainActor
public final class LKChatBubbleGlassView: UIView {
    private let glassSurface: LKGlassSurface
    public let messageLabel: UILabel
    private var lastDirection: LKMessageDirection = .incoming
    private var lastAppearance: ResolvedInterfaceStyle = .light
    private var lastBackdropLuminance: Double = 0.5
    private var lastTier: LKGlassInteractionTier = LKGlassCapabilityProbe.currentTier()
    private var hasConfigured = false

    public init(tier: LKGlassInteractionTier = LKGlassCapabilityProbe.currentTier()) {
        self.glassSurface = LKGlassSurface(
            shape: .rounded(CGFloat(LKDesignTokens.chatBubbleCornerRadius)),
            style: .regular,
            tier: tier,
            isInteractive: false
        )
        self.messageLabel = UILabel()
        super.init(frame: .zero)
        setupViews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func setupViews() {
        backgroundColor = .clear
        glassSurface.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glassSurface)
        NSLayoutConstraint.activate([
            glassSurface.topAnchor.constraint(equalTo: topAnchor),
            glassSurface.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassSurface.trailingAnchor.constraint(equalTo: trailingAnchor),
            glassSurface.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        messageLabel.translatesAutoresizingMaskIntoConstraints = false
        messageLabel.numberOfLines = 0
        messageLabel.lineBreakMode = .byWordWrapping
        messageLabel.font = .systemFont(ofSize: 15.5, weight: .regular)
        glassSurface.contentView.addSubview(messageLabel)

        NSLayoutConstraint.activate([
            messageLabel.topAnchor.constraint(equalTo: glassSurface.contentView.topAnchor, constant: 10),
            messageLabel.leadingAnchor.constraint(equalTo: glassSurface.contentView.leadingAnchor, constant: 14),
            messageLabel.trailingAnchor.constraint(equalTo: glassSurface.contentView.trailingAnchor, constant: -14),
            messageLabel.bottomAnchor.constraint(equalTo: glassSurface.contentView.bottomAnchor, constant: -10),
        ])

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleGlobalGlassChanged),
            name: LKGlobalGlassThemeController.didChangeNotification,
            object: nil
        )
    }

    @objc private func handleGlobalGlassChanged() {
        guard hasConfigured else { return }
        applyMaterial()
    }

    public func configure(
        text: String,
        direction: LKMessageDirection,
        appearance: ResolvedInterfaceStyle,
        backdropLuminance: Double,
        tier: LKGlassInteractionTier = LKGlassCapabilityProbe.currentTier()
    ) {
        self.lastDirection = direction
        self.lastAppearance = appearance
        self.lastBackdropLuminance = backdropLuminance
        self.lastTier = tier
        self.hasConfigured = true
        messageLabel.text = text
        applyMaterial()
    }

    private func applyMaterial() {
        let material = LKChatMaterialTokens.bubbleStyle(
            appearance: lastAppearance,
            direction: lastDirection,
            backdropLuminance: lastBackdropLuminance,
            reduceTransparency: UIAccessibility.isReduceTransparencyEnabled,
            globalTransparency: LKGlobalGlassThemeController.shared.transparency
        )
        messageLabel.textColor = material.textColor.uiColor
        glassSurface.configure(
            shape: .rounded(CGFloat(LKDesignTokens.chatBubbleCornerRadius)),
            style: material.useClearGlassStyle ? .clear : .regular,
            tier: lastTier,
            tintColor: material.glassTintColor.uiColor,
            updateTint: true,
            borderColor: material.borderColor.uiColor,
            updateBorder: true,
            borderWidth: CGFloat(material.borderWidth),
            shadowOpacity: Float(material.shadowOpacity)
        )
    }
}
#endif
