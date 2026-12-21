#if canImport(UIKit)
import UIKit
import LuminaCore

/// Transparent hit-test passthrough container so touches in gaps between floating glass chrome
/// immediately scroll the underlying personal profile preview.
@MainActor
private final class LKPreviewPassthroughView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

/// Clean-room 3:4 work thumbnail tile used inside `LKProfileGlassPreviewView`.
/// Displays either a live runtime work cover `UIImage` (M5) or a vibrant procedural gradient + SF Symbol.
@MainActor
private final class LKPreviewWorkTileView: UIView {
    private let gradientLayer = CAGradientLayer()
    private let imageView = UIImageView()
    private let watermarkIcon = UIImageView()
    private let bottomScrimLayer = CAGradientLayer()
    private let pinnedPill = UILabel()
    private let playIcon = UIImageView()
    private let playCountLabel = UILabel()
    private let friendsIcon = UIImageView()

    init(item: LKProfilePreviewWorkItem, thumbnail: UIImage?) {
        super.init(frame: .zero)
        layer.cornerRadius = 10
        layer.cornerCurve = .continuous
        clipsToBounds = true
        layer.borderWidth = 0.5
        layer.borderColor = UIColor.white.withAlphaComponent(0.28).cgColor

        gradientLayer.colors = [
            Self.uiColor(hex: item.accentStartHex).cgColor,
            Self.uiColor(hex: item.accentEndHex).cgColor,
        ]
        gradientLayer.startPoint = CGPoint(x: 0.1, y: 0.0)
        gradientLayer.endPoint = CGPoint(x: 0.9, y: 1.0)
        layer.addSublayer(gradientLayer)

        watermarkIcon.translatesAutoresizingMaskIntoConstraints = false
        watermarkIcon.image = UIImage(
            systemName: item.symbolName,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 28, weight: .light)
        )
        watermarkIcon.tintColor = UIColor.white.withAlphaComponent(0.32)
        watermarkIcon.contentMode = .scaleAspectFit
        addSubview(watermarkIcon)

        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.image = thumbnail
        imageView.isHidden = (thumbnail == nil)
        watermarkIcon.isHidden = (thumbnail != nil)
        addSubview(imageView)

        bottomScrimLayer.colors = [
            UIColor.clear.cgColor,
            UIColor.black.withAlphaComponent(0.56).cgColor,
        ]
        bottomScrimLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        bottomScrimLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        layer.addSublayer(bottomScrimLayer)

        if item.isPinned {
            pinnedPill.translatesAutoresizingMaskIntoConstraints = false
            pinnedPill.text = " 置顶 "
            pinnedPill.font = .systemFont(ofSize: 9, weight: .bold)
            pinnedPill.textColor = .black
            pinnedPill.backgroundColor = UIColor(red: 0.98, green: 0.84, blue: 0.28, alpha: 0.94)
            pinnedPill.layer.cornerRadius = 4
            pinnedPill.layer.cornerCurve = .continuous
            pinnedPill.clipsToBounds = true
            addSubview(pinnedPill)
            NSLayoutConstraint.activate([
                pinnedPill.topAnchor.constraint(equalTo: topAnchor, constant: 6),
                pinnedPill.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
                pinnedPill.heightAnchor.constraint(equalToConstant: 15),
            ])
        }

        playIcon.translatesAutoresizingMaskIntoConstraints = false
        playIcon.image = UIImage(
            systemName: "play",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 9.5, weight: .bold)
        )
        playIcon.tintColor = .white
        addSubview(playIcon)

        playCountLabel.translatesAutoresizingMaskIntoConstraints = false
        playCountLabel.text = item.playCountText
        playCountLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        playCountLabel.textColor = .white
        addSubview(playCountLabel)

        NSLayoutConstraint.activate([
            watermarkIcon.centerXAnchor.constraint(equalTo: centerXAnchor),
            watermarkIcon.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -6),

            imageView.topAnchor.constraint(equalTo: topAnchor),
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor),

            playIcon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            playIcon.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),

            playCountLabel.leadingAnchor.constraint(equalTo: playIcon.trailingAnchor, constant: 3),
            playCountLabel.centerYAnchor.constraint(equalTo: playIcon.centerYAnchor),
        ])

        if item.isFriendsOnly {
            friendsIcon.translatesAutoresizingMaskIntoConstraints = false
            friendsIcon.image = UIImage(
                systemName: "person.2",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 9.5, weight: .semibold)
            )
            friendsIcon.tintColor = UIColor.white.withAlphaComponent(0.92)
            addSubview(friendsIcon)
            NSLayoutConstraint.activate([
                friendsIcon.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
                friendsIcon.centerYAnchor.constraint(equalTo: playIcon.centerYAnchor),
            ])
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func updateThumbnail(_ image: UIImage?) {
        imageView.image = image
        imageView.isHidden = (image == nil)
        watermarkIcon.isHidden = (image != nil)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.frame = bounds
        bottomScrimLayer.frame = CGRect(
            x: 0,
            y: bounds.height * 0.56,
            width: bounds.width,
            height: bounds.height * 0.44
        )
        CATransaction.commit()
    }

    private static func uiColor(hex: UInt32) -> UIColor {
        UIColor(
            red: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0,
            alpha: 1.0
        )
    }
}

/// Interactive vertically scrollable Personal Profile Liquid Glass preview viewport
/// inspired by iOS 27's live scrollable Liquid Glass preview, customized to our Personal Profile layout.
///
/// Layering (strictly mirrors Image 1 & locked spec):
/// 1. Fixed synchronized wallpaper layer (`LKBackdropCanvasView`: custom photo, procedural canvas, blur, dimming)
/// 2. Vertically scrollable profile content (`UIScrollView`: avatar, name, handle, region, 4-col glass stats,
///    category tabs, 3-col works grid, footer) that glides smoothly underneath the floating glass bars
/// 3. Fixed floating Liquid Glass top chrome + floating `功能` pill + 4-tab floating bottom dock & search circle
///
/// Every glass surface updates at 120Hz during global transparency slider drags via `LKGlobalGlassThemeController`.
/// Strictly clean-room original code & SF Symbols; zero audio.
@MainActor
public final class LKProfileGlassPreviewView: UIView {
    private let backdropView = LKBackdropCanvasView()
    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()

