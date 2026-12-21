import UIKit
import LuminaCore
import LKGlassKit
import FloatingDMNotification
import ChatRoomCanvas

/// Standalone M1 Interactive Animation & Liquid Glass Verification Workbench.
/// Covers every item in Spec v5.1 §5 M1 acceptance gate with zero host dependencies and zero audio.
@MainActor
public final class MotionDemoRootViewController: UIViewController {
    private let backdropView = DemoCanvasBackdropView()
    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()
    private let telemetryHUD = PerformanceTelemetryHUDView()

    // Status labels
    private let statusSurface = LKGlassSurface(shape: .rounded(22), style: .regular)
    private let statusTitleLabel = UILabel()
    private let statusDetailLabel = UILabel()
    private let queueStateLabel = UILabel()

    // Interactive playgrounds
    private var demoCircleButtons: [LKGlassCircleButton] = []
    private var demoPillButtons: [LKGlassPillButton] = []
    private let unreadBadge = LKSolidRedBadge()
    private let tapCounterLabel = UILabel()
    private let accessibilityStatusLabel = UILabel()

    // Coordinators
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
    private var samplingHealthy: Bool = true
    private var forceTier2Buttons: Bool = false
    private var reduceMotionOverride: Bool = false
    private var showMessagePreview: Bool = true
    private var tapCount: Int = 0
    private var sameConvCounter: Int = 1
    private var otherConvIndex: Int = 0
    private var badgeCounter: Int = 2
    private var statusBarPolarity: LKStatusBarPolarity = .lightContent

