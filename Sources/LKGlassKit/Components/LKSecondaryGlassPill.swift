#if canImport(UIKit)
import UIKit
import LuminaCore

/// Secondary Liquid Glass capsule used for quoted replies, time separators, system tips, and M7 recall tags.
/// Replaces abrupt solid opaque gray bars with translucent layered Liquid Glass hierarchy.
@MainActor
public final class LKSecondaryGlassPill: UIView {
    private let glassSurface: LKGlassSurface
    private let stackView: UIStackView
    private let iconView: UIImageView
    private let label: UILabel

    public init(tier: LKGlassInteractionTier = LKGlassCapabilityProbe.currentTier()) {
        self.glassSurface = LKGlassSurface(
            shape: .rounded(CGFloat(LKDesignTokens.secondaryPillCornerRadius)),
            style: .clear,
            tier: tier,
            isInteractive: false
        )
        self.stackView = UIStackView()
        self.iconView = UIImageView()
        self.label = UILabel()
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

        stackView.axis = .horizontal
        stackView.alignment = .center
        stackView.spacing = 6
        stackView.translatesAutoresizingMaskIntoConstraints = false

        iconView.contentMode = .scaleAspectFit
        iconView.setContentHuggingPriority(.required, for: .horizontal)

        label.font = .systemFont(ofSize: 12.5, weight: .medium)
        label.numberOfLines = 2
        label.lineBreakMode = .byTruncatingTail

        stackView.addArrangedSubview(iconView)
        stackView.addArrangedSubview(label)
        glassSurface.contentView.addSubview(stackView)

        NSLayoutConstraint.activate([
            stackView.topAnchor.constraint(equalTo: glassSurface.contentView.topAnchor, constant: 6),
            stackView.leadingAnchor.constraint(equalTo: glassSurface.contentView.leadingAnchor, constant: 11),
            stackView.trailingAnchor.constraint(equalTo: glassSurface.contentView.trailingAnchor, constant: -11),
            stackView.bottomAnchor.constraint(equalTo: glassSurface.contentView.bottomAnchor, constant: -6),
        ])
    }

    public func configure(
        text: String,
        symbolName: String? = nil,
        appearance: ResolvedInterfaceStyle,
        backdropLuminance: Double,
        tier: LKGlassInteractionTier = LKGlassCapabilityProbe.currentTier()
    ) {
        let material = LKChatMaterialTokens.secondaryPillStyle(
            appearance: appearance,
            backdropLuminance: backdropLuminance,
            reduceTransparency: UIAccessibility.isReduceTransparencyEnabled
        )
        label.text = text
        label.textColor = material.textColor.uiColor

        if let symbolName {
            let symConfig = UIImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
            iconView.image = UIImage(systemName: symbolName, withConfiguration: symConfig)
            iconView.tintColor = material.iconColor.uiColor
            iconView.isHidden = false
        } else {
            iconView.image = nil
            iconView.isHidden = true
        }

        glassSurface.configure(
            shape: .rounded(CGFloat(LKDesignTokens.secondaryPillCornerRadius)),
            style: .clear,
            tier: tier,
            tintColor: material.glassTintColor.uiColor,
            updateTint: true,
            borderColor: material.borderColor.uiColor,
            updateBorder: true,
            borderWidth: CGFloat(material.borderWidth),
            shadowOpacity: 0.06
        )
    }
}
#endif
