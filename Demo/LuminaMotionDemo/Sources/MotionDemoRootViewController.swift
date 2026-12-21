import UIKit
import PhotosUI
import LuminaCore
import LKGlassKit
import HostBridge
import CustomBackdrop
import LiquidGlassDock
import LuminaSettingsUI
import FloatingDMNotification
import ChatRoomCanvas

/// Standalone M1.1 Interactive Animation & Liquid Glass Verification Workbench.
/// - Pure native iOS 27 Liquid Glass (`.clear` default + `.regular` comparison, zero inner wireframe)
/// - Real underdamped spring arrival bounce (tunable damping)
/// - Custom user photo wallpaper picker (`PHPickerViewController`) with real per-zone luminance sampling
/// - Strictly aligned right-edge UISwitch rows (zero overflow) & window-level Dark/Light live switching.
/// Zero host Douyin hooks and 100% Zero-Audio.
@MainActor
public final class MotionDemoRootViewController: UIViewController, PHPickerViewControllerDelegate {
    private let backdropView = DemoCanvasBackdropView()
    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()
    private let telemetryHUD = PerformanceTelemetryHUDView()

    // Section cards (updated live when glass style or tier changes)
    private var sectionSurfaces: [LKGlassSurface] = []
    private let statusSurface = LKGlassSurface(shape: .rounded(22), style: .clear)
    private let statusTitleLabel = UILabel()
    private let statusDetailLabel = UILabel()
    private let queueStateLabel = UILabel()

    // Interactive playgrounds
    private var demoCircleButtons: [LKGlassCircleButton] = []
    private var demoPillButtons: [LKGlassPillButton] = []
    private let globalGlassOpacityControl = LKLiquidGlassOpacityControlView()
    private let unreadBadge = LKSolidRedBadge()
    private let tapCounterLabel = UILabel()
    private let wallpaperInfoLabel = UILabel()
    private let accessibilityStatusLabel = UILabel()

    // Coordinators
    private let demoConfigStore = LuminaConfigStore()
    private let demoDockPreview = LKLiquidGlassDockView()
    private var isDemoDockVisible = false
    private let notificationCoordinator = DMNotificationCoordinator(
        tuning: .m1InitialDefaults,
        mountMode: .hostOverlay
    )
    private let floatingChatTransition = LKFloatingChatTransition()

    // State
    private var tuning: MotionTuningParameters = .m1InitialDefaults
    private var backdropPreset: DemoBackdropPreset = .darkAurora
    private var appearanceMode: AppearanceMode = .system
    private var mountMode: NotificationMountMode = .hostOverlay
    private var glassStyle: LKGlassStyleVariant = .clear
    private var samplingHealthy: Bool = true
    private var forceTier2Buttons: Bool = false
    private var reduceMotionOverride: Bool = false
    private var showMessagePreview: Bool = true
    private var wallpaperBlurStrength: Double = 0.0
    private var wallpaperDimmingStrength: Double = 0.0
    private var tapCount: Int = 0
    private var sameConvCounter: Int = 1
    private var otherConvIndex: Int = 0
    private var badgeCounter: Int = 2
    private var statusBarPolarity: LKStatusBarPolarity = .lightContent
    private lazy var isResourceBundleLoaded: Bool = (LuminaBundle.locateResourceBundle() != nil)

    public override var preferredStatusBarStyle: UIStatusBarStyle {
        statusBarPolarity.uiStatusBarStyle
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        setupBackdropAndScroll()
        buildStatusCard()
        buildM2PreviewSection()
        buildNotificationControlsSection()
        buildButtonPressPlaygroundSection()
        buildEnvironmentSection()
        wireCoordinators()
        registerAccessibilityObservers()
        loadSavedDemoWallpaperIfPresent()
        refreshAllEnvironment()
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if let window = view.window {
            notificationCoordinator.attach(to: window)
        }
        refreshAllEnvironment()
    }