    public override var preferredStatusBarStyle: UIStatusBarStyle {
        statusBarPolarity.uiStatusBarStyle
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        setupBackdropAndScroll()
        buildStatusCard()
        buildNotificationControlsSection()
        buildButtonPressPlaygroundSection()
        buildEnvironmentSection()
        wireCoordinators()
        registerAccessibilityObservers()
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
            // Leave room below Dynamic Island so notification banner has unobstructed visual space.
            contentStack.topAnchor.constraint(equalTo: scrollView.topAnchor, constant: 96),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor, constant: 16),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor, constant: -16),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor, constant: -36),
            contentStack.widthAnchor.constraint(equalTo: scrollView.widthAnchor, constant: -32),
        ])

        telemetryHUD.translatesAutoresizingMaskIntoConstraints = false
        telemetryHUD.setRunning(false)
        view.addSubview(telemetryHUD)
        NSLayoutConstraint.activate([
            telemetryHUD.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            telemetryHUD.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -8),
        ])
    }

    // MARK: - Section 0: Status Card

    private func buildStatusCard() {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false

        statusTitleLabel.font = .systemFont(ofSize: 18, weight: .bold)
        statusTitleLabel.text = "LuminaMotionDemo · \(LuminaVersion.semanticVersion) (M1)"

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

    // MARK: - Section 1: Floating DM Notification Morph Triggers

    private func buildNotificationControlsSection() {
        let (card, body) = makeSectionCard(
            title: "1. 悬浮私信通知形变 & 悬浮聊天窗",
            subtitle: "点稳定通知卡 → 展开悬浮液态玻璃聊天窗（队列挂起）→ 顶栏下拉关闭并恢复队首。"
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
            makeActionPill(title: "模拟不同会话到达", symbol: "tray.full.fill", prominence: .regular) { [weak self] in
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

        // Circle button showcase inside verified UIGlassContainerEffect wrapper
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
            let btn = LKGlassCircleButton(symbolName: symbol, pointSize: 17, weight: .semibold, prominence: .regular)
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

        // Pill showcase
        let pillRow = makeHorizontalRow([
            makePlaygroundPill(title: "添加好友", symbol: "person.badge.plus"),
            makePlaygroundPill(title: "全屏观看", symbol: "rectangle.expand.vertical"),
            makePlaygroundPill(title: "功能", symbol: "square.grid.2x2"),
        ])
        body.addArrangedSubview(pillRow)

        let counterRow = UIStackView()
        counterRow.axis = .horizontal
        counterRow.alignment = .center
        counterRow.distribution = .equalSpacing

        tapCounterLabel.font = .monospacedDigitSystemFont(ofSize: 13.5, weight: .semibold)
        tapCounterLabel.text = "有效单次触发计数：0（防连点重复 & 拖出取消）"

        let resetBtn = UIButton(type: .system)
        resetBtn.setTitle("归零", for: .normal)
        resetBtn.addAction(UIAction { [weak self] _ in
            self?.tapCount = 0
            self?.tapCounterLabel.text = "有效单次触发计数：0（防连点重复 & 拖出取消）"
        }, for: .touchUpInside)

        counterRow.addArrangedSubview(tapCounterLabel)
        counterRow.addArrangedSubview(resetBtn)
        body.addArrangedSubview(counterRow)

        contentStack.addArrangedSubview(card)
    }

    // MARK: - Section 3: Environment, Mount & Accessibility Matrix

    private func buildEnvironmentSection() {
        let (card, body) = makeSectionCard(
            title: "3. 背景、浅深模式、窗口挂载与无障碍矩阵",
            subtitle: "验证亮/暗背景折射、浅色双黑字/深色双白字聊天窗、独立 UIWindow 采样异常回退及 60/120Hz 观测。"
        )

        let bgSeg = UISegmentedControl(items: DemoBackdropPreset.allCases.map(\.displayName))
        bgSeg.selectedSegmentIndex = 0
        bgSeg.addAction(UIAction { [weak self, weak bgSeg] _ in
            guard let self, let bgSeg, let preset = DemoBackdropPreset(rawValue: bgSeg.selectedSegmentIndex) else { return }
            self.backdropPreset = preset
            self.backdropView.apply(preset: preset)
            self.refreshAllEnvironment()
        }, for: .valueChanged)
        body.addArrangedSubview(labeledRow("程序化折射画布", control: bgSeg))

        let modeSeg = UISegmentedControl(items: ["跟随系统", "浅色模式", "深色模式"])
        modeSeg.selectedSegmentIndex = 0
        modeSeg.addAction(UIAction { [weak self, weak modeSeg] _ in
            guard let self, let modeSeg else { return }
            let modes: [AppearanceMode] = [.system, .light, .dark]
            self.appearanceMode = modes[modeSeg.selectedSegmentIndex]
            self.refreshAllEnvironment()
        }, for: .valueChanged)
        body.addArrangedSubview(labeledRow("浅/深外观切换", control: modeSeg))

        let mountSeg = UISegmentedControl(items: ["宿主 Overlay (默认)", "独立 UIWindow (实验)"])
        mountSeg.selectedSegmentIndex = 0
        mountSeg.addAction(UIAction { [weak self, weak mountSeg] _ in
            guard let self, let mountSeg else { return }
            self.mountMode = (mountSeg.selectedSegmentIndex == 0) ? .hostOverlay : .detachedWindow
            self.refreshAllEnvironment()
        }, for: .valueChanged)
        body.addArrangedSubview(labeledRow("浮窗挂载策略", control: mountSeg))

        body.addArrangedSubview(makeSwitchRow("模拟采样异常（自动回退宿主 Overlay / Tier 2）", isOn: false) { [weak self] isOn in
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

        accessibilityStatusLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        accessibilityStatusLabel.numberOfLines = 0
        body.addArrangedSubview(accessibilityStatusLabel)

        contentStack.addArrangedSubview(card)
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
            self.floatingChatTransition.presentFloatingChat(
                from: cardView,
                payload: payload,
                on: mount,
                appearance: self.resolvedAppearanceStyle(),
                backdropLuminance: self.backdropPreset.estimatedCenterLuminance,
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
            messagePreview: "晚上一起测试液态玻璃通知的弹出曲线和悬浮聊天窗吧？",
            timestampText: "现在",
            avatarSeed: "peer-alpha",
            receivedAt: CACurrentMediaTime()
        )
        notificationCoordinator.enqueueDirectly(payload)
    }

    private func triggerSameConversationRefresh() {
        sameConvCounter += 1
        let sampleBodies = [
            "刚又发了一条补充消息，看看快速收缩再重新绽放的节奏。",
            "连续发消息应该只合并成一张卡，不会刷屏也不会闪白。",
            "点开通知卡可以直接体验浅色双黑字和深色双白字气泡！",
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
            ("demo-conv-B", "江川", "peer-beta", "不同会话 B 到达：应进入短 FIFO 队列，等 A 满 2.2s 最短停留后再切换。"),
            ("demo-conv-C", "夏柠", "peer-gamma", "不同会话 C 到达：若队列已满 3 条会丢弃最旧未读；超时 15s 自动过期。"),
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
            return traitCollection.userInterfaceStyle == .light ? .light : .dark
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
        switch appearanceMode {
        case .system: overrideUserInterfaceStyle = .unspecified
        case .light: overrideUserInterfaceStyle = .light
        case .dark: overrideUserInterfaceStyle = .dark
        }

        let resolvedStyle = resolvedAppearanceStyle()
        let tier = resolvedTier()
        let topLum = backdropPreset.estimatedTopLuminance
        let statusRes = LKStatusBarContrastResolver.resolve(appearance: resolvedStyle, topLuminance: topLum, isChatRoom: false)
        statusBarPolarity = statusRes.polarity
        setNeedsStatusBarAppearanceUpdate()

        notificationCoordinator.updateEnvironment(
            appearance: resolvedStyle,
            backdropLuminance: topLum,
            showMessagePreview: showMessagePreview,
            tuning: tuning,
            mountMode: mountMode,
            samplingHealthy: samplingHealthy,
            forceTier2Fallback: forceTier2Buttons,
            reduceMotionOverride: reduceMotionOverride
        )

        floatingChatTransition.updateEnvironment(
            appearance: resolvedStyle,
            backdropLuminance: backdropPreset.estimatedCenterLuminance,
            tier: tier
        )

        for btn in demoCircleButtons {
            btn.updateTier(tier)
            btn.updateTuning(tuning)
        }
        for pill in demoPillButtons {
            pill.updateTier(tier)
            pill.updateTuning(tuning)
        }

        let bundleFound = LuminaBundle.locateResourceBundle() != nil
        let effectiveMountLabel = notificationCoordinator.mountManager.effectiveMode == .hostOverlay
            ? "宿主 Overlay"
            : "独立 UIWindow"
        let fallbackNote = notificationCoordinator.mountManager.didAutoFallbackToHostOverlay ? "（采样异常已自动回退）" : ""
        let tierLabel = tier == .nativeTier1 ? "Tier 1 原生 Liquid Glass" : "Tier 2 自绘降级"

        statusDetailLabel.text = """
        资源包：\(bundleFound ? "LuminaKitResources.bundle 已加载" : "未找到") | 交互层：\(tierLabel)
        挂载：\(effectiveMountLabel)\(fallbackNote) | 自动收起：\(String(format: "%.1fs", tuning.autoDismissDuration)) | 静音：100% Zero-Audio
        """

        let sysReduceTrans = UIAccessibility.isReduceTransparencyEnabled ? "开（保 Tier 1 仅提浓）" : "关"
        let sysReduceMotion = (reduceMotionOverride || UIAccessibility.isReduceMotionEnabled) ? "开（柔和化）" : "关（标准弹簧）"
        accessibilityStatusLabel.text = "无障碍状态：系统降低透明度 = \(sysReduceTrans) ｜ 减弱动态效果 = \(sysReduceMotion)"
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
    }

    @objc private func handleAccessibilityChanged() {
        refreshAllEnvironment()
    }

    // MARK: - UI Builders

    private func makeSectionCard(title: String, subtitle: String) -> (LKGlassSurface, UIStackView) {
        let surface = LKGlassSurface(shape: .rounded(24), style: .regular)
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 12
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
        makeActionPill(title: title, symbol: symbol, prominence: .regular) { [weak self] in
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

    private func makeSwitchRow(_ title: String, isOn: Bool, onChange: @escaping (Bool) -> Void) -> UIStackView {
        let row = UIStackView()
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 10

        let label = UILabel()
        label.text = title
        label.font = .systemFont(ofSize: 13.5, weight: .medium)
        label.numberOfLines = 0

        let toggle = UISwitch()
        toggle.isOn = isOn
        toggle.addAction(UIAction { [weak toggle] _ in
            guard let toggle else { return }
            onChange(toggle.isOn)
        }, for: .valueChanged)

        row.addArrangedSubview(label)
        row.addArrangedSubview(toggle)
        return row
    }
}
