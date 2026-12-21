#if canImport(UIKit)
import UIKit
import LuminaCore

/// Capsule/Pill Liquid Glass button obeying strict Tier 1 Native XOR Tier 2 Fallback press feedback.
/// Supports SF Symbol icon + concise label, selected prominent state, and zero audio.
@MainActor
public final class LKGlassPillButton: UIView {
    public var onTap: (() -> Void)?

    private let nativeButton: UIButton
    private let fallbackControl: UIControl
    private let fallbackSurface: LKGlassSurface
    private let fallbackStack: UIStackView
    private let fallbackIconView: UIImageView
    private let fallbackTitleLabel: UILabel
    private var fallbackAnimator: LKGlassPressAnimator?
    private let stateMachine: LKGlassPressStateMachine

    private var titleText: String
    private var symbolName: String?
    private var prominence: LKGlassButtonProminence
    private var foregroundTint: UIColor?
    private var tier: LKGlassInteractionTier
    private var tuning: MotionTuningParameters

    public init(
        title: String,
        symbolName: String? = nil,
        prominence: LKGlassButtonProminence = .regular,
        tier: LKGlassInteractionTier = LKGlassCapabilityProbe.currentTier(),
        tuning: MotionTuningParameters = .m1InitialDefaults
    ) {
        self.titleText = title
        self.symbolName = symbolName
        self.prominence = prominence
        self.tier = tier
        self.tuning = tuning.clamped()
        self.stateMachine = LKGlassPressStateMachine(tier: tier)
        self.nativeButton = UIButton(type: .system)
        self.fallbackControl = UIControl()
        self.fallbackSurface = LKGlassSurface(shape: .capsule, style: prominence == .clear ? .clear : .regular, tier: .fallbackTier2)
        self.fallbackStack = UIStackView()
        self.fallbackIconView = UIImageView()
        self.fallbackTitleLabel = UILabel()

        super.init(frame: .zero)
        self.accessibilityLabel = title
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

        fallbackSurface.contentView.addSubview(fallbackStack)
        NSLayoutConstraint.activate([
            fallbackStack.centerYAnchor.constraint(equalTo: fallbackSurface.contentView.centerYAnchor),
            fallbackStack.centerXAnchor.constraint(equalTo: fallbackSurface.contentView.centerXAnchor),
            fallbackStack.leadingAnchor.constraint(greaterThanOrEqualTo: fallbackSurface.contentView.leadingAnchor, constant: 12),
            fallbackStack.trailingAnchor.constraint(lessThanOrEqualTo: fallbackSurface.contentView.trailingAnchor, constant: -12),
        ])

        fallbackAnimator = LKGlassPressAnimator(
            targetView: fallbackSurface,
            foregroundView: fallbackStack,
            geometry: .pill,
            tuning: tuning
        )

        if #available(iOS 17.0, *) {
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: LKGlassPillButton, _) in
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

    public override func layoutSubviews() {
        super.layoutSubviews()
        let radius = min(bounds.width, bounds.height) * 0.5
        fallbackAnimator?.layoutGlowLayer(bounds: fallbackSurface.bounds, cornerRadius: radius)
    }

    private func applyTierAndStyle() {
        let symConfig = UIImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
        let image = symbolName.flatMap { UIImage(systemName: $0, withConfiguration: symConfig) }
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
            config.title = titleText
            config.image = image
            config.imagePadding = 6
            config.cornerStyle = .capsule
            config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14)
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var outgoing = incoming
                outgoing.font = .systemFont(ofSize: 14, weight: .semibold)
                return outgoing
            }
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
            fallbackIconView.isHidden = (image == nil)
            fallbackTitleLabel.text = titleText
            let tint = foregroundTint ?? .label
            fallbackIconView.tintColor = tint
            fallbackTitleLabel.textColor = tint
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
