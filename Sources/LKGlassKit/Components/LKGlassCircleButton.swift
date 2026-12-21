#if canImport(UIKit)
import UIKit
import LuminaCore

public enum LKGlassButtonProminence: Sendable {
    case regular
    case clear
    case prominent
}

/// Circular Liquid Glass button obeying strict Tier 1 Native XOR Tier 2 Fallback press feedback.
/// - Tier 1: Uses verified iOS 26/27 `UIButton.Configuration.glass()` / `.clearGlass()` / `.prominentGlass()`
///   with ZERO custom scale/glow overlay (prevents double animation).
/// - Tier 2: Uses `LKGlassSurface` + `LKGlassPressStateMachine` + `LKGlassPressAnimator` outward swell (~1.35x).
/// Uses SF Symbols exclusively. Strictly zero audio.
@MainActor
public final class LKGlassCircleButton: UIView {
    public var onTap: (() -> Void)?

    private let nativeButton: UIButton
    private let fallbackControl: UIControl
    private let fallbackSurface: LKGlassSurface
    private let fallbackIconView: UIImageView
    private var fallbackAnimator: LKGlassPressAnimator?
    private let stateMachine: LKGlassPressStateMachine

    private var symbolName: String
    private var pointSize: CGFloat
    private var symbolWeight: UIImage.SymbolWeight
    private var prominence: LKGlassButtonProminence
    private var foregroundTint: UIColor?
    private var tier: LKGlassInteractionTier
    private var tuning: MotionTuningParameters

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
        self.prominence = prominence
        self.tier = tier
        self.tuning = tuning.clamped()
        self.stateMachine = LKGlassPressStateMachine(tier: tier)
        self.nativeButton = UIButton(type: .system)
        self.fallbackControl = UIControl()
        self.fallbackSurface = LKGlassSurface(shape: .capsule, style: prominence == .clear ? .clear : .regular, tier: .fallbackTier2)
        self.fallbackIconView = UIImageView()

