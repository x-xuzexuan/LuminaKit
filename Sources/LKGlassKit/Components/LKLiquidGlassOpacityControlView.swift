#if canImport(UIKit)
import UIKit
import LuminaCore

/// Reusable Apple-style global Liquid Glass transparency control featuring an interactive,
/// vertically scrollable Personal Profile live preview whose wallpaper, blur, and dimming stay
/// synchronized with the user's background settings, paired with explicit numeric percentage readouts.
/// Drives `LKGlobalGlassThemeController.shared` so every glass surface across the app updates live.
/// 100% clean-room original code & SF Symbols; strictly zero audio.
@MainActor
public final class LKLiquidGlassOpacityControlView: UIView {
    public var onTransparencyChanged: ((GlobalGlassMaterialSettings) -> Void)?

    private let rootStack = UIStackView()

    // Header + explicit numeric value readout
    private let titleLabel = UILabel()
    private let tierLabel = UILabel()
    private let valueBadgeSurface = LKGlassSurface(shape: .capsule, style: .clear)
    private let valueBadgeLabel = UILabel()

    // Interactive scrollable Personal Profile live refraction preview
    public let profilePreviewView = LKProfileGlassPreviewView()

    // Apple-style slider capsule (Left = Clear 100% <-> Right = Tinted 0%)
    private let sliderCapsule = LKGlassSurface(shape: .capsule, style: .clear)
    private let clearIconButton = UIButton(type: .system)
    private let tintedIconButton = UIButton(type: .system)
    private let slider = UISlider()
    private let tickStack = UIStackView()
    private let presetControl = UISegmentedControl(items: ["100%", "85%", "60%", "30%", "0%"])
    private let captionLabel = UILabel()

    private let presetValues: [Double] = [1.0, 0.85, 0.60, 0.30, 0.0]
    private var isSyncingFromController = false