    private func setupBackdropAndScroll() {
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
        contentStack.spacing = 16
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(contentStack)
        NSLayoutConstraint.activate([
            contentStack.topAnchor.constraint(equalTo: scrollView.topAnchor, constant: 96),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor, constant: 16),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor, constant: -16),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor, constant: -44),
            contentStack.widthAnchor.constraint(equalTo: scrollView.widthAnchor, constant: -32),
        ])

        telemetryHUD.translatesAutoresizingMaskIntoConstraints = false
        telemetryHUD.setRunning(false)
        view.addSubview(telemetryHUD)
        NSLayoutConstraint.activate([
            telemetryHUD.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            telemetryHUD.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -8),
        ])

        demoDockPreview.translatesAutoresizingMaskIntoConstraints = false
        demoDockPreview.isHidden = true
        demoDockPreview.setBadges(friends: 2, messages: 12)
        demoDockPreview.onSelectTab = { [weak self] kind in
            self?.incrementTapCounter(source: "底栏·\(kind.displayTitle)")
        }
        demoDockPreview.onTapSearch = { [weak self] in
            self?.incrementTapCounter(source: "底栏·搜索")
        }
        demoDockPreview.onTapSettings = { [weak self] in
            self?.presentM2UnifiedSettings()
        }
        view.addSubview(demoDockPreview)
        NSLayoutConstraint.activate([
            demoDockPreview.topAnchor.constraint(equalTo: view.topAnchor),
            demoDockPreview.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            demoDockPreview.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            demoDockPreview.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    // MARK: - Section 0: Status Card

    private func buildStatusCard() {
        sectionSurfaces.append(statusSurface)
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false

        statusTitleLabel.font = .systemFont(ofSize: 17.5, weight: .bold)
        statusTitleLabel.text = "LuminaMotionDemo · \(LuminaVersion.semanticVersion) (M2)"

        statusDetailLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        statusDetailLabel.numberOfLines = 0

        queueStateLabel.font = .monospacedSystemFont(ofSize: 12, weight: .semibold)
        queueStateLabel.numberOfLines = 0
        queueStateLabel.text = "队列状态：Idle | 等待队列：0 | 全程零音频"

        stack.addArrangedSubview(statusTitleLabel)
        stack.addArrangedSubview(statusDetailLabel)
        stack.addArrangedSubview(queueStateLabel)

        statusSurface.contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: statusSurface.contentView.topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: statusSurface.contentView.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: statusSurface.contentView.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: statusSurface.contentView.bottomAnchor, constant: -14),
        ])
        contentStack.addArrangedSubview(statusSurface)
    }

    // MARK: - Section 0.5: M2 Dock & Unified Settings Live Preview

    private func buildM2PreviewSection() {
        let (card, body) = makeSectionCard(
            title: "M2. 悬浮液态玻璃底栏 & 统一设置面板",
            subtitle: "可直接在本 Demo 预览 M2 生产级悬浮底栏（含动态未读红标、独立搜索圆钮、功能入口）与统一设置面板；注入抖音时由 LuminaKit.dylib 自动挂载。"
        )
        let row = makeHorizontalRow([
            makeActionPill(title: "开关悬浮底栏", symbol: "dock.rectangle", prominence: .prominent) { [weak self] in
                guard let self else { return }
                self.isDemoDockVisible.toggle()
                self.demoDockPreview.isHidden = !self.isDemoDockVisible
                self.demoDockPreview.setScrollHidden(false, animated: true)
                self.scrollView.contentInset.bottom = self.isDemoDockVisible ? 120 : 0
            },
            makeActionPill(title: "打开统一设置", symbol: "slider.horizontal.below.square.filled.and.square", prominence: .clear) { [weak self] in
                self?.presentM2UnifiedSettings()
            },
        ])
        body.addArrangedSubview(row)
        contentStack.addArrangedSubview(card)
    }

    private func presentM2UnifiedSettings() {
        let settingsVC = LuminaSettingsViewController(
            configStore: demoConfigStore,
            wallpaperStore: .shared,
            diagnosticProvider: { [weak self] in
                LKHostDiagnosticSnapshot(
                    activeScope: .other,
                    topViewControllerClass: "MotionDemoRootViewController (Sandbox)",
                    tabBarAdapterSummary: "Demo 独立沙箱模式（宿主 Hook 已自动隔离关闭）",
                    detectedTabLabels: ["首页", "朋友", "消息", "我"],
                    selectedTab: self?.demoDockPreview.selectedTab,
                    friendsUnreadCount: 2,
                    messagesUnreadCount: 12,
                    isHostHookInstalled: false
                )
            }
        )
        if let sheet = settingsVC.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        present(settingsVC, animated: true)
    }

    // MARK: - Section 1: Floating DM Notification Morph Triggers

    private func buildNotificationControlsSection() {
        let (card, body) = makeSectionCard(
            title: "1. 悬浮私信通知形变 & 悬浮聊天窗",
            subtitle: "已升级 iOS 27 原生同款整体 Transform 双弹簧（玻璃/头像/文字同步放大缩小、零折行、首尾失焦对焦、居中灵动岛回弹）。"
        )

        let row1 = makeHorizontalRow([
            makeActionPill(title: "触发通知弹出", symbol: "bell.badge.fill", prominence: .prominent) { [weak self] in
                self?.triggerPrimaryPopIn()
            },
            makeActionPill(title: "同会话刷新", symbol: "arrow.triangle.2.circlepath", prominence: .regular) { [weak self] in
                self?.triggerSameConversationRefresh()
            },
        ])

        let row2 = makeHorizontalRow([
            makeActionPill(title: "不同会话队列", symbol: "tray.full.fill", prominence: .regular) { [weak self] in
                self?.triggerDifferentConversationArrival()
            },
            makeActionPill(title: "触发收起", symbol: "arrow.up.to.line", prominence: .regular) { [weak self] in
                self?.notificationCoordinator.triggerManualDismiss(advanceQueue: false)
            },
        ])

        let row3 = makeHorizontalRow([
            makeActionPill(title: "中途打断连击", symbol: "bolt.fill", prominence: .regular) { [weak self] in
                self?.runMidFlightInterruptStress()
            },
            makeActionPill(title: "调校参数面板", symbol: "slider.horizontal.3", prominence: .clear) { [weak self] in
                self?.presentTuningDrawer()
            },
        ])

        body.addArrangedSubview(row1)
        body.addArrangedSubview(row2)
        body.addArrangedSubview(row3)
        contentStack.addArrangedSubview(card)
    }

    // MARK: - Section 2: Apple-Native Button Press Playground

    private func buildButtonPressPlaygroundSection() {
        let (card, body) = makeSectionCard(
            title: "2. 液态玻璃按钮按压体验（Tier 1 原生 XOR Tier 2 降级）",
            subtitle: "对比真机 iOS 27 原生交互玻璃与 Tier 2 降级向外鼓胀；按住滑出热区应回弹且计数不增加。"
        )

        let tierControl = UISegmentedControl(items: ["Tier 1 原生玻璃", "Tier 2 自绘降级 (1.35x)"])
        tierControl.selectedSegmentIndex = 0
        tierControl.addAction(UIAction { [weak self, weak tierControl] _ in
            guard let self, let tierControl else { return }
            self.forceTier2Buttons = (tierControl.selectedSegmentIndex == 1)
            self.refreshAllEnvironment()
        }, for: .valueChanged)
        body.addArrangedSubview(tierControl)

        let container = LKGlassContainerView(spacing: 12)
        container.translatesAutoresizingMaskIntoConstraints = false
        container.heightAnchor.constraint(equalToConstant: 52).isActive = true

        let circleStack = UIStackView()
        circleStack.axis = .horizontal
        circleStack.alignment = .center
        circleStack.distribution = .equalSpacing
        circleStack.translatesAutoresizingMaskIntoConstraints = false

        let symbols = ["chevron.backward", "magnifyingglass", "line.3.horizontal", "plus", "bell", "tshirt"]
        for symbol in symbols {
            let btn = LKGlassCircleButton(symbolName: symbol, pointSize: 17, weight: .semibold, prominence: .clear)
            btn.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                btn.widthAnchor.constraint(equalToConstant: 44),
                btn.heightAnchor.constraint(equalToConstant: 44),
            ])
            btn.onTap = { [weak self] in
                self?.incrementTapCounter(source: symbol)
            }
            if symbol == "bell" {
                unreadBadge.translatesAutoresizingMaskIntoConstraints = false
                unreadBadge.setCount(badgeCounter)
                btn.addSubview(unreadBadge)
                NSLayoutConstraint.activate([
                    unreadBadge.topAnchor.constraint(equalTo: btn.topAnchor, constant: -4),
                    unreadBadge.trailingAnchor.constraint(equalTo: btn.trailingAnchor, constant: 4),
                ])
            }
            demoCircleButtons.append(btn)
            circleStack.addArrangedSubview(btn)
        }

        container.contentView.addSubview(circleStack)
        NSLayoutConstraint.activate([
            circleStack.topAnchor.constraint(equalTo: container.contentView.topAnchor, constant: 4),
            circleStack.leadingAnchor.constraint(equalTo: container.contentView.leadingAnchor, constant: 4),
            circleStack.trailingAnchor.constraint(equalTo: container.contentView.trailingAnchor, constant: -4),
            circleStack.bottomAnchor.constraint(equalTo: container.contentView.bottomAnchor, constant: -4),
        ])
        body.addArrangedSubview(container)

        // Two-column rows so capsule titles stay crisp single-line without awkward wrapping.
        let pillRow1 = makeHorizontalRow([
            makePlaygroundPill(title: "添加好友", symbol: "person.badge.plus"),
            makePlaygroundPill(title: "全屏观看", symbol: "rectangle.expand.vertical"),
        ])
        let pillRow2 = makeHorizontalRow([
            makePlaygroundPill(title: "新访客", symbol: "sparkles"),
            makePlaygroundPill(title: "功能设置", symbol: "square.grid.2x2"),
        ])
        body.addArrangedSubview(pillRow1)
        body.addArrangedSubview(pillRow2)

        let counterRow = UIStackView()
        counterRow.axis = .horizontal
        counterRow.alignment = .center
        counterRow.spacing = 8

        tapCounterLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        tapCounterLabel.numberOfLines = 1
        tapCounterLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tapCounterLabel.text = "有效单次触发计数：0（防连点 & 拖出取消）"

        let resetBtn = UIButton(type: .system)
        resetBtn.setTitle("归零", for: .normal)
        resetBtn.setContentHuggingPriority(.required, for: .horizontal)
        resetBtn.setContentCompressionResistancePriority(.required, for: .horizontal)
        resetBtn.addAction(UIAction { [weak self] _ in
            self?.tapCount = 0
            self?.tapCounterLabel.text = "有效单次触发计数：0（防连点 & 拖出取消）"
        }, for: .touchUpInside)

        counterRow.addArrangedSubview(tapCounterLabel)
        counterRow.addArrangedSubview(resetBtn)
        body.addArrangedSubview(counterRow)

        contentStack.addArrangedSubview(card)
    }

    // MARK: - Section 3: Custom Photo Wallpaper, Liquid Glass Style, Mount & Accessibility Matrix

    private func buildEnvironmentSection() {
        let (card, body) = makeSectionCard(
            title: "3. 相册自定义壁纸、液态玻璃材质与边界矩阵",
            subtitle: "可从相册选你的真实壁纸测试折射效果；正式版 M2+ 将支持首页 / 消息页 / 聊天页 / 个人主页 / 他人主页 5 页独立开关。"
        )

        let photoRow = makeHorizontalRow([
            makeActionPill(title: "从相册选壁纸", symbol: "photo.on.rectangle.angled", prominence: .prominent) { [weak self] in
                self?.presentPhotoWallpaperPicker()
            },
            makeActionPill(title: "恢复内置画布", symbol: "arrow.counterclockwise", prominence: .regular) { [weak self] in
                self?.clearCustomPhotoWallpaper()
            },
        ])
        body.addArrangedSubview(photoRow)

        wallpaperInfoLabel.font = .systemFont(ofSize: 12, weight: .medium)
        wallpaperInfoLabel.textColor = .secondaryLabel
        wallpaperInfoLabel.numberOfLines = 0
        body.addArrangedSubview(wallpaperInfoLabel)

        body.addArrangedSubview(makeSliderRow(
            title: "壁纸模糊度",
            value: 0.0, min: 0.0, max: 1.0, format: "%.0f%%", scale: 100,
            onChange: { [weak self] val in
                guard let self else { return }
                self.wallpaperBlurStrength = val
                self.backdropView.updateBackdropAdjustments(blurStrength: val, dimmingStrength: self.wallpaperDimmingStrength)
                self.syncBackdropToOpacityPreview()
            }
        ))

        body.addArrangedSubview(makeSliderRow(
            title: "壁纸暗化强度",
            value: 0.0, min: 0.0, max: 0.65, format: "%.0f%%", scale: 100,
            onChange: { [weak self] val in
                guard let self else { return }
                self.wallpaperDimmingStrength = val
                self.backdropView.updateBackdropAdjustments(blurStrength: self.wallpaperBlurStrength, dimmingStrength: val)
                self.syncBackdropToOpacityPreview()
                self.refreshWallpaperZoneReadout()
            },
            onCommit: { [weak self] _ in
                self?.refreshBackdropDependentContrast()
            }
        ))

        // Global Liquid Glass transparency control with live scrollable Personal Profile preview;
        // updates all glass surfaces directly via LKGlobalGlassThemeController without full-screen rebuild churn.
        body.addArrangedSubview(globalGlassOpacityControl)

        let bgSeg = UISegmentedControl(items: DemoBackdropPreset.allCases.map(\.displayName))
        bgSeg.selectedSegmentIndex = 0
        bgSeg.addAction(UIAction { [weak self, weak bgSeg] _ in
            guard let self, let bgSeg, let preset = DemoBackdropPreset(rawValue: bgSeg.selectedSegmentIndex) else { return }
            self.backdropPreset = preset
            self.backdropView.setCustomPhotoWallpaper(nil)
            self.backdropView.apply(preset: preset)
            self.syncBackdropToOpacityPreview()
            self.refreshAllEnvironment()
        }, for: .valueChanged)
        body.addArrangedSubview(labeledRow("内置程序化画布（未选相册壁纸时）", control: bgSeg))

        let modeSeg = UISegmentedControl(items: ["跟随系统", "浅色模式", "深色模式"])
        modeSeg.selectedSegmentIndex = 0
        modeSeg.addAction(UIAction { [weak self, weak modeSeg] _ in
            guard let self, let modeSeg else { return }
            let modes: [AppearanceMode] = [.system, .light, .dark]
            self.appearanceMode = modes[modeSeg.selectedSegmentIndex]
            self.refreshAllEnvironment()
        }, for: .valueChanged)
        body.addArrangedSubview(labeledRow("浅/深外观切换（实时作用于整窗与聊天窗）", control: modeSeg))

        let mountSeg = UISegmentedControl(items: ["宿主 Overlay", "独立 UIWindow"])
        mountSeg.selectedSegmentIndex = 0
        mountSeg.addAction(UIAction { [weak self, weak mountSeg] _ in
            guard let self, let mountSeg else { return }
            self.mountMode = (mountSeg.selectedSegmentIndex == 0) ? .hostOverlay : .detachedWindow
            self.refreshAllEnvironment()
        }, for: .valueChanged)
        body.addArrangedSubview(labeledRow("浮窗挂载策略", control: mountSeg))

        // Strictly right-aligned UISwitch rows on the exact same vertical line inside card margin.
        body.addArrangedSubview(makeSwitchRow("模拟采样异常（自动回退宿主 / Tier 2）", isOn: false) { [weak self] isOn in
            self?.samplingHealthy = !isOn
            self?.refreshAllEnvironment()
        })
        body.addArrangedSubview(makeSwitchRow("模拟减弱动态效果（Reduce Motion）", isOn: false) { [weak self] isOn in
            self?.reduceMotionOverride = isOn
            self?.refreshAllEnvironment()
        })
        body.addArrangedSubview(makeSwitchRow("通知卡显示消息摘要（关则隐私占位）", isOn: true) { [weak self] isOn in
            self?.showMessagePreview = isOn
            self?.refreshAllEnvironment()
        })
        body.addArrangedSubview(makeSwitchRow("开启 60/120Hz FPS / 掉帧 / 内存 HUD", isOn: false) { [weak self] isOn in
            self?.telemetryHUD.setRunning(isOn)
        })

        accessibilityStatusLabel.font = .systemFont(ofSize: 12, weight: .medium)
        accessibilityStatusLabel.textColor = .secondaryLabel
        accessibilityStatusLabel.numberOfLines = 0
        body.addArrangedSubview(accessibilityStatusLabel)

        contentStack.addArrangedSubview(card)
    }

    // MARK: - PHPickerViewController (Zero Full-Library Photo Permission Needed)

    private func presentPhotoWallpaperPicker() {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        present(picker, animated: true)
    }

    public func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let provider = results.first?.itemProvider,
              provider.hasItemConformingToTypeIdentifier("public.image") else {
            return
        }
        provider.loadDataRepresentation(forTypeIdentifier: "public.image") { [weak self] data, _ in
            guard let data else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                let maxDim = max(self.view.bounds.width, self.view.bounds.height) * (self.view.window?.windowScene?.screen.scale ?? 3.0)
                guard let image = await DemoWallpaperStorage.importAndPersist(
                    data: data,
                    maxPixelDimension: max(1600, maxDim)
                ) else { return }
                self.backdropView.setCustomPhotoWallpaper(image)
                self.syncBackdropToOpacityPreview()
                self.refreshBackdropDependentContrast()
            }
        }
    }

    private func clearCustomPhotoWallpaper() {
        backdropView.setCustomPhotoWallpaper(nil)
        backdropView.apply(preset: backdropPreset)
        DemoWallpaperStorage.clearSaved()
        syncBackdropToOpacityPreview()
        refreshBackdropDependentContrast()
    }

    private func loadSavedDemoWallpaperIfPresent() {
        Task { @MainActor [weak self] in
            guard let self,
                  let image = await DemoWallpaperStorage.loadSaved(maxPixelDimension: 2048) else {
                return
            }
            self.backdropView.setCustomPhotoWallpaper(image)
            self.syncBackdropToOpacityPreview()
            self.refreshBackdropDependentContrast()
        }
    }

    private func syncBackdropToOpacityPreview() {
        globalGlassOpacityControl.updateBackdrop(
            image: backdropView.currentPhotoImage,
            parameters: backdropView.renderParameters
        )
    }

    // MARK: - Wiring & Triggers

    private func wireCoordinators() {
        notificationCoordinator.onStateChanged = { [weak self] state, pendingCount, detail in
            guard let self else { return }
            let stateText: String
            switch state {
            case .idle: stateText = "Idle"
            case .showing(let active, _): stateText = "Showing(\(active.senderName))"
            case .suspendedForChat(let id): stateText = "SuspendedForChat(\(id))"
            case .pendingResume(let head, _): stateText = "PendingResume(\(head.senderName))"
            }
            self.queueStateLabel.text = "状态：\(stateText) | 排队：\(pendingCount) | \(detail)"
        }

        notificationCoordinator.onTapBannerToExpand = { [weak self] payload, cardView, mount in
            guard let self else { return }
            let zones = self.backdropView.effectiveZones
            self.floatingChatTransition.presentFloatingChat(
                from: cardView,
                payload: payload,
                on: mount,
                appearance: self.resolvedAppearanceStyle(),
                backdropLuminance: zones.middleContent,
                tier: self.resolvedTier(),
                tuning: self.tuning,
                reduceMotion: self.reduceMotionOverride
            )
        }

        floatingChatTransition.onDismissCompleted = { [weak self] in
            guard let self else { return }
            self.notificationCoordinator.notifyFloatingChatDidClose(isSafeAllowlistScene: true)
        }
    }

    private func triggerPrimaryPopIn() {
        sameConvCounter = 1
        let payload = DMNotificationPayload(
            id: UUID().uuidString,
            conversationID: "demo-conv-A",
            senderName: "林屿",
            messagePreview: "晚上一起测试液态玻璃通知的弹出曲线、回弹手感和悬浮聊天窗吧？",
            timestampText: "现在",
            avatarSeed: "peer-alpha",
            receivedAt: CACurrentMediaTime()
        )
        notificationCoordinator.enqueueDirectly(payload)
    }

    private func triggerSameConversationRefresh() {
        sameConvCounter += 1
        let sampleBodies = [
            "刚又发了一条补充消息，看看快速收缩再重新绽放并带回弹的节奏。",
            "连续发消息只合并成一张液态玻璃卡，不会刷屏也不会闪白。",
            "点开通知卡可直接验证自定义壁纸上的浅色双黑字 / 深色双白字气泡！",
        ]
        let payload = DMNotificationPayload(
            id: UUID().uuidString,
            conversationID: "demo-conv-A",
            senderName: "林屿",
            messagePreview: "[\(sameConvCounter)] \(sampleBodies[sameConvCounter % sampleBodies.count])",
            timestampText: "现在",
            avatarSeed: "peer-alpha",
            receivedAt: CACurrentMediaTime()
        )
        notificationCoordinator.enqueueDirectly(payload)
    }

    private func triggerDifferentConversationArrival() {
        otherConvIndex += 1
        let peers: [(id: String, name: String, seed: String, text: String)] = [
            ("demo-conv-B", "江川", "peer-beta", "不同会话 B 到达：进入短 FIFO 队列，等 A 满 2.2s 最短停留后再切换。"),
            ("demo-conv-C", "夏柠", "peer-gamma", "不同会话 C 到达：队列上限 3 条，超出丢弃最旧未读；超时 15s 自动过期。"),
            ("demo-conv-D", "陈舟", "peer-delta", "不同会话 D 到达：悬浮聊天窗打开期间静默挂起，关闭回安全页再恢复队首。"),
        ]
        let item = peers[(otherConvIndex - 1) % peers.count]
        let payload = DMNotificationPayload(
            id: UUID().uuidString,
            conversationID: item.id,
            senderName: item.name,
            messagePreview: item.text,
            timestampText: "现在",
            avatarSeed: item.seed,
            receivedAt: CACurrentMediaTime()
        )
        notificationCoordinator.enqueueDirectly(payload)
    }

    private func runMidFlightInterruptStress() {
        triggerPrimaryPopIn()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
            self?.triggerSameConversationRefresh()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.36) { [weak self] in
            self?.triggerSameConversationRefresh()
        }
    }

    private func presentTuningDrawer() {
        let drawer = MotionTuningDrawerViewController(tuning: tuning) { [weak self] updated in
            guard let self else { return }
            self.tuning = updated
            self.refreshAllEnvironment()
        }
        let nav = UINavigationController(rootViewController: drawer)
        if let sheet = nav.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
        }
        present(nav, animated: true)
    }

    private func incrementTapCounter(source: String) {
        tapCount += 1
        badgeCounter = (badgeCounter % 99) + 1
        unreadBadge.setCount(badgeCounter)
        tapCounterLabel.text = "有效单次触发计数：\(tapCount)（最近：\(source)）"
    }

    // MARK: - Environment Sync

    private func resolvedAppearanceStyle() -> ResolvedInterfaceStyle {
        switch appearanceMode {
        case .light: return .light
        case .dark: return .dark
        case .system:
            let windowStyle = view.window?.windowScene?.traitCollection.userInterfaceStyle ?? traitCollection.userInterfaceStyle
            return windowStyle == .light ? .light : .dark
        }
    }

    private func resolvedTier() -> LKGlassInteractionTier {
        LKGlassCapabilityProbe.resolveTier(
            nativeAvailable: LKGlassCapabilityProbe.isRuntimeNativeGlassSupported,
            samplingHealthy: samplingHealthy,
            forceFallback: forceTier2Buttons,
            reduceTransparency: UIAccessibility.isReduceTransparencyEnabled
        )
    }

    private func refreshAllEnvironment() {
        let uiStyle: UIUserInterfaceStyle
        switch appearanceMode {
        case .system: uiStyle = .unspecified
        case .light: uiStyle = .light
        case .dark: uiStyle = .dark
        }
        overrideUserInterfaceStyle = uiStyle
        view.window?.overrideUserInterfaceStyle = uiStyle

        let resolvedStyle = resolvedAppearanceStyle()
        let tier = resolvedTier()
        let globalOptics = LKGlobalGlassThemeController.shared.resolvedOptics(isDark: resolvedStyle == .dark)
        self.glassStyle = globalOptics.useClearGlassStyle ? .clear : .regular

        for surface in sectionSurfaces {
            surface.configure(style: glassStyle, tier: tier, tintColor: nil, updateTint: true)
        }
        globalGlassOpacityControl.updateTier(tier)

        for btn in demoCircleButtons {
            btn.updateTier(tier)
            btn.updateTuning(tuning)
        }
        for pill in demoPillButtons {
            pill.updateTier(tier)
            pill.updateTuning(tuning)
        }

        refreshBackdropDependentContrast()
        syncBackdropToOpacityPreview()
        refreshStatusSummaryText()
    }

    /// Lightweight contrast sync for backdrop/dimming changes (zero redundant UIButton/section-card churn).
    private func refreshBackdropDependentContrast() {
        let resolvedStyle = resolvedAppearanceStyle()
        let tier = resolvedTier()
        let zones = backdropView.effectiveZones
        let statusRes = LKStatusBarContrastResolver.resolve(
            appearance: resolvedStyle,
            topLuminance: zones.topChrome,
            isChatRoom: false
        )
        statusBarPolarity = statusRes.polarity
        setNeedsStatusBarAppearanceUpdate()

        notificationCoordinator.updateEnvironment(
            appearance: resolvedStyle,
            backdropLuminance: zones.topChrome,
            showMessagePreview: showMessagePreview,
            tuning: tuning,
            mountMode: mountMode,
            samplingHealthy: samplingHealthy,
            forceTier2Fallback: forceTier2Buttons,
            reduceMotionOverride: reduceMotionOverride,
            glassStyle: glassStyle
        )

        floatingChatTransition.updateEnvironment(
            appearance: resolvedStyle,
            backdropLuminance: zones.middleContent,
            tier: tier
        )
        refreshWallpaperZoneReadout()
    }

    private func refreshWallpaperZoneReadout() {
        let zones = backdropView.effectiveZones
        let sourceDesc = backdropView.hasCustomPhotoWallpaper ? "相册自定义壁纸" : "内置画布（\(backdropPreset.displayName)）"
        wallpaperInfoLabel.text = String(
            format: "当前背景：%@ ｜ 分区亮度 顶%.2f / 中%.2f / 底%.2f",
            sourceDesc,
            zones.topChrome,
            zones.middleContent,
            zones.bottomDock
        )
    }

    /// Ultra-lightweight text-only status sync (<0.02ms; safe to call during 120Hz slider preview drags).
    private func refreshStatusSummaryText() {
        let tier = resolvedTier()
        let globalSettings = LKGlobalGlassThemeController.shared.settings
        let effectiveMountLabel = notificationCoordinator.mountManager.effectiveMode == .hostOverlay
            ? "宿主 Overlay"
            : "独立 UIWindow"
        let fallbackNote = notificationCoordinator.mountManager.didAutoFallbackToHostOverlay ? "（采样异常回退）" : ""
        let tierLabel = tier == .nativeTier1 ? "Tier 1 原生" : "Tier 2 降级"
        let styleLabel = "透明 \(globalSettings.transparencyPercent)% · \(globalSettings.tierDescription)"

        statusDetailLabel.text = """
        资源包：\(isResourceBundleLoaded ? "已加载" : "未找到") | 交互：\(tierLabel) | 玻璃：\(styleLabel)
        挂载：\(effectiveMountLabel)\(fallbackNote) | 弹性：Y \(String(format: "%.2f", tuning.verticalPopInBounce)) / X \(String(format: "%.2f", tuning.horizontalPopInBounce)) | 零音频
        """

        let sysReduceTrans = UIAccessibility.isReduceTransparencyEnabled ? "开（保 Tier 1 提浓）" : "关"
        let sysReduceMotion = (reduceMotionOverride || UIAccessibility.isReduceMotionEnabled) ? "开（柔和）" : "关（真实弹簧回弹）"
        accessibilityStatusLabel.text = "无障碍：降低透明度 = \(sysReduceTrans) ｜ 减弱动态 = \(sysReduceMotion)"
    }

    private func registerAccessibilityObservers() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAccessibilityChanged),
            name: UIAccessibility.reduceTransparencyStatusDidChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAccessibilityChanged),
            name: UIAccessibility.reduceMotionStatusDidChangeNotification,
            object: nil
        )
        // Global transparency drag & commit only update our lightweight status summary string;
        // each glass view/button updates itself directly without cascading full-screen rebuilds.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleGlobalGlassUpdated),
            name: LKGlobalGlassThemeController.didPreviewChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleGlobalGlassUpdated),
            name: LKGlobalGlassThemeController.didChangeNotification,
            object: nil
        )
    }

    @objc private func handleAccessibilityChanged() {
        refreshAllEnvironment()
    }

    @objc private func handleGlobalGlassUpdated() {
        let resolvedStyle = resolvedAppearanceStyle()
        let optics = LKGlobalGlassThemeController.shared.resolvedOptics(isDark: resolvedStyle == .dark)
        self.glassStyle = optics.useClearGlassStyle ? .clear : .regular
        refreshStatusSummaryText()
    }

    // MARK: - UI Builders

    private func makeSectionCard(title: String, subtitle: String) -> (LKGlassSurface, UIStackView) {
        let surface = LKGlassSurface(shape: .rounded(24), style: glassStyle)
        sectionSurfaces.append(surface)
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 12
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false

        let titleLabel = UILabel()
        titleLabel.text = title
        titleLabel.font = .systemFont(ofSize: 15.5, weight: .bold)
        titleLabel.numberOfLines = 0

        let subLabel = UILabel()
        subLabel.text = subtitle
        subLabel.font = .systemFont(ofSize: 12.5, weight: .regular)
        subLabel.textColor = .secondaryLabel
        subLabel.numberOfLines = 0

        stack.addArrangedSubview(titleLabel)
        stack.addArrangedSubview(subLabel)

        surface.contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: surface.contentView.topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: surface.contentView.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: surface.contentView.trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(equalTo: surface.contentView.bottomAnchor, constant: -14),
        ])
        return (surface, stack)
    }

    private func makeHorizontalRow(_ views: [UIView]) -> UIStackView {
        let row = UIStackView(arrangedSubviews: views)
        row.axis = .horizontal
        row.spacing = 10
        row.distribution = .fillEqually
        return row
    }

    private func makeActionPill(
        title: String,
        symbol: String,
        prominence: LKGlassButtonProminence,
        action: @escaping () -> Void
    ) -> LKGlassPillButton {
        let btn = LKGlassPillButton(title: title, symbolName: symbol, prominence: prominence)
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.heightAnchor.constraint(equalToConstant: 40).isActive = true
        btn.onTap = action
        demoPillButtons.append(btn)
        return btn
    }

    private func makePlaygroundPill(title: String, symbol: String) -> LKGlassPillButton {
        makeActionPill(title: title, symbol: symbol, prominence: .clear) { [weak self] in
            self?.incrementTapCounter(source: title)
        }
    }

    private func labeledRow(_ title: String, control: UIView) -> UIStackView {
        let v = UIStackView()
        v.axis = .vertical
        v.spacing = 6
        let label = UILabel()
        label.text = title
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        v.addArrangedSubview(label)
        v.addArrangedSubview(control)
        return v
    }

    /// Strict right-edge aligned switch row: label shrinks/wraps cleanly before pushing switch out of bounds.
    private func makeSwitchRow(_ title: String, isOn: Bool, onChange: @escaping (Bool) -> Void) -> UIView {
        let container = UIView()
        container.translatesAutoresizingMaskIntoConstraints = false

        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = title
        label.font = .systemFont(ofSize: 13.5, weight: .medium)
        label.numberOfLines = 0
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let toggle = UISwitch()
        toggle.translatesAutoresizingMaskIntoConstraints = false
        toggle.isOn = isOn
        toggle.setContentCompressionResistancePriority(.required, for: .horizontal)
        toggle.setContentHuggingPriority(.required, for: .horizontal)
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
        return container
    }

    private func makeSliderRow(
        title: String,
        value: Double,
        min: Float,
        max: Float,
        format: String,
        scale: Double,
        onChange: @escaping (Double) -> Void,
        onCommit: ((Double) -> Void)? = nil
    ) -> UIStackView {
        let v = UIStackView()
        v.axis = .vertical
        v.spacing = 4

        let header = UIStackView()
        header.axis = .horizontal
        header.distribution = .equalSpacing

        let titleLabel = UILabel()
        titleLabel.text = title
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)

        let valueLabel = UILabel()
        valueLabel.font = .monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold)
        valueLabel.textColor = .secondaryLabel
        valueLabel.text = String(format: format, value * scale)

        header.addArrangedSubview(titleLabel)
        header.addArrangedSubview(valueLabel)

        let slider = UISlider()
        slider.minimumValue = min
        slider.maximumValue = max
        slider.value = Float(value)
        slider.addAction(UIAction { [weak slider, weak valueLabel] _ in
            guard let slider, let valueLabel else { return }
            let val = Double(slider.value)
            valueLabel.text = String(format: format, val * scale)
            onChange(val)
        }, for: .valueChanged)
        if let onCommit {
            slider.addAction(UIAction { [weak slider] _ in
                guard let slider else { return }
                onCommit(Double(slider.value))
            }, for: [.touchUpInside, .touchUpOutside, .touchCancel])
        }

        v.addArrangedSubview(header)
        v.addArrangedSubview(slider)
        return v
    }
}
