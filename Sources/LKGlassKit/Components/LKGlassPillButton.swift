#if canImport(UIKit)
import UIKit
import LuminaCore

/// Capsule/Pill Liquid Glass button backed by `LKBaseGlassButton`.
/// Supports SF Symbol icon + concise label, selected prominent state, and zero audio.
@MainActor
public final class LKGlassPillButton: LKBaseGlassButton {
    private let fallbackStack = UIStackView()
    private let fallbackIconView = UIImageView()
    private let fallbackTitleLabel = UILabel()

    private var titleText: String
    private var symbolName: String?

    public init(
        title: String,
        symbolName: String? = nil,
        prominence: LKGlassButtonProminence = .regular,
        tier: LKGlassInteractionTier = LKGlassCapabilityProbe.currentTier(),
        tuning: MotionTuningParameters = .m1InitialDefaults
    ) {
        self.titleText = title
        self.symbolName = symbolName
        super.init(geometry: .pill, prominence: prominence, tier: tier, tuning: tuning)
        self.accessibilityLabel = title
        applyTierAndStyle()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    public func updateContent(
        title: String? = nil,
        symbolName: String? = nil,
        updateSymbol: Bool = false,
        prominence: LKGlassButtonProminence? = nil,
        foregroundTint: UIColor? = nil,
        updateTint: Bool = false
    ) {
        if let title {
            self.titleText = title
            self.accessibilityLabel = title
        }
        if updateSymbol { self.symbolName = symbolName }
        if let prominence { self.prominence = prominence }
        if updateTint { self.foregroundTint = foregroundTint }
        applyTierAndStyle()
    }

    public override func makeFallbackForegroundView(in container: UIView) -> UIView? {
        fallbackStack.axis = .horizontal
        fallbackStack.alignment = .center
        fallbackStack.spacing = 6
        fallbackStack.isUserInteractionEnabled = false
        fallbackStack.translatesAutoresizingMaskIntoConstraints = false
        fallbackIconView.contentMode = .scaleAspectFit
        fallbackTitleLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        fallbackTitleLabel.lineBreakMode = .byTruncatingTail
        fallbackStack.addArrangedSubview(fallbackIconView)
        fallbackStack.addArrangedSubview(fallbackTitleLabel)

        container.addSubview(fallbackStack)
        NSLayoutConstraint.activate([
            fallbackStack.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            fallbackStack.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            fallbackStack.leadingAnchor.constraint(greaterThanOrEqualTo: container.leadingAnchor, constant: 12),
            fallbackStack.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -12),
        ])
        return fallbackStack
    }

    public override func populateNativeConfiguration(_ config: inout UIButton.Configuration) {
        let symConfig = UIImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
        config.title = titleText
        config.image = symbolName.flatMap { UIImage(systemName: $0, withConfiguration: symConfig) }
        config.imagePadding = 6
        config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = .systemFont(ofSize: 14, weight: .semibold)
            return outgoing
        }
    }

    public override func applyFallbackContent(optics: LKResolvedGlassOptics) {
        _ = optics
        let symConfig = UIImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
        let image = symbolName.flatMap { UIImage(systemName: $0, withConfiguration: symConfig) }
        fallbackIconView.image = image
        fallbackIconView.isHidden = (image == nil)
        fallbackTitleLabel.text = titleText
        let tint = foregroundTint ?? .label
        fallbackIconView.tintColor = tint
        fallbackTitleLabel.textColor = tint
    }
}
#endif