        super.init(frame: .zero)
        self.accessibilityLabel = accessibilityLabel ?? symbolName
        setupViews()
        applyTierAndStyle()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func setupViews() {
        backgroundColor = .clear
        clipsToBounds = false

        nativeButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(nativeButton)
        NSLayoutConstraint.activate([
            nativeButton.topAnchor.constraint(equalTo: topAnchor),
            nativeButton.leadingAnchor.constraint(equalTo: leadingAnchor),
            nativeButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            nativeButton.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        wireControlEvents(on: nativeButton)

        fallbackControl.translatesAutoresizingMaskIntoConstraints = false
        fallbackControl.clipsToBounds = false
        addSubview(fallbackControl)
        NSLayoutConstraint.activate([
            fallbackControl.topAnchor.constraint(equalTo: topAnchor),
            fallbackControl.leadingAnchor.constraint(equalTo: leadingAnchor),
            fallbackControl.trailingAnchor.constraint(equalTo: trailingAnchor),
            fallbackControl.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        wireControlEvents(on: fallbackControl)

        fallbackSurface.translatesAutoresizingMaskIntoConstraints = false
        fallbackSurface.isUserInteractionEnabled = false
        fallbackControl.addSubview(fallbackSurface)
        NSLayoutConstraint.activate([
            fallbackSurface.topAnchor.constraint(equalTo: fallbackControl.topAnchor),
            fallbackSurface.leadingAnchor.constraint(equalTo: fallbackControl.leadingAnchor),
            fallbackSurface.trailingAnchor.constraint(equalTo: fallbackControl.trailingAnchor),
            fallbackSurface.bottomAnchor.constraint(equalTo: fallbackControl.bottomAnchor),
        ])

        fallbackIconView.translatesAutoresizingMaskIntoConstraints = false
        fallbackIconView.contentMode = .scaleAspectFit
        fallbackIconView.isUserInteractionEnabled = false
        fallbackSurface.contentView.addSubview(fallbackIconView)
        NSLayoutConstraint.activate([
            fallbackIconView.centerXAnchor.constraint(equalTo: fallbackSurface.contentView.centerXAnchor),
            fallbackIconView.centerYAnchor.constraint(equalTo: fallbackSurface.contentView.centerYAnchor),
        ])

        fallbackAnimator = LKGlassPressAnimator(
            targetView: fallbackSurface,
            foregroundView: fallbackIconView,
            geometry: .circle,
            tuning: tuning
        )

        if #available(iOS 17.0, *) {
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: LKGlassCircleButton, _) in
                self.applyTierAndStyle()
            }
        }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleGlobalGlassChanged),
            name: LKGlobalGlassThemeController.didChangeNotification,
            object: nil
        )
    }

    @objc private func handleGlobalGlassChanged() {
        applyTierAndStyle()
    }

    private func wireControlEvents(on control: UIControl) {
        control.addTarget(self, action: #selector(handleTouchDown), for: .touchDown)
        control.addTarget(self, action: #selector(handleTouchDragExit), for: .touchDragExit)
        control.addTarget(self, action: #selector(handleTouchDragEnter), for: .touchDragEnter)
        control.addTarget(self, action: #selector(handleTouchUpInside), for: .touchUpInside)
        control.addTarget(self, action: #selector(handleTouchUpOutside), for: .touchUpOutside)
        control.addTarget(self, action: #selector(handleTouchCancel), for: .touchCancel)
    }

    public func updateTier(_ newTier: LKGlassInteractionTier) {
        tier = newTier
        stateMachine.setTier(newTier)
        fallbackAnimator?.resetImmediately()
        applyTierAndStyle()
    }

    public func updateTuning(_ newTuning: MotionTuningParameters) {
        tuning = newTuning.clamped()
        fallbackAnimator?.updateTuning(tuning)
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

    public override func layoutSubviews() {
        super.layoutSubviews()
        let radius = min(bounds.width, bounds.height) * 0.5
        fallbackAnimator?.layoutGlowLayer(bounds: fallbackSurface.bounds, cornerRadius: radius)
    }

    private func applyTierAndStyle() {
        let symConfig = UIImage.SymbolConfiguration(pointSize: pointSize, weight: symbolWeight)
        let image = UIImage(systemName: symbolName, withConfiguration: symConfig)
        let reduceTransparency = UIAccessibility.isReduceTransparencyEnabled
        let isDark = traitCollection.userInterfaceStyle == .dark
        let optics = LKGlobalGlassThemeController.shared.resolvedOptics(
            isDark: isDark,
            reduceTransparency: reduceTransparency
        )

        let useNative: Bool
        if #available(iOS 26.0, *), tier == .nativeTier1 {
            useNative = true
            var config: UIButton.Configuration
            switch prominence {
            case .prominent:
                config = .prominentGlass()
            case .regular, .clear:
                config = optics.useClearGlassStyle ? .clearGlass() : .glass()
            }
            config.image = image
            config.cornerStyle = .capsule
            config.contentInsets = .zero
            if let fg = foregroundTint {
                config.baseForegroundColor = fg
            }
            if reduceTransparency {
                config.background.backgroundColor = isDark
                    ? UIColor(white: 0.18, alpha: 0.86)
                    : UIColor(white: 0.96, alpha: 0.88)
            } else if prominence != .prominent, optics.buttonTintAlpha > 0.004 {
                config.background.backgroundColor = isDark
                    ? UIColor(white: 0.10, alpha: optics.buttonTintAlpha)
                    : UIColor(white: 0.98, alpha: optics.buttonTintAlpha)
            }
            nativeButton.configuration = config
        } else {
            useNative = false
            fallbackIconView.image = image
            fallbackIconView.tintColor = foregroundTint ?? .label
            fallbackSurface.configure(
                shape: .capsule,
                style: optics.useClearGlassStyle ? .clear : .regular,
                tier: .fallbackTier2
            )
        }

        nativeButton.isHidden = !useNative
        fallbackControl.isHidden = useNative
    }

    @objc private func handleTouchDown() {
        let cmd = stateMachine.handle(.touchDown)
        fallbackAnimator?.apply(cmd)
    }

    @objc private func handleTouchDragExit() {
        let cmd = stateMachine.handle(.touchDragExit)
        fallbackAnimator?.apply(cmd)
    }

    @objc private func handleTouchDragEnter() {
        let cmd = stateMachine.handle(.touchDragEnter)
        fallbackAnimator?.apply(cmd)
    }

    @objc private func handleTouchUpInside() {
        let cmd = stateMachine.handle(.touchUpInside)
        fallbackAnimator?.apply(cmd)
        if cmd.shouldFireAction {
            onTap?()
        }
    }

    @objc private func handleTouchUpOutside() {
        let cmd = stateMachine.handle(.touchUpOutside)
        fallbackAnimator?.apply(cmd)
    }

    @objc private func handleTouchCancel() {
        let cmd = stateMachine.handle(.touchCancel)
        fallbackAnimator?.apply(cmd)
    }
}
#endif