    // Floating top chrome (fixed over scrolling content)
    private let topChromeContainer = LKPreviewPassthroughView()
    private let topThemeSurface = LKGlassSurface(shape: .capsule, style: .clear)
    private let topAddFriendSurface = LKGlassSurface(shape: .capsule, style: .clear)
    private let topVisitorSurface = LKGlassSurface(shape: .capsule, style: .clear)
    private let topSearchSurface = LKGlassSurface(shape: .capsule, style: .clear)
    private let topMenuSurface = LKGlassSurface(shape: .capsule, style: .clear)

    // Scrollable profile header
    private let avatarContainer = UIView()
    private let avatarGradientLayer = CAGradientLayer()
    private let avatarPlaceholderIcon = UIImageView()
    private let avatarImageView = UIImageView()
    private let avatarPlusSurface = LKGlassSurface(shape: .capsule, style: .clear)
    private let displayNameLabel = UILabel()
    private let chevronSurface = LKGlassSurface(shape: .capsule, style: .clear)
    private let editPillSurface = LKGlassSurface(shape: .capsule, style: .clear)
    private let handleLabel = UILabel()
    private let regionPillSurface = LKGlassSurface(shape: .capsule, style: .clear)
    private let regionLabel = UILabel()

    // 4-column Liquid Glass stats capsule
    private let statsSurface = LKGlassSurface(shape: .capsule, style: .clear)
    private let statsStack = UIStackView()
    private var statValueLabels: [UILabel] = []
    private var statTitleLabels: [UILabel] = []
    private var statDividers: [UIView] = []

    // Horizontal Liquid Glass category tabs
    private let tabsScrollView = UIScrollView()
    private let tabsStack = UIStackView()
    private var tabSurfaces: [LKGlassSurface] = []
    private var tabHighlightViews: [UIView] = []
    private var tabLabels: [UILabel] = []

    // 3-column video works grid + footer
    private let worksGridStack = UIStackView()
    private var workTileViews: [LKPreviewWorkTileView] = []
    private let footerLabel = UILabel()

    // Floating bottom Liquid Glass dock + `功能` capsule
    private let bottomOverlayContainer = LKPreviewPassthroughView()
    private let featurePillSurface = LKGlassSurface(shape: .capsule, style: .clear)
    private let dockCapsuleSurface = LKGlassSurface(shape: .capsule, style: .clear)
    private let dockSearchSurface = LKGlassSurface(shape: .capsule, style: .clear)
    private var dockTabButtons: [UIControl] = []
    private var dockTabSelectionViews: [UIView] = []
    private var dockTabIcons: [UIImageView] = []
    private let friendsBadge = LKSolidRedBadge()
    private let messagesBadge = LKSolidRedBadge()

    // Collected chrome elements for fast zero-allocation adaptive ink updates
    private var allGlassSurfaces: [LKGlassSurface] = []
    private var topChromeIcons: [UIImageView] = []
    private var topChromeLabels: [UILabel] = []
    private var middleGlassIcons: [UIImageView] = []
    private var middleGlassLabels: [UILabel] = []
    private var bottomGlassIcons: [UIImageView] = []
    private var bottomGlassLabels: [UILabel] = []

    private var snapshot: LKProfilePreviewSnapshot = .cleanRoomDefault
    private var media: LKProfilePreviewMedia = .empty
    private var selectedTabIndex: Int = 0
    private var selectedDockIndex: Int = 3 // "我" active by default on Personal Profile
    private var hasFlashedIndicator = false

    private let hysteresis = LuminanceHysteresisResolver()
    private var topChromePolarity: TextPolarity = .lightInkOnDarkGlass
    private var middleBarePolarity: TextPolarity = .lightInkOnDarkGlass
    private var middleGlassPolarity: TextPolarity = .lightInkOnDarkGlass
    private var bottomDockPolarity: TextPolarity = .lightInkOnDarkGlass

