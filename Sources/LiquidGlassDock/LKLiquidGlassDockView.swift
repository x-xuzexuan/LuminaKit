#if canImport(UIKit)
import UIKit
import LuminaCore
import LKGlassKit
import HostBridge

/// Production iOS 27 Liquid Glass floating bottom dock matching our locked visual spec (Images 1–3):
/// - Floating large Liquid Glass capsule (`首页 / 朋友 / 消息 / 我`) with luminous frosted spring-gliding
///   highlight and dynamic solid-red unread badges (`#FF3B30`, never glass)
/// - Independent standalone circular Liquid Glass Search button merged via `UIGlassContainerEffect`
/// - Vertically draggable floating `功能` Liquid Glass capsule positioned above bottom-right
/// - Strictly passthrough outside interactive pills; supports BOTH programmatic forwarding AND direct
///   native `UITouch` redirection (`resolveDirectTabTouchTarget` / `resolveDirectSearchTouchTarget`) for
///   gesture-driven host tab bars (100% public UIKit APIs, zero private Apple ivars)
/// - Strictly zero audio.
@MainActor
public final class LKLiquidGlassDockView: UIView {
    public var onSelectTab: ((LKHostTabKind) -> Void)?
    public var onTapSearch: (() -> Void)?
    public var onTapSettings: (() -> Void)?
    public var onDiagnosticEvent: ((String) -> Void)?

    /// Optional predicate deciding whether to divert touches for a specific tab away from Apple's native
    /// `UITabBar` to `resolveAlignedTabTouchTarget` (only enabled automatically if programmatic dispatch fails).
    public var shouldUseAlignedTouchFallback: ((LKHostTabKind) -> Bool)?
    /// Coordinate-aligned native `UITouch` redirect hook used only as a fallback when a host tab has
    /// neither a `UIControl` target, `UICollectionView`, `UITabBarController`, button-owned tap GR, nor `accessibilityActivate`.
    public var resolveAlignedTabTouchTarget: ((LKHostTabKind, CGPoint, UIWindow, UIEvent?) -> UIView?)?
    public var onDirectTabTouchForwarded: ((LKHostTabKind) -> Void)?
    public var resolveDirectSearchTouchTarget: (() -> UIView?)?

    private let dockMergeContainer = LKGlassContainerView(spacing: 12)
    private let mainCapsuleSurface = LKGlassSurface(shape: .capsule, style: .clear)
    private let selectionPillView = UIView()
    private let tabsStack = UIStackView()
    private var tabControls: [UIControl] = []
    private var tabIcons: [UIImageView] = []
    private let friendsBadge = LKSolidRedBadge()
    private let messagesBadge = LKSolidRedBadge()

    private let searchCircleButton = LKGlassCircleButton(
        symbolName: "magnifyingglass",
        pointSize: 20,
        weight: .semibold,
        prominence: .clear,
        accessibilityLabel: "搜索"
    )
    private let settingsPillButton = LKGlassPillButton(
        title: "功能",
        symbolName: "square.grid.2x2",
        prominence: .clear
    )

    // True native iOS 26/27 UITabBarController Liquid Glass dock (primary mode on iOS 26+).
    private var nativeDockControllerStorage: AnyObject?
    private var isNativeAppearanceActive = false
    private var requestedRenderStyle: DockRenderStyle = .nativeUITabBar
    private var showsLabels: Bool = true
    private var lastFriendsBadge: Int = 0
    private var lastMessagesBadge: Int = 0
    private var lastFriendsHasDot: Bool = false
    private var lastMessagesHasDot: Bool = false

