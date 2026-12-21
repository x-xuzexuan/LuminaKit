#if canImport(UIKit)
import UIKit
import PhotosUI
import LuminaCore
import LKGlassKit
import CustomBackdrop
import HostBridge

/// Unified iOS 27 Liquid Glass Settings Panel for LuminaKit (M2+):
/// - Master kill-switch (instant rollback) & independent per-module switches
/// - Embedded global Liquid Glass transparency control (`LKLiquidGlassOpacityControlView`) with live
///   vertically scrollable Personal Profile preview synced to the user's wallpaper, blur, and dimming
/// - 5-page custom photo wallpaper management (`PHPickerViewController`, per-page toggles, blur, Light/Dark dimming,
///   Smart Invert / Dark Veil, appearance override)
/// - Silent-only DM notification preferences (ZERO audio options)
/// - Sanitized host diagnostics & 1-tap reset to defaults.
@MainActor
public final class LuminaSettingsViewController: UIViewController, PHPickerViewControllerDelegate, UISheetPresentationControllerDelegate {
    private let configStore: LuminaConfigStore
    private let wallpaperStore: LKWallpaperStore
    private let diagnosticProvider: () -> LKHostDiagnosticSnapshot

    public var onRequestClose: (() -> Void)?
    /// Fired reliably on BOTH button-close AND interactive swipe-down dismissal of `pageSheet`.
    public var onDidDismiss: (() -> Void)?
    private var hasNotifiedDismiss = false

    private let backdropView = LKBackdropCanvasView()
    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()

    // Floating header
    private let headerSurface = LKGlassSurface(shape: .capsule, style: .clear)
    private let closeButton = LKGlassCircleButton(
        symbolName: "xmark",
        pointSize: 15,
        weight: .bold,
        prominence: .clear,
        accessibilityLabel: "关闭设置"
    )

    // Embedded reusable global transparency + scrollable Personal Profile preview
    private let opacityControl = LKLiquidGlassOpacityControlView()

    // Interactive controls synced to configStore
    private var masterSwitch: UISwitch!
    private var dockSwitch: UISwitch!
    private var dockAutoHideSwitch: UISwitch!
    private var backdropMasterSwitch: UISwitch!

    private var homeBackdropSwitch: UISwitch!
    private var messagesBackdropSwitch: UISwitch!
    private var chatBackdropSwitch: UISwitch!
    private var selfProfileBackdropSwitch: UISwitch!
    private var otherProfileBackdropSwitch: UISwitch!

    private var blurSlider: UISlider!
    private var blurValueLabel: UILabel!
    private var lightDimSlider: UISlider!
    private var lightDimValueLabel: UILabel!
    private var darkDimSlider: UISlider!
    private var darkDimValueLabel: UILabel!

    private var brightStrategySeg: UISegmentedControl!
    private var appearanceSeg: UISegmentedControl!

    private var dmEnabledSwitch: UISwitch!
    private var dmAutoDismissSlider: UISlider!
    private var dmAutoDismissLabel: UILabel!
    private var dmPreviewSwitch: UISwitch!
    private var dmMotionSeg: UISegmentedControl!

    private let wallpaperStatusLabel = UILabel()
    private let diagnosticLabel = UILabel()

    private var isSyncingUI = false