    public override init(frame: CGRect) {
        super.init(frame: frame)
        setupContainer()
        setupScrollableProfileContent()
        setupTopFloatingChrome()
        setupBottomFloatingDock()
        applySnapshotContent()
        refreshAdaptiveInk(force: true)
        registerObservers()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil && !hasFlashedIndicator {
            hasFlashedIndicator = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.scrollView.flashScrollIndicators()
            }
        }
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        avatarGradientLayer.frame = avatarContainer.bounds
        CATransaction.commit()
    }

    // MARK: - Public Sync APIs

    /// Synchronizes the preview background with the user's current wallpaper, procedural preset, blur, and dimming.
    public func updateBackdrop(image: UIImage?, parameters: LKBackdropRenderParameters) {
        backdropView.applySnapshot(image: image, parameters: parameters)
        refreshAdaptiveInk(force: false)
    }

    /// Updates displayed profile info & optional real avatar / work cover thumbnails (reused in M2/M5).
    public func updateProfile(_ newSnapshot: LKProfilePreviewSnapshot, media newMedia: LKProfilePreviewMedia = .empty) {
        self.snapshot = newSnapshot
        self.media = newMedia
        self.selectedTabIndex = min(max(newSnapshot.selectedTabIndex, 0), max(0, newSnapshot.tabs.count - 1))
        applySnapshotContent()
        refreshAdaptiveInk(force: true)
    }

    public func updateTier(_ tier: LKGlassInteractionTier) {
        for surface in allGlassSurfaces {
            surface.configure(tier: tier)
        }
    }

    public func scrollToTop(animated: Bool = true) {
        scrollView.setContentOffset(CGPoint(x: 0, y: -scrollView.contentInset.top), animated: animated)
    }

    // MARK: - Hierarchy Setup

    private func setupContainer() {
        backgroundColor = .systemBackground
        layer.cornerRadius = 24
        layer.cornerCurve = .continuous
        clipsToBounds = true
        layer.borderWidth = 0.75

        backdropView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(backdropView)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        scrollView.showsVerticalScrollIndicator = true
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.delaysContentTouches = false
        scrollView.canCancelContentTouches = true
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.contentInset = UIEdgeInsets(top: 50, left: 0, bottom: 88, right: 0)
        scrollView.verticalScrollIndicatorInsets = UIEdgeInsets(top: 48, left: 0, bottom: 72, right: 0)
        addSubview(scrollView)

        NSLayoutConstraint.activate([
            backdropView.topAnchor.constraint(equalTo: topAnchor),
            backdropView.leadingAnchor.constraint(equalTo: leadingAnchor),
            backdropView.trailingAnchor.constraint(equalTo: trailingAnchor),
            backdropView.bottomAnchor.constraint(equalTo: bottomAnchor),

            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    private func setupScrollableProfileContent() {
        contentStack.axis = .vertical
        contentStack.spacing = 10
        contentStack.alignment = .fill
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(contentStack)

        NSLayoutConstraint.activate([
            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 6),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 10),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -10),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -12),
        ])

        // 1. Centered Avatar + Plus Badge
        let avatarWrap = UIView()
        avatarWrap.translatesAutoresizingMaskIntoConstraints = false

        avatarContainer.translatesAutoresizingMaskIntoConstraints = false
        avatarContainer.layer.cornerRadius = 32
        avatarContainer.clipsToBounds = true
        avatarContainer.layer.borderWidth = 2.0
        avatarContainer.layer.borderColor = UIColor.white.withAlphaComponent(0.75).cgColor

        avatarGradientLayer.colors = [
            UIColor(red: 0.34, green: 0.56, blue: 0.96, alpha: 1.0).cgColor,
            UIColor(red: 0.64, green: 0.38, blue: 0.92, alpha: 1.0).cgColor,
        ]
        avatarGradientLayer.startPoint = CGPoint(x: 0.1, y: 0.0)
        avatarGradientLayer.endPoint = CGPoint(x: 0.9, y: 1.0)
        avatarContainer.layer.addSublayer(avatarGradientLayer)

        avatarPlaceholderIcon.translatesAutoresizingMaskIntoConstraints = false
        avatarPlaceholderIcon.image = UIImage(
            systemName: "person.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 28, weight: .medium)
        )
        avatarPlaceholderIcon.tintColor = UIColor.white.withAlphaComponent(0.92)
        avatarContainer.addSubview(avatarPlaceholderIcon)

        avatarImageView.translatesAutoresizingMaskIntoConstraints = false
        avatarImageView.contentMode = .scaleAspectFill
        avatarImageView.clipsToBounds = true
        avatarImageView.isHidden = true
        avatarContainer.addSubview(avatarImageView)

        avatarPlusSurface.translatesAutoresizingMaskIntoConstraints = false
        allGlassSurfaces.append(avatarPlusSurface)
        let plusIcon = makeSymbolImageView("plus", pointSize: 10, weight: .bold)
        middleGlassIcons.append(plusIcon)
        avatarPlusSurface.contentView.addSubview(plusIcon)

        avatarWrap.addSubview(avatarContainer)
        avatarWrap.addSubview(avatarPlusSurface)

        NSLayoutConstraint.activate([
            avatarWrap.heightAnchor.constraint(equalToConstant: 66),
            avatarContainer.centerXAnchor.constraint(equalTo: avatarWrap.centerXAnchor),
            avatarContainer.centerYAnchor.constraint(equalTo: avatarWrap.centerYAnchor),
            avatarContainer.widthAnchor.constraint(equalToConstant: 64),
            avatarContainer.heightAnchor.constraint(equalToConstant: 64),

            avatarPlaceholderIcon.centerXAnchor.constraint(equalTo: avatarContainer.centerXAnchor),
            avatarPlaceholderIcon.centerYAnchor.constraint(equalTo: avatarContainer.centerYAnchor),

            avatarImageView.topAnchor.constraint(equalTo: avatarContainer.topAnchor),
            avatarImageView.leadingAnchor.constraint(equalTo: avatarContainer.leadingAnchor),
            avatarImageView.trailingAnchor.constraint(equalTo: avatarContainer.trailingAnchor),
            avatarImageView.bottomAnchor.constraint(equalTo: avatarContainer.bottomAnchor),

            avatarPlusSurface.widthAnchor.constraint(equalToConstant: 20),
            avatarPlusSurface.heightAnchor.constraint(equalToConstant: 20),
            avatarPlusSurface.trailingAnchor.constraint(equalTo: avatarContainer.trailingAnchor, constant: 2),
            avatarPlusSurface.bottomAnchor.constraint(equalTo: avatarContainer.bottomAnchor, constant: 1),

            plusIcon.centerXAnchor.constraint(equalTo: avatarPlusSurface.contentView.centerXAnchor),
            plusIcon.centerYAnchor.constraint(equalTo: avatarPlusSurface.contentView.centerYAnchor),
        ])
        contentStack.addArrangedSubview(avatarWrap)

        // 2. Display Name + Chevron + Edit Pill
        let identityBlock = UIStackView()
        identityBlock.axis = .vertical
        identityBlock.alignment = .center
        identityBlock.spacing = 4

        let nameRow = UIStackView()
        nameRow.axis = .horizontal
        nameRow.alignment = .center
        nameRow.spacing = 6

        displayNameLabel.font = .systemFont(ofSize: 17.5, weight: .bold)

        chevronSurface.translatesAutoresizingMaskIntoConstraints = false
        allGlassSurfaces.append(chevronSurface)
        let chevIcon = makeSymbolImageView("chevron.down", pointSize: 9.5, weight: .bold)
        middleGlassIcons.append(chevIcon)
        chevronSurface.contentView.addSubview(chevIcon)
        NSLayoutConstraint.activate([
            chevronSurface.widthAnchor.constraint(equalToConstant: 20),
            chevronSurface.heightAnchor.constraint(equalToConstant: 20),
            chevIcon.centerXAnchor.constraint(equalTo: chevronSurface.contentView.centerXAnchor),
            chevIcon.centerYAnchor.constraint(equalTo: chevronSurface.contentView.centerYAnchor),
        ])

        editPillSurface.translatesAutoresizingMaskIntoConstraints = false
        allGlassSurfaces.append(editPillSurface)
        let editLabel = UILabel()
        editLabel.translatesAutoresizingMaskIntoConstraints = false
        editLabel.text = "编辑"
        editLabel.font = .systemFont(ofSize: 10.5, weight: .semibold)
        middleGlassLabels.append(editLabel)
        editPillSurface.contentView.addSubview(editLabel)
        NSLayoutConstraint.activate([
            editPillSurface.heightAnchor.constraint(equalToConstant: 20),
            editLabel.leadingAnchor.constraint(equalTo: editPillSurface.contentView.leadingAnchor, constant: 8),
            editLabel.trailingAnchor.constraint(equalTo: editPillSurface.contentView.trailingAnchor, constant: -8),
            editLabel.centerYAnchor.constraint(equalTo: editPillSurface.contentView.centerYAnchor),
        ])

        nameRow.addArrangedSubview(displayNameLabel)
        nameRow.addArrangedSubview(chevronSurface)
        nameRow.addArrangedSubview(editPillSurface)

        handleLabel.font = .systemFont(ofSize: 11, weight: .medium)
        handleLabel.textAlignment = .center

        regionPillSurface.translatesAutoresizingMaskIntoConstraints = false
        allGlassSurfaces.append(regionPillSurface)
        regionLabel.translatesAutoresizingMaskIntoConstraints = false
        regionLabel.font = .systemFont(ofSize: 10.5, weight: .medium)
        middleGlassLabels.append(regionLabel)
        regionPillSurface.contentView.addSubview(regionLabel)
        NSLayoutConstraint.activate([
            regionPillSurface.heightAnchor.constraint(equalToConstant: 20),
            regionLabel.leadingAnchor.constraint(equalTo: regionPillSurface.contentView.leadingAnchor, constant: 10),
            regionLabel.trailingAnchor.constraint(equalTo: regionPillSurface.contentView.trailingAnchor, constant: -10),
            regionLabel.centerYAnchor.constraint(equalTo: regionPillSurface.contentView.centerYAnchor),
        ])

        identityBlock.addArrangedSubview(nameRow)
        identityBlock.addArrangedSubview(handleLabel)
        identityBlock.addArrangedSubview(regionPillSurface)
        contentStack.addArrangedSubview(identityBlock)

        // 3. 4-Column Liquid Glass Stats Capsule
        statsSurface.translatesAutoresizingMaskIntoConstraints = false
        allGlassSurfaces.append(statsSurface)
        statsStack.axis = .horizontal
        statsStack.alignment = .center
        statsStack.distribution = .fill
        statsStack.translatesAutoresizingMaskIntoConstraints = false
        statsSurface.contentView.addSubview(statsStack)
        NSLayoutConstraint.activate([
            statsSurface.heightAnchor.constraint(equalToConstant: 52),
            statsStack.topAnchor.constraint(equalTo: statsSurface.contentView.topAnchor, constant: 6),
            statsStack.bottomAnchor.constraint(equalTo: statsSurface.contentView.bottomAnchor, constant: -6),
            statsStack.leadingAnchor.constraint(equalTo: statsSurface.contentView.leadingAnchor, constant: 8),
            statsStack.trailingAnchor.constraint(equalTo: statsSurface.contentView.trailingAnchor, constant: -8),
        ])
        contentStack.addArrangedSubview(statsSurface)

        // 4. Horizontal Liquid Glass Category Tabs
        tabsScrollView.translatesAutoresizingMaskIntoConstraints = false
        tabsScrollView.showsHorizontalScrollIndicator = false
        tabsScrollView.showsVerticalScrollIndicator = false
        tabsScrollView.alwaysBounceHorizontal = true
        tabsScrollView.heightAnchor.constraint(equalToConstant: 30).isActive = true

        tabsStack.axis = .horizontal
        tabsStack.alignment = .center
        tabsStack.spacing = 6
        tabsStack.translatesAutoresizingMaskIntoConstraints = false
        tabsScrollView.addSubview(tabsStack)
        NSLayoutConstraint.activate([
            tabsStack.topAnchor.constraint(equalTo: tabsScrollView.contentLayoutGuide.topAnchor),
            tabsStack.bottomAnchor.constraint(equalTo: tabsScrollView.contentLayoutGuide.bottomAnchor),
            tabsStack.leadingAnchor.constraint(equalTo: tabsScrollView.contentLayoutGuide.leadingAnchor),
            tabsStack.trailingAnchor.constraint(equalTo: tabsScrollView.contentLayoutGuide.trailingAnchor),
            tabsStack.heightAnchor.constraint(equalTo: tabsScrollView.frameLayoutGuide.heightAnchor),
        ])
        contentStack.addArrangedSubview(tabsScrollView)

        // 5. 3-Column Video Works Grid
        worksGridStack.axis = .vertical
        worksGridStack.spacing = 6
        worksGridStack.alignment = .fill
        contentStack.addArrangedSubview(worksGridStack)

        // 6. Empty/End Footer
        footerLabel.text = "暂时没有更多了"
        footerLabel.font = .systemFont(ofSize: 11, weight: .medium)
        footerLabel.textAlignment = .center
        contentStack.addArrangedSubview(footerLabel)
    }

    private func setupTopFloatingChrome() {
        topChromeContainer.translatesAutoresizingMaskIntoConstraints = false
        topChromeContainer.isUserInteractionEnabled = false
        addSubview(topChromeContainer)
        NSLayoutConstraint.activate([
            topChromeContainer.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            topChromeContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            topChromeContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            topChromeContainer.heightAnchor.constraint(equalToConstant: 30),
        ])

        configureCircleChrome(topThemeSurface, symbol: "tshirt", size: 30, into: &topChromeIcons)
        configurePillChrome(topAddFriendSurface, symbol: "person.badge.plus", title: "添加好友", height: 30, icons: &topChromeIcons, labels: &topChromeLabels)
        configurePillChrome(topVisitorSurface, symbol: nil, title: "新访客", height: 30, icons: &topChromeIcons, labels: &topChromeLabels)
        configureCircleChrome(topSearchSurface, symbol: "magnifyingglass", size: 30, into: &topChromeIcons)
        configureCircleChrome(topMenuSurface, symbol: "line.3.horizontal", size: 30, into: &topChromeIcons)

        let topRow = LKPreviewPassthroughView()
        topRow.translatesAutoresizingMaskIntoConstraints = false
        topChromeContainer.addSubview(topRow)
        NSLayoutConstraint.activate([
            topRow.topAnchor.constraint(equalTo: topChromeContainer.topAnchor),
            topRow.leadingAnchor.constraint(equalTo: topChromeContainer.leadingAnchor),
            topRow.trailingAnchor.constraint(equalTo: topChromeContainer.trailingAnchor),
            topRow.bottomAnchor.constraint(equalTo: topChromeContainer.bottomAnchor),
        ])

        for v in [topThemeSurface, topAddFriendSurface, topVisitorSurface, topSearchSurface, topMenuSurface] {
            v.translatesAutoresizingMaskIntoConstraints = false
            topRow.addSubview(v)
        }
        NSLayoutConstraint.activate([
            topThemeSurface.leadingAnchor.constraint(equalTo: topRow.leadingAnchor),
            topThemeSurface.centerYAnchor.constraint(equalTo: topRow.centerYAnchor),

            topAddFriendSurface.leadingAnchor.constraint(equalTo: topThemeSurface.trailingAnchor, constant: 6),
            topAddFriendSurface.centerYAnchor.constraint(equalTo: topRow.centerYAnchor),

            topMenuSurface.trailingAnchor.constraint(equalTo: topRow.trailingAnchor),
            topMenuSurface.centerYAnchor.constraint(equalTo: topRow.centerYAnchor),

            topSearchSurface.trailingAnchor.constraint(equalTo: topMenuSurface.leadingAnchor, constant: -6),
            topSearchSurface.centerYAnchor.constraint(equalTo: topRow.centerYAnchor),

            topVisitorSurface.trailingAnchor.constraint(equalTo: topSearchSurface.leadingAnchor, constant: -6),
            topVisitorSurface.centerYAnchor.constraint(equalTo: topRow.centerYAnchor),
            topVisitorSurface.leadingAnchor.constraint(greaterThanOrEqualTo: topAddFriendSurface.trailingAnchor, constant: 6),
        ])
    }

    private func setupBottomFloatingDock() {
        bottomOverlayContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bottomOverlayContainer)
        NSLayoutConstraint.activate([
            bottomOverlayContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            bottomOverlayContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            bottomOverlayContainer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            bottomOverlayContainer.heightAnchor.constraint(equalToConstant: 82),
        ])

        // Floating `功能` capsule above bottom-right dock (matches Image 1)
        featurePillSurface.translatesAutoresizingMaskIntoConstraints = false
        featurePillSurface.isUserInteractionEnabled = false
        configurePillChrome(
            featurePillSurface,
            symbol: "square.grid.2x2",
            title: "功能",
            height: 28,
            icons: &bottomGlassIcons,
            labels: &bottomGlassLabels
        )
        bottomOverlayContainer.addSubview(featurePillSurface)

        // Main 4-tab floating Liquid Glass capsule + independent circular search button
        dockCapsuleSurface.translatesAutoresizingMaskIntoConstraints = false
        allGlassSurfaces.append(dockCapsuleSurface)
        bottomOverlayContainer.addSubview(dockCapsuleSurface)

        dockSearchSurface.translatesAutoresizingMaskIntoConstraints = false
        dockSearchSurface.isUserInteractionEnabled = false
        configureCircleChrome(dockSearchSurface, symbol: "magnifyingglass", size: 42, into: &bottomGlassIcons)
        bottomOverlayContainer.addSubview(dockSearchSurface)

        NSLayoutConstraint.activate([
            dockSearchSurface.trailingAnchor.constraint(equalTo: bottomOverlayContainer.trailingAnchor),
            dockSearchSurface.bottomAnchor.constraint(equalTo: bottomOverlayContainer.bottomAnchor),

            dockCapsuleSurface.leadingAnchor.constraint(equalTo: bottomOverlayContainer.leadingAnchor),
            dockCapsuleSurface.trailingAnchor.constraint(equalTo: dockSearchSurface.leadingAnchor, constant: -8),
            dockCapsuleSurface.bottomAnchor.constraint(equalTo: bottomOverlayContainer.bottomAnchor),
            dockCapsuleSurface.heightAnchor.constraint(equalToConstant: 42),

            featurePillSurface.trailingAnchor.constraint(equalTo: bottomOverlayContainer.trailingAnchor),
            featurePillSurface.bottomAnchor.constraint(equalTo: dockSearchSurface.topAnchor, constant: -8),
        ])

        let dockStack = UIStackView()
        dockStack.axis = .horizontal
        dockStack.alignment = .fill
        dockStack.distribution = .fillEqually
        dockStack.spacing = 2
        dockStack.translatesAutoresizingMaskIntoConstraints = false
        dockCapsuleSurface.contentView.addSubview(dockStack)
        NSLayoutConstraint.activate([
            dockStack.topAnchor.constraint(equalTo: dockCapsuleSurface.contentView.topAnchor, constant: 3),
            dockStack.bottomAnchor.constraint(equalTo: dockCapsuleSurface.contentView.bottomAnchor, constant: -3),
            dockStack.leadingAnchor.constraint(equalTo: dockCapsuleSurface.contentView.leadingAnchor, constant: 4),
            dockStack.trailingAnchor.constraint(equalTo: dockCapsuleSurface.contentView.trailingAnchor, constant: -4),
        ])

        let dockSymbols = ["house", "person.2", "ellipsis.message", "person.fill"]
        for (idx, sym) in dockSymbols.enumerated() {
            let slot = UIControl()
            slot.tag = idx
            slot.addTarget(self, action: #selector(handleDockTabTapped(_:)), for: .touchUpInside)

            let selectionPlate = UIView()
            selectionPlate.translatesAutoresizingMaskIntoConstraints = false
            selectionPlate.isUserInteractionEnabled = false
            selectionPlate.layer.cornerRadius = 18
            selectionPlate.layer.cornerCurve = .continuous
            slot.addSubview(selectionPlate)

            let icon = makeSymbolImageView(sym, pointSize: 15.5, weight: .semibold)
            slot.addSubview(icon)

            NSLayoutConstraint.activate([
                selectionPlate.topAnchor.constraint(equalTo: slot.topAnchor),
                selectionPlate.bottomAnchor.constraint(equalTo: slot.bottomAnchor),
                selectionPlate.leadingAnchor.constraint(equalTo: slot.leadingAnchor, constant: 2),
                selectionPlate.trailingAnchor.constraint(equalTo: slot.trailingAnchor, constant: -2),
                icon.centerXAnchor.constraint(equalTo: slot.centerXAnchor),
                icon.centerYAnchor.constraint(equalTo: slot.centerYAnchor),
            ])

            if idx == 1 {
                friendsBadge.translatesAutoresizingMaskIntoConstraints = false
                friendsBadge.transform = CGAffineTransform(scaleX: 0.78, y: 0.78)
                slot.addSubview(friendsBadge)
                NSLayoutConstraint.activate([
                    friendsBadge.topAnchor.constraint(equalTo: slot.topAnchor, constant: -2),
                    friendsBadge.centerXAnchor.constraint(equalTo: slot.centerXAnchor, constant: 12),
                ])
            } else if idx == 2 {
                messagesBadge.translatesAutoresizingMaskIntoConstraints = false
                messagesBadge.transform = CGAffineTransform(scaleX: 0.78, y: 0.78)
                slot.addSubview(messagesBadge)
                NSLayoutConstraint.activate([
                    messagesBadge.topAnchor.constraint(equalTo: slot.topAnchor, constant: -2),
                    messagesBadge.centerXAnchor.constraint(equalTo: slot.centerXAnchor, constant: 12),
                ])
            }

            dockTabButtons.append(slot)
            dockTabSelectionViews.append(selectionPlate)
            dockTabIcons.append(icon)
            dockStack.addArrangedSubview(slot)
        }
    }

    // MARK: - Content Population

    private func applySnapshotContent() {
        displayNameLabel.text = snapshot.displayName
        handleLabel.text = snapshot.handleText
        regionLabel.text = snapshot.regionText

        avatarImageView.image = media.avatarImage
        avatarImageView.isHidden = (media.avatarImage == nil)
        avatarPlaceholderIcon.isHidden = (media.avatarImage != nil)

        friendsBadge.setCount(snapshot.dockFriendsBadge)
        messagesBadge.setCount(snapshot.dockMessagesBadge)

        rebuildStatsColumns()
        rebuildCategoryTabs()
        rebuildWorksGrid()
        updateDockSelectionVisuals()
    }

    private func rebuildStatsColumns() {
        statsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        statValueLabels.removeAll()
        statTitleLabels.removeAll()
        statDividers.removeAll()

        var columnViews: [UIView] = []
        for (idx, stat) in snapshot.stats.enumerated() {
            if idx > 0 {
                let divider = UIView()
                divider.translatesAutoresizingMaskIntoConstraints = false
                NSLayoutConstraint.activate([
                    divider.widthAnchor.constraint(equalToConstant: 0.5),
                    divider.heightAnchor.constraint(equalToConstant: 22),
                ])
                statDividers.append(divider)
                statsStack.addArrangedSubview(divider)
            }

            let col = UIStackView()
            col.axis = .vertical
            col.alignment = .center
            col.spacing = 1

            let valLbl = UILabel()
            valLbl.text = stat.value
            valLbl.font = .monospacedDigitSystemFont(ofSize: 14, weight: .bold)
            statValueLabels.append(valLbl)

            let titleLbl = UILabel()
            titleLbl.text = stat.label
            titleLbl.font = .systemFont(ofSize: 10, weight: .medium)
            statTitleLabels.append(titleLbl)

            col.addArrangedSubview(valLbl)
            col.addArrangedSubview(titleLbl)
            columnViews.append(col)
            statsStack.addArrangedSubview(col)
        }

        if let first = columnViews.first {
            for col in columnViews.dropFirst() {
                col.widthAnchor.constraint(equalTo: first.widthAnchor).isActive = true
            }
        }
    }

    private func rebuildCategoryTabs() {
        for old in tabSurfaces {
            allGlassSurfaces.removeAll { $0 === old }
        }
        tabsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        tabSurfaces.removeAll()
        tabHighlightViews.removeAll()
        tabLabels.removeAll()

        for (idx, title) in snapshot.tabs.enumerated() {
            let pill = LKGlassSurface(shape: .capsule, style: .clear)
            pill.translatesAutoresizingMaskIntoConstraints = false
            pill.tag = idx
            allGlassSurfaces.append(pill)

            let highlight = UIView()
            highlight.translatesAutoresizingMaskIntoConstraints = false
            highlight.isUserInteractionEnabled = false
            pill.contentView.addSubview(highlight)

            let label = UILabel()
            label.translatesAutoresizingMaskIntoConstraints = false
            label.text = title
            label.font = .systemFont(ofSize: 11.5, weight: .semibold)
            pill.contentView.addSubview(label)

            NSLayoutConstraint.activate([
                pill.heightAnchor.constraint(equalToConstant: 28),
                highlight.topAnchor.constraint(equalTo: pill.contentView.topAnchor),
                highlight.leadingAnchor.constraint(equalTo: pill.contentView.leadingAnchor),
                highlight.trailingAnchor.constraint(equalTo: pill.contentView.trailingAnchor),
                highlight.bottomAnchor.constraint(equalTo: pill.contentView.bottomAnchor),

                label.leadingAnchor.constraint(equalTo: pill.contentView.leadingAnchor, constant: 12),
                label.trailingAnchor.constraint(equalTo: pill.contentView.trailingAnchor, constant: -12),
                label.centerYAnchor.constraint(equalTo: pill.contentView.centerYAnchor),
            ])

            let tap = UITapGestureRecognizer(target: self, action: #selector(handleCategoryTabTapped(_:)))
            pill.addGestureRecognizer(tap)

            tabSurfaces.append(pill)
            tabHighlightViews.append(highlight)
            tabLabels.append(label)
            tabsStack.addArrangedSubview(pill)
        }
    }

    private func rebuildWorksGrid() {
        worksGridStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        workTileViews.removeAll()

        let columns = 3
        let items = snapshot.works
        var rowStart = 0
        while rowStart < items.count {
            let rowStack = UIStackView()
            rowStack.axis = .horizontal
            rowStack.spacing = 6
            rowStack.distribution = .fillEqually
            for col in 0..<columns {
                let idx = rowStart + col
                if idx < items.count {
                    let tile = LKPreviewWorkTileView(item: items[idx], thumbnail: media.workThumbnails[idx])
                    tile.translatesAutoresizingMaskIntoConstraints = false
                    tile.heightAnchor.constraint(equalTo: tile.widthAnchor, multiplier: 1.32).isActive = true
                    workTileViews.append(tile)
                    rowStack.addArrangedSubview(tile)
                } else {
                    let spacer = UIView()
                    spacer.isUserInteractionEnabled = false
                    rowStack.addArrangedSubview(spacer)
                }
            }
            worksGridStack.addArrangedSubview(rowStack)
            rowStart += columns
        }
    }

    // MARK: - Interactive Preview Taps

    @objc private func handleCategoryTabTapped(_ recognizer: UITapGestureRecognizer) {
        guard let pill = recognizer.view, pill.tag != selectedTabIndex else { return }
        selectedTabIndex = pill.tag
        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            self.applyMiddleGlassInkColors()
        }
    }

    @objc private func handleDockTabTapped(_ sender: UIControl) {
        guard sender.tag != selectedDockIndex else { return }
        selectedDockIndex = sender.tag
        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            self.updateDockSelectionVisuals()
        }
    }

    // MARK: - Adaptive Contrast & Live Global Glass Sync

    private func registerObservers() {
        if #available(iOS 17.0, *) {
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: LKProfileGlassPreviewView, _) in
                self.refreshAdaptiveInk(force: true)
            }
        }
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

    @objc private func handleGlobalGlassUpdated() {
        refreshAdaptiveInk(force: false)
    }

    private func refreshAdaptiveInk(force: Bool) {
        let isDarkUI = (traitCollection.userInterfaceStyle == .dark)
        layer.borderColor = (isDarkUI ? UIColor.white.withAlphaComponent(0.20) : UIColor.black.withAlphaComponent(0.10)).cgColor

        let zones = backdropView.effectiveZones
        let optics = LKGlobalGlassThemeController.shared.resolvedOptics(isDark: isDarkUI)

        let nextTop = LKPreviewAdaptiveInkResolver.resolveGlassInkPolarity(
            backdropLuminance: zones.topChrome,
            glassTintAlpha: optics.tier1TintAlpha,
            isDarkGlassTint: isDarkUI,
            current: topChromePolarity,
            resolver: hysteresis
        )
        let nextMiddleBare = hysteresis.resolve(luminance: zones.middleContent, currentPolarity: middleBarePolarity)
        let nextMiddleGlass = LKPreviewAdaptiveInkResolver.resolveGlassInkPolarity(
            backdropLuminance: zones.middleContent,
            glassTintAlpha: optics.tier1TintAlpha,
            isDarkGlassTint: isDarkUI,
            current: middleGlassPolarity,
            resolver: hysteresis
        )
        let nextBottom = LKPreviewAdaptiveInkResolver.resolveGlassInkPolarity(
            backdropLuminance: zones.bottomDock,
            glassTintAlpha: optics.tier1TintAlpha,
            isDarkGlassTint: isDarkUI,
            current: bottomDockPolarity,
            resolver: hysteresis
        )

        if force || nextTop != topChromePolarity {
            topChromePolarity = nextTop
            applyTopChromeInkColors()
        }
        if force || nextMiddleBare != middleBarePolarity {
            middleBarePolarity = nextMiddleBare
            applyMiddleBareInkColors()
        }
        if force || nextMiddleGlass != middleGlassPolarity {
            middleGlassPolarity = nextMiddleGlass
            applyMiddleGlassInkColors()
        }
        if force || nextBottom != bottomDockPolarity {
            bottomDockPolarity = nextBottom
            applyBottomDockInkColors()
        }
    }

    private func primaryInk(for polarity: TextPolarity) -> UIColor {
        polarity == .darkInkOnLightGlass
            ? UIColor(red: 0.067, green: 0.075, blue: 0.082, alpha: 1.0)
            : .white
    }

    private func secondaryInk(for polarity: TextPolarity) -> UIColor {
        polarity == .darkInkOnLightGlass
            ? UIColor(red: 0.067, green: 0.075, blue: 0.082, alpha: 0.72)
            : UIColor.white.withAlphaComponent(0.76)
    }

    private func applyTopChromeInkColors() {
        let ink = primaryInk(for: topChromePolarity)
        for icon in topChromeIcons { icon.tintColor = ink }
        for lbl in topChromeLabels { lbl.textColor = ink }
    }

    private func applyMiddleBareInkColors() {
        let primary = primaryInk(for: middleBarePolarity)
        let secondary = secondaryInk(for: middleBarePolarity)
        displayNameLabel.textColor = primary
        handleLabel.textColor = secondary
        footerLabel.textColor = secondary
        scrollView.indicatorStyle = (middleBarePolarity == .darkInkOnLightGlass) ? .black : .white
    }

    private func applyMiddleGlassInkColors() {
        let primary = primaryInk(for: middleGlassPolarity)
        let secondary = secondaryInk(for: middleGlassPolarity)
        let dividerColor = primary.withAlphaComponent(0.22)
        let activeTabFill = (middleGlassPolarity == .darkInkOnLightGlass)
            ? UIColor.black.withAlphaComponent(0.11)
            : UIColor.white.withAlphaComponent(0.24)

        for icon in middleGlassIcons { icon.tintColor = primary }
        for lbl in middleGlassLabels { lbl.textColor = primary }
        for lbl in statValueLabels { lbl.textColor = primary }
        for lbl in statTitleLabels { lbl.textColor = secondary }
        for div in statDividers { div.backgroundColor = dividerColor }

        for (idx, lbl) in tabLabels.enumerated() {
            let isSelected = (idx == selectedTabIndex)
            lbl.textColor = isSelected ? primary : secondary
            tabHighlightViews[idx].backgroundColor = isSelected ? activeTabFill : .clear
        }
    }

    private func applyBottomDockInkColors() {
        let ink = primaryInk(for: bottomDockPolarity)
        for icon in bottomGlassIcons { icon.tintColor = ink }
        for lbl in bottomGlassLabels { lbl.textColor = ink }
        updateDockSelectionVisuals()
    }

    private func updateDockSelectionVisuals() {
        let isDarkInk = (bottomDockPolarity == .darkInkOnLightGlass)
        let unselectedInk = primaryInk(for: bottomDockPolarity)
        let selectedPlateColor = isDarkInk
            ? UIColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 0.86)
            : UIColor.white.withAlphaComponent(0.88)
        let selectedIconColor: UIColor = isDarkInk ? .white : UIColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 1.0)

        for idx in dockTabIcons.indices {
            let isSelected = (idx == selectedDockIndex)
            dockTabSelectionViews[idx].backgroundColor = isSelected ? selectedPlateColor : .clear
            dockTabIcons[idx].tintColor = isSelected ? selectedIconColor : unselectedInk
        }
    }

    // MARK: - Compact Chrome Helpers

    private func makeSymbolImageView(_ symbolName: String, pointSize: CGFloat, weight: UIImage.SymbolWeight) -> UIImageView {
        let iv = UIImageView()
        iv.translatesAutoresizingMaskIntoConstraints = false
        iv.image = UIImage(
            systemName: symbolName,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        )
        iv.contentMode = .scaleAspectFit
        iv.isUserInteractionEnabled = false
        return iv
    }

    private func configureCircleChrome(
        _ surface: LKGlassSurface,
        symbol: String,
        size: CGFloat,
        into iconBucket: inout [UIImageView]
    ) {
        allGlassSurfaces.append(surface)
        let icon = makeSymbolImageView(symbol, pointSize: size * 0.44, weight: .semibold)
        iconBucket.append(icon)
        surface.contentView.addSubview(icon)
        NSLayoutConstraint.activate([
            surface.widthAnchor.constraint(equalToConstant: size),
            surface.heightAnchor.constraint(equalToConstant: size),
            icon.centerXAnchor.constraint(equalTo: surface.contentView.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: surface.contentView.centerYAnchor),
        ])
    }

    private func configurePillChrome(
        _ surface: LKGlassSurface,
        symbol: String?,
        title: String,
        height: CGFloat,
        icons iconBucket: inout [UIImageView],
        labels labelBucket: inout [UILabel]
    ) {
        allGlassSurfaces.append(surface)
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.isUserInteractionEnabled = false

        if let symbol {
            let icon = makeSymbolImageView(symbol, pointSize: 11.5, weight: .semibold)
            iconBucket.append(icon)
            stack.addArrangedSubview(icon)
        }

        let label = UILabel()
        label.text = title
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        labelBucket.append(label)
        stack.addArrangedSubview(label)

        surface.contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            surface.heightAnchor.constraint(equalToConstant: height),
            stack.leadingAnchor.constraint(equalTo: surface.contentView.leadingAnchor, constant: 9),
            stack.trailingAnchor.constraint(equalTo: surface.contentView.trailingAnchor, constant: -9),
            stack.centerYAnchor.constraint(equalTo: surface.contentView.centerYAnchor),
        ])
    }
}
#endif
