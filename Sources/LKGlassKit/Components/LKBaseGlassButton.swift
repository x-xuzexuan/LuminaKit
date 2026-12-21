#if canImport(UIKit)
import UIKit
import LuminaCore

public enum LKGlassButtonProminence: Sendable {
    case regular
    case clear
    case prominent
}

/// Shared base class for all Liquid Glass buttons (`LKGlassCircleButton`, `LKGlassPillButton`,
/// and future M2–M6 dock/toolbar/feed buttons).
///
/// Enforces:
/// - Strict Tier 1 Native (`UIButton.Configuration.clearGlass()` / `.glass()` / `.prominentGlass()`)
///   XOR Tier 2 Fallback (`LKGlassSurface` + `LKGlassPressAnimator` outward swell) with zero double animation.
/// - Single-fire press transaction lock (`LKGlassPressStateMachine`) immune to rapid multi-tap or drag-exit.
/// - Commit-phase global transparency sync (`didChangeNotification` only) so continuous slider drags
///   never stall the main thread rebuilding dozens of `UIButton.Configuration` instances at 120Hz.
/// - Strictly zero audio.
@MainActor
open class LKBaseGlassButton: UIView {
    public var onTap: (() -> Void)?

    internal let nativeButton: UIButton
    internal let fallbackControl: UIControl
    internal let fallbackSurface: LKGlassSurface
    internal var fallbackAnimator: LKGlassPressAnimator?
    internal let stateMachine: LKGlassPressStateMachine

    internal var prominence: LKGlassButtonProminence
    internal var foregroundTint: UIColor?
    internal var tier: LKGlassInteractionTier
    internal var tuning: MotionTuningParameters
    private let pressGeometry: LKGlassControlGeometry

    public init(
        geometry: LKGlassControlGeometry,
        prominence: LKGlassButtonProminence = .regular,
        tier: LKGlassInteractionTier = LKGlassCapabilityProbe.currentTier(),
        tuning: MotionTuningParameters = .m1InitialDefaults
    ) {
        self.pressGeometry = geometry
        self.prominence = prominence
        self.tier = tier
        self.tuning = tuning.clamped()
        self.stateMachine = LKGlassPressStateMachine(tier: tier)
        self.nativeButton = UIButton(type: .system)
        self.fallbackControl = UIControl()
        self.fallbackSurface = LKGlassSurface(
            shape: .capsule,
            style: prominence == .clear ? .clear : .regular,
            tier: .fallbackTier2
        )
        super.init(frame: .zero)
        setupBaseHierarchy()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func setupBaseHierarchy() {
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

        let foregroundView = makeFallbackForegroundView(in: fallbackSurface.contentView)
        fallbackAnimator = LKGlassPressAnimator(
            targetView: fallbackSurface,
            foregroundView: foregroundView,
            geometry: pressGeometry,
            tuning: tuning
        )

        if #available(iOS 17.0, *) {
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: LKBaseGlassButton, _) in
                self.applyTierAndStyle()
            }
        }
        // Listen only to committed global glass changes (0 UIButton.Configuration churn while dragging sliders).
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleGlobalGlassCommitted),
            name: LKGlobalGlassThemeController.didChangeNotification,
            object: nil
        )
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
        guard tier != newTier else { return }
        tier = newTier
        stateMachine.setTier(newTier)
        fallbackAnimator?.resetImmediately()
        applyTierAndStyle()
    }

    public func updateTuning(_ newTuning: MotionTuningParameters) {
        let clamped = newTuning.clamped()
        guard clamped != tuning else { return }
        tuning = clamped
        fallbackAnimator?.updateTuning(tuning)
    }

    open override func layoutSubviews() {
        super.layoutSubviews()
        let radius = min(bounds.width, bounds.height) * 0.5
        fallbackAnimator?.layoutGlowLayer(bounds: fallbackSurface.bounds, cornerRadius: radius)
    }

    // MARK: - Subclass Template Hooks

    open func makeFallbackForegroundView(in container: UIView) -> UIView? {
        nil
    }

    open func populateNativeConfiguration(_ config: inout UIButton.Configuration) {}

    open func applyFallbackContent(optics: LKResolvedGlassOptics) {}

    internal func applyTierAndStyle() {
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
            config.cornerStyle = .capsule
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
            populateNativeConfiguration(&config)
            nativeButton.configuration = config
        } else {
            useNative = false
            applyFallbackContent(optics: optics)
            fallbackSurface.configure(
                shape: .capsule,
                style: optics.useClearGlassStyle ? .clear : .regular,
                tier: .fallbackTier2
            )
        }

        nativeButton.isHidden = !useNative
        fallbackControl.isHidden = useNative
    }

    // MARK: - Touch & Notification Handlers

    @objc private func handleGlobalGlassCommitted() {
        applyTierAndStyle()
    }

    @objc private func handleTouchDown() {
        fallbackAnimator?.apply(stateMachine.handle(.touchDown))
    }

    @objc private func handleTouchDragExit() {
        fallbackAnimator?.apply(stateMachine.handle(.touchDragExit))
    }

    @objc private func handleTouchDragEnter() {
        fallbackAnimator?.apply(stateMachine.handle(.touchDragEnter))
    }

    @objc private func handleTouchUpInside() {
        let cmd = stateMachine.handle(.touchUpInside)
        fallbackAnimator?.apply(cmd)
        if cmd.shouldFireAction {
            onTap?()
        }
    }

    @objc private func handleTouchUpOutside() {
        fallbackAnimator?.apply(stateMachine.handle(.touchUpOutside))
    }

    @objc private func handleTouchCancel() {
        fallbackAnimator?.apply(stateMachine.handle(.touchCancel))
    }
}
#endif