    public override init(frame: CGRect) {
        super.init(frame: frame)
        setupHierarchy()
        syncFromGlobalController()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleGlobalGlassChanged),
            name: LKGlobalGlassThemeController.didPreviewChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleGlobalGlassChanged),
            name: LKGlobalGlassThemeController.didChangeNotification,
            object: nil
        )
        if #available(iOS 17.0, *) {
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: LKLiquidGlassOpacityControlView, _) in
                self.syncFromGlobalController()
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// Synchronizes the preview card's background (photo wallpaper, procedural canvas, blur, dimming, and luminance).
    public func updateBackdrop(image: UIImage?, parameters: LKBackdropRenderParameters) {
        profilePreviewView.updateBackdrop(image: image, parameters: parameters)
    }

    /// Convenience helper when only updating the photo wallpaper image without changing other backdrop parameters.
    public func updatePreviewImage(_ image: UIImage?) {
        let params = LKBackdropRenderParameters(
            hasCustomImage: image != nil,
            fallbackPalette: .darkAurora,
            blurStrength: 0.0,
            dimmingStrength: 0.0
        )
        profilePreviewView.updateBackdrop(image: image, parameters: params)
    }

    /// Binds live profile metadata & optional user avatar / work thumbnails (used by M2/M5 host integration).
    public func updateProfileSnapshot(_ snapshot: LKProfilePreviewSnapshot, media: LKProfilePreviewMedia = .empty) {
        profilePreviewView.updateProfile(snapshot, media: media)
    }

    public func updateTier(_ tier: LKGlassInteractionTier) {
        profilePreviewView.updateTier(tier)
        valueBadgeSurface.configure(tier: tier)
        sliderCapsule.configure(tier: tier)
    }

    private func setupHierarchy() {
        backgroundColor = .clear

        rootStack.axis = .vertical
        rootStack.spacing = 12
        rootStack.alignment = .fill
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rootStack)
        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: topAnchor),
            rootStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            rootStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            rootStack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        // 1. Header Row with explicit live numeric readout
        let headerRow = UIStackView()
        headerRow.axis = .horizontal
        headerRow.alignment = .center
        headerRow.spacing = 8

        let titleColumn = UIStackView()
        titleColumn.axis = .vertical
        titleColumn.spacing = 2
        titleColumn.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        titleLabel.text = "液态玻璃透明度（全局）"
        titleLabel.font = .systemFont(ofSize: 15.5, weight: .bold)

        tierLabel.font = .systemFont(ofSize: 12, weight: .medium)
        tierLabel.textColor = .secondaryLabel
        titleColumn.addArrangedSubview(titleLabel)
        titleColumn.addArrangedSubview(tierLabel)

        valueBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        valueBadgeLabel.font = .monospacedDigitSystemFont(ofSize: 13.5, weight: .bold)
        valueBadgeLabel.setContentHuggingPriority(.required, for: .horizontal)
        valueBadgeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        valueBadgeSurface.contentView.addSubview(valueBadgeLabel)
        NSLayoutConstraint.activate([
            valueBadgeLabel.topAnchor.constraint(equalTo: valueBadgeSurface.contentView.topAnchor, constant: 6),
            valueBadgeLabel.bottomAnchor.constraint(equalTo: valueBadgeSurface.contentView.bottomAnchor, constant: -6),
            valueBadgeLabel.leadingAnchor.constraint(equalTo: valueBadgeSurface.contentView.leadingAnchor, constant: 12),
            valueBadgeLabel.trailingAnchor.constraint(equalTo: valueBadgeSurface.contentView.trailingAnchor, constant: -12),
        ])
        valueBadgeSurface.setContentHuggingPriority(.required, for: .horizontal)
        valueBadgeSurface.setContentCompressionResistancePriority(.required, for: .horizontal)

        headerRow.addArrangedSubview(titleColumn)
        headerRow.addArrangedSubview(valueBadgeSurface)
        rootStack.addArrangedSubview(headerRow)

        // 2. Interactive Vertically Scrollable Personal Profile Preview Stage
        // 420pt portrait viewport cleanly displays header, stats, tabs, works grid, and floating bottom dock at rest
        // without the floating `功能` pill overlapping the category tabs, while leaving ~410pt of smooth scroll travel.
        profilePreviewView.translatesAutoresizingMaskIntoConstraints = false
        profilePreviewView.heightAnchor.constraint(equalToConstant: 420).isActive = true
        rootStack.addArrangedSubview(profilePreviewView)

        // 3. Apple-Style Slider Capsule: Left = Clear (100%) <-> Right = Tinted (0%)
        sliderCapsule.translatesAutoresizingMaskIntoConstraints = false
        let sliderRow = UIStackView()
        sliderRow.axis = .horizontal
        sliderRow.alignment = .center
        sliderRow.spacing = 10
        sliderRow.translatesAutoresizingMaskIntoConstraints = false

        let iconCfg = UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)
        clearIconButton.setImage(UIImage(systemName: "square.on.square", withConfiguration: iconCfg), for: .normal)
        clearIconButton.tintColor = .secondaryLabel
        clearIconButton.accessibilityLabel = "最透明 100%"
        clearIconButton.setContentHuggingPriority(.required, for: .horizontal)
        clearIconButton.addAction(UIAction { _ in
            LKGlobalGlassThemeController.shared.setTransparency(1.0)
        }, for: .touchUpInside)

        tintedIconButton.setImage(UIImage(systemName: "square.fill.on.square.fill", withConfiguration: iconCfg), for: .normal)
        tintedIconButton.tintColor = .secondaryLabel
        tintedIconButton.accessibilityLabel = "高对比色调 0% 透明"
        tintedIconButton.setContentHuggingPriority(.required, for: .horizontal)
        tintedIconButton.addAction(UIAction { _ in
            LKGlobalGlassThemeController.shared.setTransparency(0.0)
        }, for: .touchUpInside)

        slider.minimumValue = 0.0
        slider.maximumValue = 1.0
        slider.isContinuous = true
        slider.addAction(UIAction { [weak self] _ in
            guard let self, !self.isSyncingFromController else { return }
            // Zero-stall interactive drag: updates GPU tint overlay & numeric readout without UserDefaults/UIButton churn.
            let updated = LKGlobalGlassThemeController.shared.setTintDensity(
                Double(self.slider.value),
                isInteracting: true
            )
            self.onTransparencyChanged?(updated)
        }, for: .valueChanged)
        slider.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            LKGlobalGlassThemeController.shared.commitInteractiveAdjustment()
            self.onTransparencyChanged?(LKGlobalGlassThemeController.shared.settings)
        }, for: [.touchUpInside, .touchUpOutside, .touchCancel])

        sliderRow.addArrangedSubview(clearIconButton)
        sliderRow.addArrangedSubview(slider)
        sliderRow.addArrangedSubview(tintedIconButton)

        sliderCapsule.contentView.addSubview(sliderRow)
        NSLayoutConstraint.activate([
            sliderRow.topAnchor.constraint(equalTo: sliderCapsule.contentView.topAnchor, constant: 10),
            sliderRow.bottomAnchor.constraint(equalTo: sliderCapsule.contentView.bottomAnchor, constant: -10),
            sliderRow.leadingAnchor.constraint(equalTo: sliderCapsule.contentView.leadingAnchor, constant: 14),
            sliderRow.trailingAnchor.constraint(equalTo: sliderCapsule.contentView.trailingAnchor, constant: -14),
        ])
        rootStack.addArrangedSubview(sliderCapsule)

        // Subtle detent numeric scale below slider
        tickStack.axis = .horizontal
        tickStack.distribution = .equalSpacing
        for text in ["透明 100%", "· 50% 均衡 ·", "色调 0%"] {
            let lbl = UILabel()
            lbl.text = text
            lbl.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            lbl.textColor = .secondaryLabel
            tickStack.addArrangedSubview(lbl)
        }
        rootStack.addArrangedSubview(tickStack)

        // 4. Quick precision preset buttons
        presetControl.addAction(UIAction { [weak self] _ in
            guard let self, !self.isSyncingFromController else { return }
            let idx = self.presetControl.selectedSegmentIndex
            guard self.presetValues.indices.contains(idx) else { return }
            let updated = LKGlobalGlassThemeController.shared.setTransparency(self.presetValues[idx])
            self.onTransparencyChanged?(updated)
        }, for: .valueChanged)
        rootStack.addArrangedSubview(presetControl)

        // 5. Clean-room explanatory caption
        captionLabel.text = "可在上方个人主页预览窗内直接上下滑动，观察自定义壁纸、模糊与暗化在顶部栏和悬浮底栏下的实时折射效果。此调节全局生效，同步作用于弹窗、聊天窗、主页、消息页与首页。"
        captionLabel.font = .systemFont(ofSize: 12, weight: .regular)
        captionLabel.textColor = .secondaryLabel
        captionLabel.numberOfLines = 0
        rootStack.addArrangedSubview(captionLabel)
    }

    @objc private func handleGlobalGlassChanged() {
        syncFromGlobalController()
    }

    private func syncFromGlobalController() {
        let settings = LKGlobalGlassThemeController.shared.settings
        isSyncingFromController = true
        slider.value = Float(settings.tintDensity)

        let transPct = settings.transparencyPercent
        let tintPct = settings.tintDensityPercent

        valueBadgeLabel.text = "透明度 \(transPct)%"
        tierLabel.text = "\(settings.tierDescription) · 色调 \(tintPct)% · 上下滑动预览主页"

        if let matchingIdx = presetValues.firstIndex(where: { Int(($0 * 100.0).rounded()) == transPct }) {
            presetControl.selectedSegmentIndex = matchingIdx
        } else {
            presetControl.selectedSegmentIndex = UISegmentedControl.noSegment
        }
        isSyncingFromController = false
    }
}
#endif
