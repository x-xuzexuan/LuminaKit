#if canImport(UIKit)
import UIKit
import LuminaCore
import LKGlassKit
import HostBridge

/// Production iOS 27 Liquid Glass floating bottom dock matching our locked visual spec (Images 1–3):
/// - Floating large Liquid Glass capsule (`首页 / 朋友 / 消息 / 我`) with spring-gliding selection highlight
///   and dynamic solid-red unread badges (`#FF3B30`, never glass)
/// - Independent standalone circular Liquid Glass Search button merged via `UIGlassContainerEffect`
/// - Floating `功能` Liquid Glass capsule positioned above bottom-right to open unified Settings
/// - Strictly passthrough outside interactive pills (zero blocked touches on host app)
/// - Smooth interruptible scroll show/hide & persistent zero-flash `.clear` glass substrate
/// - Strictly zero audio.
@MainActor
public final class LKLiquidGlassDockView: UIView {
    public var onSelectTab: ((LKHostTabKind) -> Void)?
    public var onTapSearch: (() -> Void)?
    public var onTapSettings: (() -> Void)?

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

    public private(set) var selectedTab: LKHostTabKind = .home
    public private(set) var isScrollHidden: Bool = false
    public private(set) var isDockBarVisible: Bool = true

    private var bottomPolarity: TextPolarity = .lightInkOnDarkGlass
    private var selectionLeadingConstraint: NSLayoutConstraint?
    private var selectionWidthConstraint: NSLayoutConstraint?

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

    /// Passthrough hit-testing: touches outside the dock capsule, search circle, and `功能` pill
    /// go straight through to Douyin underneath.
    public override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, alpha > 0.01 else { return nil }
        for subview in subviews.reversed() {
            guard !subview.isHidden, subview.alpha > 0.01 else { continue }
            let converted = convert(point, to: subview)
            if let hit = subview.hitTest(converted, with: event) {
                if hit === dockMergeContainer || hit === dockMergeContainer.contentView {
                    continue
                }
                return hit
            }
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
        updateTabVisuals(animated: animated && changed)
    }

    public func setBadges(friends: Int, messages: Int) {
        friendsBadge.setCount(max(0, friends))
        messagesBadge.setCount(max(0, messages))
    }

    /// Shows or hides only the bottom dock bar (e.g. when host tab bar is unbound in fail-safe mode,
    /// keeping the compact `功能` settings pill accessible).
    public func setDockBarVisible(_ visible: Bool) {
        isDockBarVisible = visible
        dockMergeContainer.isHidden = !visible
        dockMergeContainer.isUserInteractionEnabled = visible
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
        let pillAlpha: CGFloat = hidden ? 0.35 : 1.0

        let apply = {
            self.dockMergeContainer.transform = targetTransform
            self.dockMergeContainer.alpha = targetAlpha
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

        // Floating `功能` pill above bottom-right dock (matches Image 1)
        settingsPillButton.translatesAutoresizingMaskIntoConstraints = false
        settingsPillButton.onTap = { [weak self] in
            self?.onTapSettings?()
        }
        addSubview(settingsPillButton)

        // Merged bottom Liquid Glass row: [4-tab Capsule] + [60pt Search Circle]
        dockMergeContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(dockMergeContainer)

        mainCapsuleSurface.translatesAutoresizingMaskIntoConstraints = false
        dockMergeContainer.contentView.addSubview(mainCapsuleSurface)

        searchCircleButton.translatesAutoresizingMaskIntoConstraints = false
        searchCircleButton.onTap = { [weak self] in
            self?.onTapSearch?()
        }
        dockMergeContainer.contentView.addSubview(searchCircleButton)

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

            settingsPillButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            settingsPillButton.bottomAnchor.constraint(equalTo: dockMergeContainer.topAnchor, constant: -12),
            settingsPillButton.heightAnchor.constraint(equalToConstant: 36),
        ])

        // Sliding active highlight plate inside the main capsule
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
                icon.widthAnchor.constraint(equalToConstant: 24),
                icon.heightAnchor.constraint(equalToConstant: 24),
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
        let activePlateColor = isDarkInk
            ? UIColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 0.88)
            : UIColor.white.withAlphaComponent(0.90)
        let activeIconColor: UIColor = isDarkInk
            ? .white
            : UIColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 1.0)
        let inactiveIconColor: UIColor = isDarkInk
            ? UIColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 0.82)
            : UIColor.white.withAlphaComponent(0.88)

        selectionPillView.backgroundColor = activePlateColor

        let symConfig = UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)
        for kind in LKHostTabKind.allCases {
            let idx = kind.rawValue
            guard tabIcons.indices.contains(idx) else { continue }
            let isSelected = (kind == selectedTab)
            let symbolName = isSelected ? kind.activeSymbolName : kind.inactiveSymbolName
            tabIcons[idx].image = UIImage(systemName: symbolName, withConfiguration: symConfig)
            tabIcons[idx].tintColor = isSelected ? activeIconColor : inactiveIconColor
            tabControls[idx].accessibilityTraits = isSelected ? [.button, .selected] : .button
        }

        positionSelectionPill(animated: animated)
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