    public var isUsingNativeUITabBar: Bool {
        if #available(iOS 26.0, *), requestedRenderStyle == .nativeUITabBar {
            return true
        }
        return false
    }

    public private(set) var selectedTab: LKHostTabKind = .home
    public private(set) var isScrollHidden: Bool = false
    public private(set) var isDockBarVisible: Bool = true

    private var bottomPolarity: TextPolarity = .lightInkOnDarkGlass
    private var selectionLeadingConstraint: NSLayoutConstraint?
    private var selectionWidthConstraint: NSLayoutConstraint?
    private static let settingsPillOffsetKey = "com.luminakit.settingsPillBottomOffset"
    private var settingsPillBottomConstraint: NSLayoutConstraint?
    private var settingsPillBottomOffset: CGFloat = -16
    private var lastRedirectEventTimestamp: TimeInterval = -1

    public override init(frame: CGRect) {
        super.init(frame: frame)
        setupHierarchy()
        registerObservers()
        updateTabVisuals(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// Passthrough hit-testing with optional direct native `UITouch` redirection for gesture-only host tabs.
    /// Every pixel outside our dock capsule, search circle, and `功能` pill passes cleanly through to Douyin.
    public override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, alpha > 0.01 else { return nil }

        // 1. Floating `功能` settings pill always handles its own tap & vertical drag.
        if !settingsPillButton.isHidden && settingsPillButton.alpha > 0.01 {
            let pInPill = convert(point, to: settingsPillButton)
            if settingsPillButton.bounds.contains(pInPill),
               let hit = settingsPillButton.hitTest(pInPill, with: event) {
                return hit
            }
        }

        guard isDockBarVisible else {
            return nil
        }

        // 2. Native iOS 26/27 UITabBarController mode: genuine system Liquid Glass capsule + UISearchTab.
        //    Pass hardware touches straight through to Apple's `UITabBar` by default so the real lifting
        //    droplet lens, finger-drag scrubbing across tabs, optical refraction, and elastic spring settle
        //    work 100% natively! Only divert to aligned host redirection if programmatic dispatch actually missed.
        if #available(iOS 26.0, *), requestedRenderStyle == .nativeUITabBar,
           let nativeVC = nativeDockControllerStorage as? LKNativeDockTabBarController,
           !nativeVC.view.isHidden, nativeVC.view.alpha > 0.01 {
            let pInNative = convert(point, to: nativeVC.view)
            if nativeVC.view.bounds.contains(pInNative),
               let hit = nativeVC.view.hitTest(pInNative, with: event) {
                let hitClass = String(describing: type(of: hit))
                let isWrapper = hit === nativeVC.view
                    || hit === nativeVC.tabBar
                    || hit === nativeVC.selectedViewController?.viewIfLoaded
                    || hitClass.contains("TransitionView")
                    || hitClass.contains("WrapperView")
                if !isWrapper && hit.isDescendant(of: nativeVC.tabBar) {
                    let pInTabBar = convert(point, to: nativeVC.tabBar)
                    if let zone = LKNativeDockSlotGeometry.classify(pointX: pInTabBar.x, barWidth: nativeVC.tabBar.bounds.width) {
                        switch zone {
                        case .search:
                            return hit
                        case .tab(let idx):
                            if let kind = LKHostTabKind(rawValue: idx),
                               shouldUseAlignedTouchFallback?(kind) == true,
                               let window,
                               let alignedHostView = resolveAlignedTabTouchTarget?(kind, convert(point, to: window), window, event) {
                                let ts = event?.timestamp ?? CACurrentMediaTime()
                                if abs(ts - lastRedirectEventTimestamp) > 0.06 {
                                    lastRedirectEventTimestamp = ts
                                    DispatchQueue.main.async { [weak self] in
                                        guard let self else { return }
                                        self.setSelectedTab(kind, animated: true)
                                        self.onDirectTabTouchForwarded?(kind)
                                    }
                                }
                                return alignedHostView
                            }
                            return hit
                        }
                    }
                    // Allow native droplet drag/hit inside real UITabBar button subviews even if slightly
                    // outside nominal capsule estimates, while rejecting empty full-width bar containers.
                    return hit.bounds.width < nativeVC.tabBar.bounds.width * 0.9 ? hit : nil
                }
            }
            return nil
        }

        guard !dockMergeContainer.isHidden && dockMergeContainer.alpha > 0.01 else {
            return nil
        }

        // 3. Custom capsule fallback: standalone circular glass Search button.
        let pInSearch = convert(point, to: searchCircleButton)
        if searchCircleButton.bounds.contains(pInSearch) {
            if let directSearch = resolveDirectSearchTouchTarget?() {
                return directSearch
            }
            if let hit = searchCircleButton.hitTest(pInSearch, with: event) {
                return hit
            }
        }

        // 3. Main 4-tab Liquid Glass capsule (programmatic UIControl OR coordinate-aligned native UITouch redirect).
        let pInCapsule = convert(point, to: mainCapsuleSurface)
        if mainCapsuleSurface.bounds.contains(pInCapsule) {
            for kind in LKHostTabKind.allCases {
                let control = tabControls[kind.rawValue]
                let pInTab = convert(point, to: control)
                if control.bounds.contains(pInTab) {
                    if let window,
                       let alignedHostView = resolveAlignedTabTouchTarget?(kind, convert(point, to: window), window, event) {
                        let ts = event?.timestamp ?? CACurrentMediaTime()
                        if abs(ts - lastRedirectEventTimestamp) > 0.06 {
                            lastRedirectEventTimestamp = ts
                            setSelectedTab(kind, animated: true)
                            onDirectTabTouchForwarded?(kind)
                        }
                        return alignedHostView
                    }
                    return control
                }
            }
            // Swallow stray taps inside the capsule rim so they don't accidentally hit hidden host slots.
            return mainCapsuleSurface
        }

        return nil
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        positionSelectionPill(animated: false)
    }

    // MARK: - Public Controls

    public func setSelectedTab(_ tab: LKHostTabKind, animated: Bool = true) {
        let changed = (selectedTab != tab)
        selectedTab = tab
        if #available(iOS 26.0, *), let nativeVC = nativeDockControllerStorage as? LKNativeDockTabBarController {
            nativeVC.setSelectedKind(tab)
        }
        updateTabVisuals(animated: animated && changed)
    }

    public func setBadges(friends: Int, messages: Int, friendsHasDot: Bool = false, messagesHasDot: Bool = false) {
        lastFriendsBadge = max(0, friends)
        lastMessagesBadge = max(0, messages)
        lastFriendsHasDot = friendsHasDot
        lastMessagesHasDot = messagesHasDot
        friendsBadge.setCount(lastFriendsBadge)
        messagesBadge.setCount(lastMessagesBadge)
        if #available(iOS 26.0, *), let nativeVC = nativeDockControllerStorage as? LKNativeDockTabBarController {
            nativeVC.setBadges(
                friends: lastFriendsBadge,
                messages: lastMessagesBadge,
                friendsHasDot: lastFriendsHasDot,
                messagesHasDot: lastMessagesHasDot
            )
        }
    }

    public func setRenderStyle(_ style: DockRenderStyle) {
        requestedRenderStyle = style
        syncRenderModeVisibility()
    }

    public func setShowsLabels(_ show: Bool) {
        showsLabels = show
        if #available(iOS 26.0, *), let nativeVC = nativeDockControllerStorage as? LKNativeDockTabBarController {
            nativeVC.setShowsLabels(show)
        }
    }

    /// Shows or hides only the bottom dock bar (e.g. when host tab bar is unbound in fail-safe mode,
    /// keeping the compact `功能` settings pill accessible).
    public func setDockBarVisible(_ visible: Bool) {
        isDockBarVisible = visible
        syncRenderModeVisibility()
    }

    private func syncRenderModeVisibility() {
        let useNative = isUsingNativeUITabBar
        if useNative {
            ensureNativeDockMountedIfAvailable()
        }
        dockMergeContainer.isHidden = !isDockBarVisible || useNative
        dockMergeContainer.isUserInteractionEnabled = isDockBarVisible && !useNative
        if #available(iOS 26.0, *), let nativeVC = nativeDockControllerStorage as? LKNativeDockTabBarController {
            let showNative = isDockBarVisible && useNative
            nativeVC.view.isHidden = !showNative
            nativeVC.view.isUserInteractionEnabled = showNative
            if showNative && !isNativeAppearanceActive {
                isNativeAppearanceActive = true
                nativeVC.beginAppearanceTransition(true, animated: false)
                nativeVC.endAppearanceTransition()
            } else if !showNative && isNativeAppearanceActive {
                isNativeAppearanceActive = false
                nativeVC.beginAppearanceTransition(false, animated: false)
                nativeVC.endAppearanceTransition()
            }
        }
    }

    private func ensureNativeDockMountedIfAvailable() {
        guard #available(iOS 26.0, *) else { return }
        if nativeDockControllerStorage != nil { return }
        let nativeVC = LKNativeDockTabBarController(showLabels: showsLabels)
        nativeVC.onSelectTab = { [weak self] kind in
            guard let self else { return }
            self.selectedTab = kind
            self.onSelectTab?(kind)
        }
        nativeVC.onTapSearch = { [weak self] in
            self?.onTapSearch?()
        }
        nativeVC.onDiagnosticEvent = { [weak self] msg in
            self?.onDiagnosticEvent?(msg)
        }
        nativeVC.view.translatesAutoresizingMaskIntoConstraints = false
        nativeVC.view.clipsToBounds = false
        nativeVC.tabBar.clipsToBounds = false
        nativeVC.setSelectedKind(selectedTab)
        nativeVC.setBadges(
            friends: lastFriendsBadge,
            messages: lastMessagesBadge,
            friendsHasDot: lastFriendsHasDot,
            messagesHasDot: lastMessagesHasDot
        )
        nativeVC.applyPolarity(bottomPolarity)

        insertSubview(nativeVC.view, belowSubview: settingsPillButton)
        let minHeight = nativeVC.view.heightAnchor.constraint(greaterThanOrEqualToConstant: 128)
        let preferredTop = nativeVC.view.topAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -104)
        preferredTop.priority = .defaultHigh
        NSLayoutConstraint.activate([
            nativeVC.view.leadingAnchor.constraint(equalTo: leadingAnchor),
            nativeVC.view.trailingAnchor.constraint(equalTo: trailingAnchor),
            nativeVC.view.bottomAnchor.constraint(equalTo: bottomAnchor),
            minHeight,
            preferredTop,
        ])
        nativeDockControllerStorage = nativeVC
    }

    public func setSettingsPillVisible(_ visible: Bool) {
        settingsPillButton.isHidden = !visible
        settingsPillButton.isUserInteractionEnabled = visible
    }

    public func updateBottomPolarity(_ polarity: TextPolarity) {
        guard bottomPolarity != polarity else { return }
        bottomPolarity = polarity
        updateTabVisuals(animated: false)
    }

    public func updateTier(_ tier: LKGlassInteractionTier) {
        mainCapsuleSurface.configure(tier: tier)
        searchCircleButton.updateTier(tier)
        settingsPillButton.updateTier(tier)
    }

    /// Smooth, interruptible spring slide hide/show while scrolling feeds or message lists.
    public func setScrollHidden(_ hidden: Bool, animated: Bool = true) {
        guard isScrollHidden != hidden else { return }
        isScrollHidden = hidden
        let targetTransform = hidden ? CGAffineTransform(translationX: 0, y: 108) : .identity
        let targetAlpha: CGFloat = hidden ? 0.0 : 1.0
        let pillAlpha: CGFloat = hidden ? 0.42 : 1.0

        let apply = {
            self.dockMergeContainer.transform = targetTransform
            self.dockMergeContainer.alpha = targetAlpha
            if #available(iOS 26.0, *), let nativeVC = self.nativeDockControllerStorage as? LKNativeDockTabBarController {
                nativeVC.view.transform = targetTransform
                nativeVC.view.alpha = targetAlpha
            }
            self.settingsPillButton.alpha = pillAlpha
        }

        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(
                springDuration: 0.34,
                bounce: 0.14,
                initialSpringVelocity: 0.0,
                options: [.allowUserInteraction, .beginFromCurrentState],
                animations: apply
            )
        } else {
            apply()
        }
    }

    // MARK: - Setup

    private func setupHierarchy() {
        backgroundColor = .clear

        // Floating `功能` pill above bottom-right dock (vertically draggable so it never obstructs host UI)
        settingsPillButton.translatesAutoresizingMaskIntoConstraints = false
        settingsPillButton.onTap = { [weak self] in
            self?.onTapSettings?()
        }
        let dragGesture = UIPanGestureRecognizer(target: self, action: #selector(handleSettingsPillPan(_:)))
        dragGesture.cancelsTouchesInView = true
        settingsPillButton.addGestureRecognizer(dragGesture)
        addSubview(settingsPillButton)

        // Merged bottom Liquid Glass row: [4-tab Capsule] + [60pt Search Circle]
        dockMergeContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(dockMergeContainer)
        syncRenderModeVisibility()

        mainCapsuleSurface.translatesAutoresizingMaskIntoConstraints = false
        dockMergeContainer.contentView.addSubview(mainCapsuleSurface)

        searchCircleButton.translatesAutoresizingMaskIntoConstraints = false
        searchCircleButton.onTap = { [weak self] in
            self?.onTapSearch?()
        }
        dockMergeContainer.contentView.addSubview(searchCircleButton)

        if UserDefaults.standard.object(forKey: Self.settingsPillOffsetKey) != nil {
            let saved = CGFloat(UserDefaults.standard.double(forKey: Self.settingsPillOffsetKey))
            settingsPillBottomOffset = min(max(saved, -520), -12)
        }
        let pillBottom = settingsPillButton.bottomAnchor.constraint(
            equalTo: dockMergeContainer.topAnchor,
            constant: settingsPillBottomOffset
        )
        settingsPillBottomConstraint = pillBottom

        NSLayoutConstraint.activate([
            dockMergeContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            dockMergeContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            dockMergeContainer.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -8),
            dockMergeContainer.heightAnchor.constraint(equalToConstant: 60),

            searchCircleButton.trailingAnchor.constraint(equalTo: dockMergeContainer.contentView.trailingAnchor),
            searchCircleButton.centerYAnchor.constraint(equalTo: dockMergeContainer.contentView.centerYAnchor),
            searchCircleButton.widthAnchor.constraint(equalToConstant: 60),
            searchCircleButton.heightAnchor.constraint(equalToConstant: 60),

            mainCapsuleSurface.leadingAnchor.constraint(equalTo: dockMergeContainer.contentView.leadingAnchor),
            mainCapsuleSurface.trailingAnchor.constraint(equalTo: searchCircleButton.leadingAnchor, constant: -12),
            mainCapsuleSurface.topAnchor.constraint(equalTo: dockMergeContainer.contentView.topAnchor),
            mainCapsuleSurface.bottomAnchor.constraint(equalTo: dockMergeContainer.contentView.bottomAnchor),

            settingsPillButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            pillBottom,
            settingsPillButton.heightAnchor.constraint(equalToConstant: 36),
        ])

        // Luminous frosted sliding highlight plate inside the main capsule (never opaque white-on-white!)
        selectionPillView.translatesAutoresizingMaskIntoConstraints = false
        selectionPillView.isUserInteractionEnabled = false
        selectionPillView.layer.cornerRadius = 25
        selectionPillView.layer.cornerCurve = .continuous
        mainCapsuleSurface.contentView.addSubview(selectionPillView)

        let leading = selectionPillView.leadingAnchor.constraint(equalTo: mainCapsuleSurface.contentView.leadingAnchor, constant: 5)
        let width = selectionPillView.widthAnchor.constraint(equalToConstant: 56)
        selectionLeadingConstraint = leading
        selectionWidthConstraint = width
        NSLayoutConstraint.activate([
            leading,
            width,
            selectionPillView.topAnchor.constraint(equalTo: mainCapsuleSurface.contentView.topAnchor, constant: 5),
            selectionPillView.bottomAnchor.constraint(equalTo: mainCapsuleSurface.contentView.bottomAnchor, constant: -5),
        ])

        // 4 Equal tab controls
        tabsStack.axis = .horizontal
        tabsStack.alignment = .fill
        tabsStack.distribution = .fillEqually
        tabsStack.translatesAutoresizingMaskIntoConstraints = false
        mainCapsuleSurface.contentView.addSubview(tabsStack)
        NSLayoutConstraint.activate([
            tabsStack.topAnchor.constraint(equalTo: mainCapsuleSurface.contentView.topAnchor, constant: 4),
            tabsStack.bottomAnchor.constraint(equalTo: mainCapsuleSurface.contentView.bottomAnchor, constant: -4),
            tabsStack.leadingAnchor.constraint(equalTo: mainCapsuleSurface.contentView.leadingAnchor, constant: 5),
            tabsStack.trailingAnchor.constraint(equalTo: mainCapsuleSurface.contentView.trailingAnchor, constant: -5),
        ])

        for kind in LKHostTabKind.allCases {
            let control = UIControl()
            control.tag = kind.rawValue
            control.accessibilityLabel = kind.displayTitle
            control.accessibilityTraits = .button
            control.addTarget(self, action: #selector(handleTabTapped(_:)), for: .touchUpInside)

            let icon = UIImageView()
            icon.translatesAutoresizingMaskIntoConstraints = false
            icon.contentMode = .scaleAspectFit
            icon.isUserInteractionEnabled = false
            control.addSubview(icon)
            NSLayoutConstraint.activate([
                icon.centerXAnchor.constraint(equalTo: control.centerXAnchor),
                icon.centerYAnchor.constraint(equalTo: control.centerYAnchor),
                icon.widthAnchor.constraint(equalToConstant: 25),
                icon.heightAnchor.constraint(equalToConstant: 25),
            ])

            if kind == .friends {
                friendsBadge.translatesAutoresizingMaskIntoConstraints = false
                friendsBadge.setCount(0)
                control.addSubview(friendsBadge)
                NSLayoutConstraint.activate([
                    friendsBadge.topAnchor.constraint(equalTo: control.topAnchor, constant: 2),
                    friendsBadge.centerXAnchor.constraint(equalTo: control.centerXAnchor, constant: 15),
                ])
            } else if kind == .messages {
                messagesBadge.translatesAutoresizingMaskIntoConstraints = false
                messagesBadge.setCount(0)
                control.addSubview(messagesBadge)
                NSLayoutConstraint.activate([
                    messagesBadge.topAnchor.constraint(equalTo: control.topAnchor, constant: 2),
                    messagesBadge.centerXAnchor.constraint(equalTo: control.centerXAnchor, constant: 15),
                ])
            }

            tabControls.append(control)
            tabIcons.append(icon)
            tabsStack.addArrangedSubview(control)
        }
    }

    @objc private func handleSettingsPillPan(_ recognizer: UIPanGestureRecognizer) {
        let translation = recognizer.translation(in: self)
        recognizer.setTranslation(.zero, in: self)
        let maxUpward = -max(180, bounds.height * 0.58)
        let nextOffset = min(max(settingsPillBottomOffset + translation.y, maxUpward), -12)
        settingsPillBottomOffset = nextOffset
        settingsPillBottomConstraint?.constant = nextOffset
        if recognizer.state == .ended || recognizer.state == .cancelled {
            UserDefaults.standard.set(Double(nextOffset), forKey: Self.settingsPillOffsetKey)
        }
    }

    private func registerObservers() {
        if #available(iOS 17.0, *) {
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: LKLiquidGlassDockView, _) in
                self.updateTabVisuals(animated: false)
            }
        }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleGlobalGlassUpdated),
            name: LKGlobalGlassThemeController.didChangeNotification,
            object: nil
        )
    }

    @objc private func handleGlobalGlassUpdated() {
        updateTabVisuals(animated: false)
    }

    @objc private func handleTabTapped(_ sender: UIControl) {
        guard let kind = LKHostTabKind(rawValue: sender.tag) else { return }
        setSelectedTab(kind, animated: true)
        onSelectTab?(kind)
    }

    private func updateTabVisuals(animated: Bool) {
        let isDarkInk = (bottomPolarity == .darkInkOnLightGlass)
        // Translucent luminous glass highlight plate matching Images 1–3 (never causes white-on-white clip during glide).
        let activePlateColor = isDarkInk
            ? UIColor.black.withAlphaComponent(0.14)
            : UIColor.white.withAlphaComponent(0.24)
        let primaryInk: UIColor = isDarkInk
            ? UIColor(red: 0.07, green: 0.08, blue: 0.10, alpha: 1.0)
            : .white
        let secondaryInk: UIColor = isDarkInk
            ? UIColor(red: 0.07, green: 0.08, blue: 0.10, alpha: 0.72)
            : UIColor.white.withAlphaComponent(0.84)

        selectionPillView.backgroundColor = activePlateColor

        let symConfig = UIImage.SymbolConfiguration(pointSize: 21, weight: .semibold)
        for kind in LKHostTabKind.allCases {
            let idx = kind.rawValue
            guard tabIcons.indices.contains(idx) else { continue }
            let isSelected = (kind == selectedTab)
            let symbolName = isSelected ? activeBadgeSymbol(for: kind) : kind.inactiveSymbolName
            tabIcons[idx].image = UIImage(systemName: symbolName, withConfiguration: symConfig)
            tabIcons[idx].tintColor = isSelected ? primaryInk : secondaryInk
            tabControls[idx].accessibilityTraits = isSelected ? [.button, .selected] : .button
        }

        // Sync standalone Search circle & `功能` pill foreground ink so they never go dark-on-dark over video!
        searchCircleButton.updateAppearance(foregroundTint: primaryInk, updateTint: true)
        settingsPillButton.updateContent(foregroundTint: primaryInk, updateTint: true)
        if #available(iOS 26.0, *), let nativeVC = nativeDockControllerStorage as? LKNativeDockTabBarController {
            nativeVC.applyPolarity(bottomPolarity)
        }

        positionSelectionPill(animated: animated)
    }

    private func activeBadgeSymbol(for kind: LKHostTabKind) -> String {
        switch kind {
        case .home: return "house.circle.fill"
        case .friends: return "person.2.circle.fill"
        case .messages: return "ellipsis.message.fill"
        case .profile: return "person.circle.fill"
        }
    }

    private func positionSelectionPill(animated: Bool) {
        let count = CGFloat(max(1, tabControls.count))
        let innerWidth = mainCapsuleSurface.contentView.bounds.width - 10
        guard innerWidth > 20 else { return }
        let slotWidth = innerWidth / count
        let pillWidth = max(46, slotWidth - 4)
        let targetX = 5 + slotWidth * CGFloat(selectedTab.rawValue) + (slotWidth - pillWidth) * 0.5

        selectionLeadingConstraint?.constant = targetX
        selectionWidthConstraint?.constant = pillWidth

        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(
                springDuration: 0.36,
                bounce: 0.24,
                initialSpringVelocity: 0.0,
                options: [.allowUserInteraction, .beginFromCurrentState]
            ) {
                self.mainCapsuleSurface.contentView.layoutIfNeeded()
            }
        } else {
            mainCapsuleSurface.contentView.layoutIfNeeded()
        }
    }
}
#endif