    public init(
        configStore: LuminaConfigStore,
        wallpaperStore: LKWallpaperStore = .shared,
        diagnosticProvider: @escaping () -> LKHostDiagnosticSnapshot = { LKHostLifecycleObserver.shared.diagnosticSnapshot }
    ) {
        self.configStore = configStore
        self.wallpaperStore = wallpaperStore
        self.diagnosticProvider = diagnosticProvider
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .pageSheet
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        setupBaseLayout()
        buildHeaderBar()
        buildModulesSection()
        buildGlobalGlassSection()
        buildBackdropSection()
        buildDMNotificationSection()
        buildDiagnosticsAndResetSection()
        registerObservers()

        Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await self.wallpaperStore.loadSavedIfNeeded()
            self.syncAllUIFromState()
        }
        syncAllUIFromState()
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        hasNotifiedDismiss = false
        if presentationController?.delegate == nil {
            presentationController?.delegate = self
        }
    }

    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || presentingViewController == nil || navigationController?.isBeingDismissed == true {
            notifyDismissIfNeeded()
        }
    }

    public func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        notifyDismissIfNeeded()
    }

    private func notifyDismissIfNeeded() {
        guard !hasNotifiedDismiss else { return }
        hasNotifiedDismiss = true
        onDidDismiss?()
    }

    // MARK: - Base Layout

    private func setupBaseLayout() {
        view.backgroundColor = .systemBackground

        backdropView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(backdropView)
        NSLayoutConstraint.activate([
            backdropView.topAnchor.constraint(equalTo: view.topAnchor),
            backdropView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdropView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            backdropView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        scrollView.contentInsetAdjustmentBehavior = .always
        view.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        contentStack.axis = .vertical
        contentStack.spacing = 14
        contentStack.alignment = .fill
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(contentStack)
        NSLayoutConstraint.activate([
            contentStack.topAnchor.constraint(equalTo: scrollView.topAnchor, constant: 72),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor, constant: 16),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor, constant: -16),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor, constant: -36),
            contentStack.widthAnchor.constraint(equalTo: scrollView.widthAnchor, constant: -32),
        ])
    }

    private func buildHeaderBar() {
        headerSurface.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(headerSurface)

        let titleStack = UIStackView()
        titleStack.axis = .vertical
        titleStack.spacing = 1
        titleStack.translatesAutoresizingMaskIntoConstraints = false

        let titleLabel = UILabel()
        titleLabel.text = "LuminaKit 设置"
        titleLabel.font = .systemFont(ofSize: 16, weight: .bold)

        let subLabel = UILabel()
        subLabel.text = "\(LuminaVersion.semanticVersion) · 原创 Clean-Room · 全程零音频"
        subLabel.font = .systemFont(ofSize: 11, weight: .medium)
        subLabel.textColor = .secondaryLabel

        titleStack.addArrangedSubview(titleLabel)
        titleStack.addArrangedSubview(subLabel)
        headerSurface.contentView.addSubview(titleStack)

        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.onTap = { [weak self] in
            guard let self else { return }
            if let onRequestClose = self.onRequestClose {
                onRequestClose()
            } else {
                self.dismiss(animated: true)
            }
        }
        view.addSubview(closeButton)

        NSLayoutConstraint.activate([
            headerSurface.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10),
            headerSurface.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            headerSurface.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -10),
            headerSurface.heightAnchor.constraint(equalToConstant: 46),

            titleStack.leadingAnchor.constraint(equalTo: headerSurface.contentView.leadingAnchor, constant: 16),
            titleStack.trailingAnchor.constraint(equalTo: headerSurface.contentView.trailingAnchor, constant: -12),
            titleStack.centerYAnchor.constraint(equalTo: headerSurface.contentView.centerYAnchor),

            closeButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            closeButton.centerYAnchor.constraint(equalTo: headerSurface.centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 44),
            closeButton.heightAnchor.constraint(equalToConstant: 44),
        ])
    }

    // MARK: - Section 1: Master & Module Switches

    private func buildModulesSection() {
        let (card, body) = makeSectionCard(
            title: "1. 模块总控与安全回滚",
            subtitle: "关闭总开关或任一模块都会立即卸载对应覆盖层并还原宿主原生视图，无需重启 App。"
        )

        let (mRow, mSw) = makeSwitchRow("启用 LuminaKit 总开关") { [weak self] isOn in
            self?.mutateConfig { $0.masterEnabled = isOn }
        }
        masterSwitch = mSw
        body.addArrangedSubview(mRow)

        let (dRow, dSw) = makeSwitchRow("液态玻璃悬浮底栏（M2 已就绪）") { [weak self] isOn in
            self?.mutateConfig { $0.glassDockEnabled = isOn }
        }
        dockSwitch = dSw
        body.addArrangedSubview(dRow)

        let (hRow, hSw) = makeSwitchRow("列表滚动时自动收起底栏") { [weak self] isOn in
            self?.mutateConfig { $0.dockAutoHideOnScroll = isOn }
        }
        dockAutoHideSwitch = hSw
        body.addArrangedSubview(hRow)

        let (bRow, bSw) = makeSwitchRow("自定义相册壁纸总开关（M2 已就绪）") { [weak self] isOn in
            self?.mutateConfig { $0.backdropMasterEnabled = isOn }
        }
        backdropMasterSwitch = bSw
        body.addArrangedSubview(bRow)

        let roadmapNote = UILabel()
        roadmapNote.font = .systemFont(ofSize: 12, weight: .regular)
        roadmapNote.textColor = .secondaryLabel
        roadmapNote.numberOfLines = 0
        #if ENABLE_RECALL_VAULT
        roadmapNote.text = "后续阶段模块：消息页分组卡片（M3）、私信聊天与悬浮弹窗接入（M4）、个人主页（M5）、类 X 首页（M6）、本地防撤回（M7，默认关闭）。"
        #else
        roadmapNote.text = "后续阶段模块：消息页分组卡片（M3）、私信聊天与悬浮弹窗接入（M4）、个人主页（M5）、类 X 首页（M6）。本地防撤回模块（M7）已在当前版本编译期完全剔除。"
        #endif
        body.addArrangedSubview(roadmapNote)

        contentStack.addArrangedSubview(card)
    }

    // MARK: - Section 2: Global Liquid Glass Transparency + Live Scrollable Profile Preview

    private func buildGlobalGlassSection() {
        let (card, body) = makeSectionCard(
            title: "2. 全局液态玻璃透明度",
            subtitle: "持久 .clear 基底连续调节（无松手闪屏），全局同步作用于底栏、壁纸层、设置、后续消息/聊天/主页/首页与弹窗。"
        )

        opacityControl.onTransparencyChanged = { [weak self] updated in
            guard let self, !self.isSyncingUI else { return }
            if !LKGlobalGlassThemeController.shared.isInteracting {
                self.configStore.update { $0.glassMaterial = updated }
            }
        }
        body.addArrangedSubview(opacityControl)
        contentStack.addArrangedSubview(card)
    }

    // MARK: - Section 3: 5-Page Custom Photo Wallpaper

    private func buildBackdropSection() {
        let (card, body) = makeSectionCard(
            title: "3. 个性化背景壁纸（5 页独立作用域）",
            subtitle: "仅存于本机沙箱（不备份至 iCloud）；未选择壁纸时自动保持宿主默认背景。背景层永不拦截触摸。"
        )

        let pickBtn = LKGlassPillButton(title: "从相册选壁纸", symbolName: "photo.on.rectangle.angled", prominence: .prominent)
        pickBtn.heightAnchor.constraint(equalToConstant: 40).isActive = true
        pickBtn.onTap = { [weak self] in self?.presentPhotoPicker() }

        let clearBtn = LKGlassPillButton(title: "恢复默认背景", symbolName: "arrow.counterclockwise", prominence: .clear)
        clearBtn.heightAnchor.constraint(equalToConstant: 40).isActive = true
        clearBtn.onTap = { [weak self] in
            self?.wallpaperStore.clearWallpaper()
            self?.syncAllUIFromState()
        }

        let photoRow = UIStackView(arrangedSubviews: [pickBtn, clearBtn])
        photoRow.axis = .horizontal
        photoRow.spacing = 10
        photoRow.distribution = .fillEqually
        body.addArrangedSubview(photoRow)

        wallpaperStatusLabel.font = .systemFont(ofSize: 12, weight: .medium)
        wallpaperStatusLabel.textColor = .secondaryLabel
        wallpaperStatusLabel.numberOfLines = 0
        body.addArrangedSubview(wallpaperStatusLabel)

        let (homeR, homeS) = makeSwitchRow("作用于：推荐首页") { [weak self] v in self?.mutateConfig { $0.backdrop.homeEnabled = v } }
        let (msgR, msgS) = makeSwitchRow("作用于：消息页") { [weak self] v in self?.mutateConfig { $0.backdrop.messagesEnabled = v } }
        let (chatR, chatS) = makeSwitchRow("作用于：私信聊天页") { [weak self] v in self?.mutateConfig { $0.backdrop.chatRoomEnabled = v } }
        let (selfR, selfS) = makeSwitchRow("作用于：个人主页") { [weak self] v in self?.mutateConfig { $0.backdrop.profileEnabled = v } }
        let (otherR, otherS) = makeSwitchRow("作用于：他人主页（仅壁纸与自适应玻璃）") { [weak self] v in self?.mutateConfig { $0.backdrop.profileOtherEnabled = v } }
        homeBackdropSwitch = homeS
        messagesBackdropSwitch = msgS
        chatBackdropSwitch = chatS
        selfProfileBackdropSwitch = selfS
        otherProfileBackdropSwitch = otherS

        for row in [homeR, msgR, chatR, selfR, otherR] {
            body.addArrangedSubview(row)
        }

        let (blurRow, bSlider, bLabel) = makeSliderRow(title: "壁纸模糊度", min: 0, max: 32) { [weak self] val, commit in
            guard let self else { return }
            self.blurValueLabel.text = String(format: "%.0f pt", val)
            if commit {
                self.mutateConfig { $0.backdrop.blurRadius = Double(val) }
            } else {
                self.syncBackdropPreviewOnly(blurRadius: Double(val))
            }
        }
        blurSlider = bSlider
        blurValueLabel = bLabel
        body.addArrangedSubview(blurRow)

        let (lightRow, lSlider, lLabel) = makeSliderRow(title: "浅色模式暗化强度", min: 0, max: 0.65) { [weak self] val, commit in
            guard let self else { return }
            self.lightDimValueLabel.text = String(format: "%.0f%%", val * 100)
            if commit {
                self.mutateConfig { $0.backdrop.lightModeDimming = Double(val) }
            } else {
                self.syncBackdropPreviewOnly(lightDimming: Double(val))
            }
        }
        lightDimSlider = lSlider
        lightDimValueLabel = lLabel
        body.addArrangedSubview(lightRow)

        let (darkRow, dSlider, dLabel) = makeSliderRow(title: "深色模式暗化强度", min: 0, max: 0.85) { [weak self] val, commit in
            guard let self else { return }
            self.darkDimValueLabel.text = String(format: "%.0f%%", val * 100)
            if commit {
                self.mutateConfig { $0.backdrop.darkModeDimming = Double(val) }
            } else {
                self.syncBackdropPreviewOnly(darkDimming: Double(val))
            }
        }
        darkDimSlider = dSlider
        darkDimValueLabel = dLabel
        body.addArrangedSubview(darkRow)

        brightStrategySeg = UISegmentedControl(items: ["智能反色（默认）", "暗化护眼"])
        brightStrategySeg.addAction(UIAction { [weak self] _ in
            guard let self, !self.isSyncingUI else { return }
            let strategy: MainPageBrightWallpaperStrategy = (self.brightStrategySeg.selectedSegmentIndex == 0) ? .smartInvert : .darkVeil
            self.mutateConfig { $0.mainPageBrightWallpaperStrategy = strategy }
        }, for: .valueChanged)
        body.addArrangedSubview(makeLabeledControl("三主页面亮壁纸文字策略（聊天页固定按浅深规则）", control: brightStrategySeg))

        appearanceSeg = UISegmentedControl(items: ["跟随系统", "浅色模式", "深色模式"])
        appearanceSeg.addAction(UIAction { [weak self] _ in
            guard let self, !self.isSyncingUI else { return }
            let modes: [AppearanceMode] = [.system, .light, .dark]
            self.mutateConfig { $0.appearanceMode = modes[self.appearanceSeg.selectedSegmentIndex] }
        }, for: .valueChanged)
        body.addArrangedSubview(makeLabeledControl("外观模式覆盖（实时切换浅/深）", control: appearanceSeg))

        contentStack.addArrangedSubview(card)
    }

    // MARK: - Section 4: Silent DM Notification Preferences (Zero Audio)

    private func buildDMNotificationSection() {
        let (card, body) = makeSectionCard(
            title: "4. 私信悬浮弹窗（全程静音）",
            subtitle: "仅在抖音前台且处于安全白名单页面时生效；不产生已读回执，不播放任何提示音或音效。"
        )

        let (eRow, eSw) = makeSwitchRow("启用应用内私信悬浮弹窗（M4 接入宿主事件）") { [weak self] v in
            self?.mutateConfig { $0.dmNotification.enabled = v }
        }
        dmEnabledSwitch = eSw
        body.addArrangedSubview(eRow)

        let (dRow, dSlider, dLabel) = makeSliderRow(
            title: "自动收起时长",
            min: Float(DMNotificationSettings.minAutoDismissSeconds),
            max: Float(DMNotificationSettings.maxAutoDismissSeconds)
        ) { [weak self] val, commit in
            guard let self else { return }
            let rounded = (Double(val) * 2.0).rounded() / 2.0
            self.dmAutoDismissLabel.text = String(format: "%.1f s", rounded)
            if commit {
                self.mutateConfig { $0.dmNotification.autoDismissSeconds = rounded }
            }
        }
        dmAutoDismissSlider = dSlider
        dmAutoDismissLabel = dLabel
        body.addArrangedSubview(dRow)

        let (pRow, pSw) = makeSwitchRow("显示消息摘要（关闭则显示“收到一条新私信”）") { [weak self] v in
            self?.mutateConfig { $0.dmNotification.showMessagePreview = v }
        }
        dmPreviewSwitch = pSw
        body.addArrangedSubview(pRow)

        dmMotionSeg = UISegmentedControl(items: ["标准流体动效", "减弱动效"])
        dmMotionSeg.addAction(UIAction { [weak self] _ in
            guard let self, !self.isSyncingUI else { return }
            let intensity: MotionIntensity = (self.dmMotionSeg.selectedSegmentIndex == 0) ? .standard : .reduced
            self.mutateConfig { $0.dmNotification.motionIntensity = intensity }
        }, for: .valueChanged)
        body.addArrangedSubview(makeLabeledControl("动效强度（同时遵守系统减弱动态效果）", control: dmMotionSeg))

        contentStack.addArrangedSubview(card)
    }

    // MARK: - Section 5: Host Diagnostics & Reset

    private func buildDiagnosticsAndResetSection() {
        let (card, body) = makeSectionCard(
            title: "5. 宿主诊断与恢复默认",
            subtitle: "诊断信息仅包含公开 UIKit 类名与作用域状态，不含任何账号或聊天隐私数据。"
        )

        diagnosticLabel.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        diagnosticLabel.textColor = .secondaryLabel
        diagnosticLabel.numberOfLines = 0
        body.addArrangedSubview(diagnosticLabel)

        let copyBtn = LKGlassPillButton(title: "复制诊断报告", symbolName: "doc.on.doc", prominence: .clear)
        copyBtn.heightAnchor.constraint(equalToConstant: 40).isActive = true
        copyBtn.onTap = { [weak self] in
            guard let self else { return }
            UIPasteboard.general.string = self.diagnosticProvider().formattedReport()
            self.diagnosticLabel.text = self.diagnosticProvider().formattedReport() + "\n\n✓ 已复制到剪贴板"
        }

        let resetBtn = LKGlassPillButton(title: "恢复全部默认", symbolName: "trash", prominence: .clear)
        resetBtn.heightAnchor.constraint(equalToConstant: 40).isActive = true
        resetBtn.onTap = { [weak self] in
            self?.confirmResetAllDefaults()
        }

        let btnRow = UIStackView(arrangedSubviews: [copyBtn, resetBtn])
        btnRow.axis = .horizontal
        btnRow.spacing = 10
        btnRow.distribution = .fillEqually
        body.addArrangedSubview(btnRow)

        contentStack.addArrangedSubview(card)
    }

    // MARK: - Photo Picker & Reset

    private func presentPhotoPicker() {
        var cfg = PHPickerConfiguration()
        cfg.filter = .images
        cfg.selectionLimit = 1
        let picker = PHPickerViewController(configuration: cfg)
        picker.delegate = self
        present(picker, animated: true)
    }

    public func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let provider = results.first?.itemProvider,
              provider.hasItemConformingToTypeIdentifier("public.image") else { return }
        provider.loadDataRepresentation(forTypeIdentifier: "public.image") { [weak self] data, _ in
            guard let data else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                let scale = self.view.window?.windowScene?.screen.scale ?? 3.0
                let maxDim = max(self.view.bounds.width, self.view.bounds.height) * scale
                _ = await self.wallpaperStore.importPhoto(data: data, maxPixelDimension: max(1600, maxDim))
                self.syncAllUIFromState()
            }
        }
    }

    private func confirmResetAllDefaults() {
        let alert = UIAlertController(
            title: "恢复全部默认设置？",
            message: "将重置所有功能开关、全局液态玻璃透明度（90%）并清除本机保存的自定义壁纸。",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "恢复默认", style: .destructive) { [weak self] _ in
            guard let self else { return }
            self.wallpaperStore.clearWallpaper()
            _ = self.configStore.resetToDefaults()
            LKGlobalGlassThemeController.shared.resetToDefault()
            self.syncAllUIFromState()
        })
        present(alert, animated: true)
    }

    // MARK: - State Synchronization

    private func mutateConfig(_ block: (inout LuminaConfig) -> Void) {
        guard !isSyncingUI else { return }
        configStore.update(block)
        syncAllUIFromState()
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        hasNotifiedDismiss = false
        if presentationController?.delegate == nil {
            presentationController?.delegate = self
        }
    }

    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || presentingViewController == nil || navigationController?.isBeingDismissed == true {
            notifyDismissIfNeeded()
        }
    }

    public func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        notifyDismissIfNeeded()
    }

    private func notifyDismissIfNeeded() {
        guard !hasNotifiedDismiss else { return }
        hasNotifiedDismiss = true
        onDidDismiss?()
    }

    private func registerObservers() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWallpaperDidChange),
            name: LKWallpaperStore.didChangeNotification,
            object: wallpaperStore
        )
        if #available(iOS 17.0, *) {
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: LuminaSettingsViewController, _) in
                self.syncBackdropPreviewOnly()
            }
        }
    }

    @objc private func handleWallpaperDidChange() {
        syncAllUIFromState()
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        hasNotifiedDismiss = false
        if presentationController?.delegate == nil {
            presentationController?.delegate = self
        }
    }

    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || presentingViewController == nil || navigationController?.isBeingDismissed == true {
            notifyDismissIfNeeded()
        }
    }

    public func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        notifyDismissIfNeeded()
    }

    private func notifyDismissIfNeeded() {
        guard !hasNotifiedDismiss else { return }
        hasNotifiedDismiss = true
        onDidDismiss?()
    }

    private func resolvedStyle(for mode: AppearanceMode) -> ResolvedInterfaceStyle {
        switch mode {
        case .light: return .light
        case .dark: return .dark
        case .system:
            return traitCollection.userInterfaceStyle == .light ? .light : .dark
        }
    }

    private func syncAllUIFromState() {
        let cfg = configStore.config
        isSyncingUI = true

        switch cfg.appearanceMode {
        case .system: overrideUserInterfaceStyle = .unspecified
        case .light: overrideUserInterfaceStyle = .light
        case .dark: overrideUserInterfaceStyle = .dark
        }

        masterSwitch.isOn = cfg.masterEnabled
        dockSwitch.isOn = cfg.glassDockEnabled
        dockAutoHideSwitch.isOn = cfg.dockAutoHideOnScroll
        backdropMasterSwitch.isOn = cfg.backdropMasterEnabled

        homeBackdropSwitch.isOn = cfg.backdrop.homeEnabled
        messagesBackdropSwitch.isOn = cfg.backdrop.messagesEnabled
        chatBackdropSwitch.isOn = cfg.backdrop.chatRoomEnabled
        selfProfileBackdropSwitch.isOn = cfg.backdrop.profileEnabled
        otherProfileBackdropSwitch.isOn = cfg.backdrop.profileOtherEnabled

        blurSlider.value = Float(cfg.backdrop.blurRadius)
        blurValueLabel.text = String(format: "%.0f pt", cfg.backdrop.blurRadius)

        lightDimSlider.value = Float(cfg.backdrop.lightModeDimming)
        lightDimValueLabel.text = String(format: "%.0f%%", cfg.backdrop.lightModeDimming * 100)

        darkDimSlider.value = Float(cfg.backdrop.darkModeDimming)
        darkDimValueLabel.text = String(format: "%.0f%%", cfg.backdrop.darkModeDimming * 100)

        brightStrategySeg.selectedSegmentIndex = (cfg.mainPageBrightWallpaperStrategy == .smartInvert) ? 0 : 1
        switch cfg.appearanceMode {
        case .system: appearanceSeg.selectedSegmentIndex = 0
        case .light: appearanceSeg.selectedSegmentIndex = 1
        case .dark: appearanceSeg.selectedSegmentIndex = 2
        }

        dmEnabledSwitch.isOn = cfg.dmNotification.enabled
        dmAutoDismissSlider.value = Float(cfg.dmNotification.autoDismissSeconds)
        dmAutoDismissLabel.text = String(format: "%.1f s", cfg.dmNotification.autoDismissSeconds)
        dmPreviewSwitch.isOn = cfg.dmNotification.showMessagePreview
        dmMotionSeg.selectedSegmentIndex = (cfg.dmNotification.motionIntensity == .standard) ? 0 : 1

        if LKGlobalGlassThemeController.shared.transparencyPercent != cfg.glassMaterial.transparencyPercent {
            LKGlobalGlassThemeController.shared.setTransparency(cfg.glassMaterial.transparency)
        }

        isSyncingUI = false

        syncBackdropPreviewOnly()
        diagnosticLabel.text = diagnosticProvider().formattedReport()
    }

    private func syncBackdropPreviewOnly(
        blurRadius: Double? = nil,
        lightDimming: Double? = nil,
        darkDimming: Double? = nil
    ) {
        let cfg = configStore.config
        let style = resolvedStyle(for: cfg.appearanceMode)
        let effBlur = min(max((blurRadius ?? cfg.backdrop.blurRadius) / 32.0, 0.0), 1.0)
        let effDim: Double = (style == .light)
            ? (lightDimming ?? cfg.backdrop.lightModeDimming)
            : (darkDimming ?? cfg.backdrop.darkModeDimming)

        let image = wallpaperStore.currentImage
        let rawZones = wallpaperStore.sampledZones ?? LKBackdropFallbackPalette.darkAurora.estimatedZones
        let params = LKBackdropRenderParameters(
            hasCustomImage: image != nil,
            fallbackPalette: style == .dark ? .darkAurora : .splitContrast,
            blurStrength: effBlur,
            dimmingStrength: effDim,
            rawZoneLuminance: rawZones
        )

        backdropView.applySnapshot(image: image, parameters: params)
        opacityControl.updateBackdrop(image: image, parameters: params)

        if let zones = wallpaperStore.sampledZones {
            let eff = params.effectiveZoneLuminance
            wallpaperStatusLabel.text = String(
                format: "当前壁纸：已导入自定义相册壁纸 ｜ 有效分区亮度 顶%.2f / 中%.2f / 底%.2f（原图 %.2f）",
                eff.topChrome, eff.middleContent, eff.bottomDock, zones.middleContent
            )
        } else {
            wallpaperStatusLabel.text = "当前壁纸：未设置（宿主页面保持默认背景；预览窗使用自适应示例画布）"
        }
    }

    // MARK: - Clean UI Builders

    private func makeSectionCard(title: String, subtitle: String) -> (LKGlassSurface, UIStackView) {
        let surface = LKGlassSurface(shape: .rounded(24), style: .clear)
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 12
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false

        let tLbl = UILabel()
        tLbl.text = title
        tLbl.font = .systemFont(ofSize: 15.5, weight: .bold)
        tLbl.numberOfLines = 0

        let sLbl = UILabel()
        sLbl.text = subtitle
        sLbl.font = .systemFont(ofSize: 12, weight: .regular)
        sLbl.textColor = .secondaryLabel
        sLbl.numberOfLines = 0

        stack.addArrangedSubview(tLbl)
        stack.addArrangedSubview(sLbl)

        surface.contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: surface.contentView.topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: surface.contentView.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: surface.contentView.trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(equalTo: surface.contentView.bottomAnchor, constant: -14),
        ])
        return (surface, stack)
    }

    private func makeSwitchRow(_ title: String, onChange: @escaping (Bool) -> Void) -> (UIView, UISwitch) {
        let container = UIView()
        container.translatesAutoresizingMaskIntoConstraints = false

        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = title
        label.font = .systemFont(ofSize: 13.5, weight: .medium)
        label.numberOfLines = 0
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let toggle = UISwitch()
        toggle.translatesAutoresizingMaskIntoConstraints = false
        toggle.setContentHuggingPriority(.required, for: .horizontal)
        toggle.setContentCompressionResistancePriority(.required, for: .horizontal)
        toggle.addAction(UIAction { [weak toggle] _ in
            guard let toggle else { return }
            onChange(toggle.isOn)
        }, for: .valueChanged)

        container.addSubview(label)
        container.addSubview(toggle)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            label.topAnchor.constraint(greaterThanOrEqualTo: container.topAnchor, constant: 2),
            label.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor, constant: -2),
            label.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: toggle.leadingAnchor, constant: -12),

            toggle.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            toggle.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            toggle.topAnchor.constraint(greaterThanOrEqualTo: container.topAnchor, constant: 2),
            toggle.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor, constant: -2),
            container.heightAnchor.constraint(greaterThanOrEqualToConstant: 36),
        ])
        return (container, toggle)
    }

    private func makeSliderRow(
        title: String,
        min: Float,
        max: Float,
        onChange: @escaping (Float, Bool) -> Void
    ) -> (UIStackView, UISlider, UILabel) {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 4

        let header = UIStackView()
        header.axis = .horizontal
        header.distribution = .equalSpacing

        let tLbl = UILabel()
        tLbl.text = title
        tLbl.font = .systemFont(ofSize: 13, weight: .semibold)

        let vLbl = UILabel()
        vLbl.font = .monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold)
        vLbl.textColor = .secondaryLabel

        header.addArrangedSubview(tLbl)
        header.addArrangedSubview(vLbl)

        let slider = UISlider()
        slider.minimumValue = min
        slider.maximumValue = max
        slider.addAction(UIAction { [weak slider] _ in
            guard let slider else { return }
            onChange(slider.value, false)
        }, for: .valueChanged)
        slider.addAction(UIAction { [weak slider] _ in
            guard let slider else { return }
            onChange(slider.value, true)
        }, for: [.touchUpInside, .touchUpOutside, .touchCancel])

        stack.addArrangedSubview(header)
        stack.addArrangedSubview(slider)
        return (stack, slider, vLbl)
    }

    private func makeLabeledControl(_ title: String, control: UIView) -> UIStackView {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 6
        let lbl = UILabel()
        lbl.text = title
        lbl.font = .systemFont(ofSize: 13, weight: .semibold)
        lbl.numberOfLines = 0
        stack.addArrangedSubview(lbl)
        stack.addArrangedSubview(control)
        return stack
    }
}
#endif
