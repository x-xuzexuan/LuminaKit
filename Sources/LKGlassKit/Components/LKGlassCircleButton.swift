#if canImport(UIKit)
import UIKit
import LuminaCore

/// Circular Liquid Glass icon button backed by `LKBaseGlassButton`.
/// Uses SF Symbols exclusively. Strictly zero audio.
@MainActor
public final class LKGlassCircleButton: LKBaseGlassButton {
    private let fallbackIconView = UIImageView()

    private var symbolName: String
    private var pointSize: CGFloat
    private var symbolWeight: UIImage.SymbolWeight

    public init(
        symbolName: String,
        pointSize: CGFloat = 17.0,
        weight: UIImage.SymbolWeight = .semibold,
        prominence: LKGlassButtonProminence = .regular,
        tier: LKGlassInteractionTier = LKGlassCapabilityProbe.currentTier(),
        tuning: MotionTuningParameters = .m1InitialDefaults,
        accessibilityLabel: String? = nil
    ) {
        self.symbolName = symbolName
        self.pointSize = pointSize
        self.symbolWeight = weight
        super.init(geometry: .circle, prominence: prominence, tier: tier, tuning: tuning)
        self.accessibilityLabel = accessibilityLabel ?? symbolName
        applyTierAndStyle()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    public func updateAppearance(
        symbolName: String? = nil,
        prominence: LKGlassButtonProminence? = nil,
        foregroundTint: UIColor? = nil,
        updateTint: Bool = false
    ) {
        if let symbolName { self.symbolName = symbolName }
        if let prominence { self.prominence = prominence }
        if updateTint { self.foregroundTint = foregroundTint }
        applyTierAndStyle()
    }

    public override func makeFallbackForegroundView(in container: UIView) -> UIView? {
        fallbackIconView.translatesAutoresizingMaskIntoConstraints = false
        fallbackIconView.contentMode = .scaleAspectFit
        fallbackIconView.isUserInteractionEnabled = false
        container.addSubview(fallbackIconView)
        NSLayoutConstraint.activate([
            fallbackIconView.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            fallbackIconView.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])
        return fallbackIconView
    }

    public override func populateNativeConfiguration(_ config: inout UIButton.Configuration) {
        let symConfig = UIImage.SymbolConfiguration(pointSize: pointSize, weight: symbolWeight)
        config.image = UIImage(systemName: symbolName, withConfiguration: symConfig)
        config.contentInsets = .zero
    }

    public override func applyFallbackContent(optics: LKResolvedGlassOptics) {
        _ = optics
        let symConfig = UIImage.SymbolConfiguration(pointSize: pointSize, weight: symbolWeight)
        fallbackIconView.image = UIImage(systemName: symbolName, withConfiguration: symConfig)
        fallbackIconView.tintColor = foregroundTint ?? .label
    }
}
#endif
