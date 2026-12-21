import UIKit
import LuminaCore
import LKGlassKit

/// Live M1 motion parameter tuning sheet (all defaults explicitly labeled as M1 initial tuning values).
/// Includes synchronized global Liquid Glass transparency slider with explicit numeric percentage readout.
/// Strictly zero audio controls.
@MainActor
public final class MotionTuningDrawerViewController: UIViewController {
    private var tuning: MotionTuningParameters
    private let onTuningChanged: (MotionTuningParameters) -> Void

    private let scrollView = UIScrollView()
    private let stackView = UIStackView()
    private var sliderBindings: [(slider: UISlider, valueLabel: UILabel, format: String, getter: (MotionTuningParameters) -> Double)] = []
    private var glassTransparencySlider: UISlider?
    private var glassTransparencyValueLabel: UILabel?

    public init(
        tuning: MotionTuningParameters,
        onTuningChanged: @escaping (MotionTuningParameters) -> Void
    ) {
        self.tuning = tuning.clamped()
        self.onTuningChanged = onTuningChanged
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        title = "M1 初始动效参数调校"

        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: "恢复默认",
            style: .plain,
            target: self,
            action: #selector(handleReset)
        )
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .done,
            target: self,
            action: #selector(handleDone)
        )

        setupLayout()
        addParameterRows()
    }

    private func setupLayout() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        stackView.axis = .vertical
        stackView.spacing = 16
        stackView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stackView)
        NSLayoutConstraint.activate([
            stackView.topAnchor.constraint(equalTo: scrollView.topAnchor, constant: 16),
            stackView.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor, constant: 20),
            stackView.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor, constant: -20),
            stackView.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor, constant: -24),
            stackView.widthAnchor.constraint(equalTo: scrollView.widthAnchor, constant: -40),
        ])

        let note = UILabel()
        note.text = "说明：所有默认值均为 M1 初始调校参数（非定值），可在真机对照参考视频实时微调；全程零音频，不含任何声音选项。"
        note.font = .systemFont(ofSize: 13)
        note.textColor = .secondaryLabel
        note.numberOfLines = 0
        stackView.addArrangedSubview(note)
    }

    private func addParameterRows() {
        addGlobalGlassTransparencyRow()
        addSliderRow(
            title: "自动收起时长 (2–10s)",
            min: 2.0, max: 10.0, format: "%.1f s",
            getter: { $0.autoDismissDuration },
            setter: { $0.autoDismissDuration = $1 }
        )
        addSliderRow(
            title: "不同会话最短可读停留",
            min: 0.8, max: 5.0, format: "%.1f s",
            getter: { $0.minReadableDwell },
            setter: { $0.minReadableDwell = $1 }
        )
        addSliderRow(
            title: "排队过期 TTL",
            min: 5.0, max: 30.0, format: "%.0f s",
            getter: { $0.queueTTL },
            setter: { $0.queueTTL = $1 }
        )
        addSliderRow(
            title: "弹出绽放时长 (Pop-In)",
            min: 0.25, max: 0.90, format: "%.2f s",
            getter: { $0.popInDuration },
            setter: {
                $0.popInDuration = $1
                $0.sameConversationRebloomDuration = max(0.25, $1 - 0.02)
            }
        )
        addSliderRow(
            title: "到达回弹阻尼 (低=高弹力 / 高=稳重)",
            min: 0.50, max: 0.90, format: "%.2f",
            getter: { $0.popInSpringDamping },
            setter: { $0.popInSpringDamping = $1 }
        )
        addSliderRow(
            title: "灵动岛下方间距 (0–16 pt)",
            min: 0.0, max: 16.0, format: "%.0f pt",
            getter: { $0.bannerTopGapBelowSafeArea },
            setter: { $0.bannerTopGapBelowSafeArea = $1 }
        )
        addSliderRow(
            title: "同会话收缩时长",
            min: 0.08, max: 0.30, format: "%.2f s",
            getter: { $0.sameConversationCollapseDuration },
            setter: { $0.sameConversationCollapseDuration = $1 }
        )
        addSliderRow(
            title: "收起归拢时长 (Dismiss)",
            min: 0.10, max: 0.35, format: "%.2f s",
            getter: { $0.dismissDuration },
            setter: { $0.dismissDuration = $1 }
        )
        addSliderRow(
            title: "通知卡圆角半径",
            min: 18.0, max: 34.0, format: "%.0f pt",
            getter: { $0.bannerCornerRadius },
            setter: { $0.bannerCornerRadius = $1 }
        )
        addSliderRow(
            title: "Tier 2 圆钮按压膨胀倍率",
            min: 1.15, max: 1.50, format: "%.2fx",
            getter: { $0.pressSwellScaleCircle },
            setter: { $0.pressSwellScaleCircle = $1 }
        )
    }

    private func addGlobalGlassTransparencyRow() {
        let container = UIStackView()
        container.axis = .vertical
        container.spacing = 6

        let topRow = UIStackView()
        topRow.axis = .horizontal
        topRow.distribution = .equalSpacing

        let titleLabel = UILabel()
        titleLabel.text = "全局液态玻璃透明度 (透明 ↔ 色调)"
        titleLabel.font = .systemFont(ofSize: 14.5, weight: .semibold)

        let valueLabel = UILabel()
        valueLabel.font = .monospacedDigitSystemFont(ofSize: 14, weight: .bold)
        valueLabel.textColor = .label
        let current = LKGlobalGlassThemeController.shared.settings
        valueLabel.text = "\(current.transparencyPercent)%（色调 \(current.tintDensityPercent)%）"

        topRow.addArrangedSubview(titleLabel)
        topRow.addArrangedSubview(valueLabel)

        let slider = UISlider()
        slider.minimumValue = 0.0
        slider.maximumValue = 1.0
        slider.value = Float(current.tintDensity)
        slider.addAction(UIAction { [weak slider, weak valueLabel] _ in
            guard let slider, let valueLabel else { return }
            let updated = LKGlobalGlassThemeController.shared.setTintDensity(
                Double(slider.value),
                isInteracting: true
            )
            valueLabel.text = "\(updated.transparencyPercent)%（色调 \(updated.tintDensityPercent)%）"
        }, for: .valueChanged)
        slider.addAction(UIAction { _ in
            LKGlobalGlassThemeController.shared.commitInteractiveAdjustment()
        }, for: [.touchUpInside, .touchUpOutside, .touchCancel])

        container.addArrangedSubview(topRow)
        container.addArrangedSubview(slider)
        stackView.addArrangedSubview(container)
        self.glassTransparencySlider = slider
        self.glassTransparencyValueLabel = valueLabel
    }

    private func addSliderRow(
        title: String,
        min: Float,
        max: Float,
        format: String,
        getter: @escaping (MotionTuningParameters) -> Double,
        setter: @escaping (inout MotionTuningParameters, Double) -> Void
    ) {
        let container = UIStackView()
        container.axis = .vertical
        container.spacing = 6

        let topRow = UIStackView()
        topRow.axis = .horizontal
        topRow.distribution = .equalSpacing

        let titleLabel = UILabel()
        titleLabel.text = title
        titleLabel.font = .systemFont(ofSize: 14.5, weight: .medium)

        let valueLabel = UILabel()
        valueLabel.font = .monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
        valueLabel.textColor = .secondaryLabel
        valueLabel.text = String(format: format, getter(tuning))

        topRow.addArrangedSubview(titleLabel)
        topRow.addArrangedSubview(valueLabel)

        let slider = UISlider()
        slider.minimumValue = min
        slider.maximumValue = max
        slider.value = Float(getter(tuning))
        slider.addAction(UIAction { [weak self, weak slider, weak valueLabel] _ in
            guard let self, let slider, let valueLabel else { return }
            let val = Double(slider.value)
            setter(&self.tuning, val)
            self.tuning = self.tuning.clamped()
            valueLabel.text = String(format: format, getter(self.tuning))
            self.onTuningChanged(self.tuning)
        }, for: .valueChanged)

        container.addArrangedSubview(topRow)
        container.addArrangedSubview(slider)
        stackView.addArrangedSubview(container)
        sliderBindings.append((slider, valueLabel, format, getter))
    }

    @objc private func handleReset() {
        tuning = .m1InitialDefaults
        let resetGlass = LKGlobalGlassThemeController.shared.resetToDefault()
        glassTransparencySlider?.value = Float(resetGlass.tintDensity)
        glassTransparencyValueLabel?.text = "\(resetGlass.transparencyPercent)%（色调 \(resetGlass.tintDensityPercent)%）"
        for binding in sliderBindings {
            let val = binding.getter(tuning)
            binding.slider.value = Float(val)
            binding.valueLabel.text = String(format: binding.format, val)
        }
        onTuningChanged(tuning)
    }

    @objc private func handleDone() {
        dismiss(animated: true)
    }
}
