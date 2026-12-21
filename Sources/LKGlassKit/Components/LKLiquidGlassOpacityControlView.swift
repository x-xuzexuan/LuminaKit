#if canImport(UIKit)
import UIKit
import LuminaCore

/// Reusable Apple-style global Liquid Glass transparency control with live refraction preview,
/// explicit numeric percentage readout (`透明度 X% · 色调 Y%`), detent ticks, and quick presets.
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

    // Live interactive refraction preview stage
    private let previewContainer = UIView()
    private let previewGradientLayer = CAGradientLayer()
    private let previewArcLayer = CAShapeLayer()
    private let previewImageView = UIImageView()
    private let previewHeadlineLabel = UILabel()
    private let previewSubheadLabel = UILabel()
    private let previewCircleButton = LKGlassCircleButton(
        symbolName: "line.3.horizontal",
        pointSize: 16,
        weight: .semibold,
        prominence: .clear,
        accessibilityLabel: "预览菜单按钮"
    )
    private let previewSearchGlass = LKGlassSurface(shape: .capsule, style: .clear)
    private let previewSearchIcon = UIImageView()
    private let previewSearchLabel = UILabel()
    private let previewNumericTag = UILabel()

    // Apple-style slider capsule (Left = Clear / Right = Tinted)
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

    public func updatePreviewImage(_ image: UIImage?) {
        previewImageView.image = image
        previewImageView.isHidden = (image == nil)
    }

    public func updateTier(_ tier: LKGlassInteractionTier) {
        previewCircleButton.updateTier(tier)
        previewSearchGlass.configure(tier: tier)
        valueBadgeSurface.configure(tier: tier)
        sliderCapsule.configure(tier: tier)
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        previewGradientLayer.frame = previewContainer.bounds
        let b = previewContainer.bounds
        if b.width > 1 && b.height > 1 {
            let path = UIBezierPath()
            path.move(to: CGPoint(x: b.width * 0.12, y: b.height * 0.72))
            path.addQuadCurve(
                to: CGPoint(x: b.width * 1.05, y: b.height * 0.12),
                controlPoint: CGPoint(x: b.width * 0.42, y: b.height * 0.16)
            )
            path.addLine(to: CGPoint(x: b.width * 1.05, y: b.height * 0.56))
            path.addQuadCurve(
                to: CGPoint(x: b.width * 0.25, y: b.height * 0.78),
                controlPoint: CGPoint(x: b.width * 0.56, y: b.height * 0.46)
            )
            path.close()
            previewArcLayer.frame = b
            previewArcLayer.path = path.cgPath
        }
        CATransaction.commit()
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

        // 2. Real-Time Refraction Preview Stage
        previewContainer.translatesAutoresizingMaskIntoConstraints = false
        previewContainer.layer.cornerRadius = 20
        previewContainer.layer.cornerCurve = .continuous
        previewContainer.clipsToBounds = true
        previewContainer.heightAnchor.constraint(equalToConstant: 142).isActive = true

        previewGradientLayer.colors = [
            UIColor(red: 0.45, green: 0.68, blue: 0.94, alpha: 1.0).cgColor,
            UIColor(red: 0.78, green: 0.87, blue: 0.96, alpha: 1.0).cgColor,
            UIColor(red: 0.92, green: 0.91, blue: 0.88, alpha: 1.0).cgColor,
        ]
        previewGradientLayer.locations = [0.0, 0.56, 1.0]
        previewGradientLayer.startPoint = CGPoint(x: 0.2, y: 0.0)
        previewGradientLayer.endPoint = CGPoint(x: 0.8, y: 1.0)
        previewContainer.layer.addSublayer(previewGradientLayer)

        previewArcLayer.fillColor = UIColor(red: 0.95, green: 0.94, blue: 0.86, alpha: 0.78).cgColor
        previewArcLayer.strokeColor = UIColor.white.withAlphaComponent(0.65).cgColor
        previewArcLayer.lineWidth = 1.5
        previewContainer.layer.addSublayer(previewArcLayer)

        previewImageView.translatesAutoresizingMaskIntoConstraints = false
        previewImageView.contentMode = .scaleAspectFill
        previewImageView.isHidden = true
        previewContainer.addSubview(previewImageView)
        NSLayoutConstraint.activate([
            previewImageView.topAnchor.constraint(equalTo: previewContainer.topAnchor),
            previewImageView.leadingAnchor.constraint(equalTo: previewContainer.leadingAnchor),
            previewImageView.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor),
            previewImageView.bottomAnchor.constraint(equalTo: previewContainer.bottomAnchor),
        ])

        // Bottom sample strip inside preview so user clearly sees glass refracting text underneath
        let lowerStrip = UIView()
        lowerStrip.translatesAutoresizingMaskIntoConstraints = false
        lowerStrip.backgroundColor = UIColor.systemBackground.withAlphaComponent(0.84)
        previewContainer.addSubview(lowerStrip)

        previewHeadlineLabel.translatesAutoresizingMaskIntoConstraints = false
        previewHeadlineLabel.text = "欢迎体验 LuminaKit"
        previewHeadlineLabel.font = .systemFont(ofSize: 22, weight: .heavy)
        previewHeadlineLabel.textColor = .label
        lowerStrip.addSubview(previewHeadlineLabel)

        previewSubheadLabel.translatesAutoresizingMaskIntoConstraints = false
        previewSubheadLabel.text = "实时折射 · 弹窗 / 聊天 / 主页 / 首页同步"
        previewSubheadLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        previewSubheadLabel.textColor = .secondaryLabel
        lowerStrip.addSubview(previewSubheadLabel)

        NSLayoutConstraint.activate([
            lowerStrip.leadingAnchor.constraint(equalTo: previewContainer.leadingAnchor),
            lowerStrip.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor),
            lowerStrip.bottomAnchor.constraint(equalTo: previewContainer.bottomAnchor),
            lowerStrip.heightAnchor.constraint(equalToConstant: 62),

            previewHeadlineLabel.leadingAnchor.constraint(equalTo: lowerStrip.leadingAnchor, constant: 16),
            previewHeadlineLabel.trailingAnchor.constraint(equalTo: lowerStrip.trailingAnchor, constant: -16),
            previewHeadlineLabel.topAnchor.constraint(equalTo: lowerStrip.topAnchor, constant: 8),

            previewSubheadLabel.leadingAnchor.constraint(equalTo: previewHeadlineLabel.leadingAnchor),
            previewSubheadLabel.trailingAnchor.constraint(equalTo: previewHeadlineLabel.trailingAnchor),
            previewSubheadLabel.topAnchor.constraint(equalTo: previewHeadlineLabel.bottomAnchor, constant: 2),
        ])

        // Floating live Liquid Glass controls hovering over the preview text
        previewCircleButton.translatesAutoresizingMaskIntoConstraints = false
        previewSearchGlass.translatesAutoresizingMaskIntoConstraints = false
        previewContainer.addSubview(previewCircleButton)
        previewContainer.addSubview(previewSearchGlass)

        previewSearchIcon.translatesAutoresizingMaskIntoConstraints = false
        previewSearchIcon.image = UIImage(
            systemName: "magnifyingglass",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        )
        previewSearchIcon.tintColor = .label
        previewSearchIcon.setContentHuggingPriority(.required, for: .horizontal)

        previewSearchLabel.translatesAutoresizingMaskIntoConstraints = false
        previewSearchLabel.text = "搜索"
        previewSearchLabel.font = .systemFont(ofSize: 14.5, weight: .medium)
        previewSearchLabel.textColor = .secondaryLabel

        previewNumericTag.translatesAutoresizingMaskIntoConstraints = false
        previewNumericTag.font = .monospacedDigitSystemFont(ofSize: 12.5, weight: .bold)
        previewNumericTag.textColor = .label
        previewNumericTag.setContentHuggingPriority(.required, for: .horizontal)

        previewSearchGlass.contentView.addSubview(previewSearchIcon)
        previewSearchGlass.contentView.addSubview(previewSearchLabel)
        previewSearchGlass.contentView.addSubview(previewNumericTag)

        NSLayoutConstraint.activate([
            previewCircleButton.leadingAnchor.constraint(equalTo: previewContainer.leadingAnchor, constant: 16),
            previewCircleButton.bottomAnchor.constraint(equalTo: previewContainer.bottomAnchor, constant: -16),
            previewCircleButton.widthAnchor.constraint(equalToConstant: 42),
            previewCircleButton.heightAnchor.constraint(equalToConstant: 42),

            previewSearchGlass.leadingAnchor.constraint(equalTo: previewCircleButton.trailingAnchor, constant: 10),
            previewSearchGlass.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor, constant: -16),
            previewSearchGlass.centerYAnchor.constraint(equalTo: previewCircleButton.centerYAnchor),
            previewSearchGlass.heightAnchor.constraint(equalToConstant: 42),

            previewSearchIcon.leadingAnchor.constraint(equalTo: previewSearchGlass.contentView.leadingAnchor, constant: 14),
            previewSearchIcon.centerYAnchor.constraint(equalTo: previewSearchGlass.contentView.centerYAnchor),

            previewSearchLabel.leadingAnchor.constraint(equalTo: previewSearchIcon.trailingAnchor, constant: 6),
            previewSearchLabel.centerYAnchor.constraint(equalTo: previewSearchGlass.contentView.centerYAnchor),

            previewNumericTag.trailingAnchor.constraint(equalTo: previewSearchGlass.contentView.trailingAnchor, constant: -14),
            previewNumericTag.centerYAnchor.constraint(equalTo: previewSearchGlass.contentView.centerYAnchor),
        ])

        rootStack.addArrangedSubview(previewContainer)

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
        captionLabel.text = "“透明”更通透且折射更明显，“色调”可增加不透明度以提升文字与控件对比度。此调节为全局生效，实时同步作用于通知弹窗、悬浮聊天窗与气泡、主页、消息页及首页。"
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
        let styleTag = LKGlobalGlassMaterialCurve.resolve(
            transparency: settings.transparency,
            isDark: traitCollection.userInterfaceStyle == .dark
        ).useClearGlassStyle ? ".clear" : ".regular"

        valueBadgeLabel.text = "透明度 \(transPct)%"
        tierLabel.text = "\(settings.tierDescription) · 色调浓度 \(tintPct)% (\(styleTag))"
        previewNumericTag.text = "\(transPct)%"

        if let matchingIdx = presetValues.firstIndex(where: { Int(($0 * 100.0).rounded()) == transPct }) {
            presetControl.selectedSegmentIndex = matchingIdx
        } else {
            presetControl.selectedSegmentIndex = UISegmentedControl.noSegment
        }
        isSyncingFromController = false
    }
}
#endif
