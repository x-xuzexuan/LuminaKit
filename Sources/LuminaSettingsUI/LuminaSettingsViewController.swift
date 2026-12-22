#if canImport(UIKit)
import UIKit
import PhotosUI
import LuminaCore
import LKGlassKit
import CustomBackdrop
import HostBridge
#if ENABLE_RECALL_VAULT
import LocalRecallVault
#endif

/// Unified LuminaKit Settings home screen matching the clean inset-grouped visual design:
/// - Floating circular back button (`<`) at top-left
/// - Centered profile header (current host avatar, display name, numeric ID, signature; safe fallback when unavailable)
/// - Live-filtering pill search bar (`搜索`)
/// - Rounded white grouped cards with subtle icon containers, optional status pills (`暂未开放`), and disclosure chevrons
/// - Pushes dedicated sub-pages containing every real LuminaKit M2+ control (zero audio, instant rollback).
@MainActor
public final class LuminaSettingsViewController: UIViewController, UISheetPresentationControllerDelegate, UITextFieldDelegate {
    private let configStore: LuminaConfigStore
    private let wallpaperStore: LKWallpaperStore
    private let diagnosticProvider: () -> LKHostDiagnosticSnapshot
    private let explicitProfile: LKHostUserProfile?
    /// Optional host UI polarity captured from the presenting screen (e.g. Douyin Settings in-app Light theme
    /// while the window carries a Dark override) so `.system` appearance matches what the user actually sees.
    public var preferredHostInterfaceStyle: UIUserInterfaceStyle?

    public var onRequestClose: (() -> Void)?
    public var onPreviewDMBanner: (() -> Void)?
    public var onWillAppear: (() -> Void)?
    public var onDidAppear: (() -> Void)?
    public var onWillDisappear: (() -> Void)?
    /// Fired reliably on button-close, pop-back, AND interactive swipe-down dismissal.
    public var onDidDismiss: (() -> Void)?
    private var hasNotifiedDismiss = false
    private var didHideNavBarOnEnter = false
    private var previousNavBarHidden = false

    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()
    private let sectionsStack = UIStackView()
    private let emptyStateLabel = UILabel()

    private let backButton = UIButton(type: .system)
    private let avatarShadowContainer = UIView()
    private let avatarImageView = UIImageView()
    private let nameLabel = UILabel()
    private let idLabel = UILabel()
    private let bioLabel = UILabel()

    private let searchContainer = UIView()
    private let searchField = UITextField()
    private let clearSearchButton = UIButton(type: .system)

    private var activeQuery: String = ""
    private var loadedAvatarURL: URL?

    public init(
        configStore: LuminaConfigStore,
        wallpaperStore: LKWallpaperStore = .shared,
        diagnosticProvider: @escaping () -> LKHostDiagnosticSnapshot = { LKHostLifecycleObserver.shared.diagnosticSnapshot },
        userProfile: LKHostUserProfile? = nil
    ) {
        self.configStore = configStore
        self.wallpaperStore = wallpaperStore
        self.diagnosticProvider = diagnosticProvider
        self.explicitProfile = userProfile
        super.init(nibName: nil, bundle: nil)
        hidesBottomBarWhenPushed = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        setupLayout()
        registerObservers()
        applyTheme()

        if #available(iOS 17.0, *) {
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: LuminaSettingsViewController, _) in
                self.applyTheme()
                self.rebuildMenu()
            }
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await self.wallpaperStore.loadSavedIfNeeded()
            self.rebuildMenu()
        }

        refreshProfileHeader()
        rebuildMenu()
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        hasNotifiedDismiss = false
        if let nav = navigationController {
            if !didHideNavBarOnEnter {
                previousNavBarHidden = nav.isNavigationBarHidden
                didHideNavBarOnEnter = true
            }
            nav.setNavigationBarHidden(true, animated: animated)
        }
        if presentationController?.delegate == nil {
            presentationController?.delegate = self
        }
        syncAppearanceOverride()
        refreshProfileHeader()
        rebuildMenu()
        onWillAppear?()
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        onDidAppear?()
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // Restore host navigation bar when popping back to Douyin's Settings screen.
        if isMovingFromParent, let nav = navigationController, didHideNavBarOnEnter {
            nav.setNavigationBarHidden(previousNavBarHidden, animated: animated)
        }
        onWillDisappear?()
    }

    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isMovingFromParent || isBeingDismissed || (presentingViewController == nil && navigationController == nil) {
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

    private func resolvedEffectiveSystemStyle() -> UIUserInterfaceStyle {
        if let screenStyle = view.window?.windowScene?.screen.traitCollection.userInterfaceStyle,
           screenStyle != .unspecified {
            return screenStyle
        }
        if let host = preferredHostInterfaceStyle, host != .unspecified {
            return host
        }
        return traitCollection.userInterfaceStyle
    }

    private func syncAppearanceOverride() {
        switch configStore.config.appearanceMode {
        case .system:
            // Respect the real iOS system style (never let a host window override trap Settings in Dark mode).
            let target = resolvedEffectiveSystemStyle()
            overrideUserInterfaceStyle = target
            navigationController?.overrideUserInterfaceStyle = target
        case .light:
            overrideUserInterfaceStyle = .light
            navigationController?.overrideUserInterfaceStyle = .light
        case .dark:
            overrideUserInterfaceStyle = .dark
            navigationController?.overrideUserInterfaceStyle = .dark
        }
        applyTheme()
    }

    private func registerObservers() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleExternalChanged),
            name: LKWallpaperStore.didChangeNotification,
            object: wallpaperStore
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleExternalChanged),
            name: LKGlobalGlassThemeController.didChangeNotification,
            object: nil
        )
    }

    @objc private func handleExternalChanged() {
        syncAppearanceOverride()
        rebuildMenu()
    }

    // MARK: - Layout

    private func setupLayout() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        scrollView.keyboardDismissMode = .onDrag
        scrollView.contentInsetAdjustmentBehavior = .automatic
        view.addSubview(scrollView)

        contentStack.axis = .vertical
        contentStack.alignment = .fill
        contentStack.spacing = 18
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(contentStack)

        // Tap outside search to dismiss keyboard
        let tapBg = UITapGestureRecognizer(target: self, action: #selector(dismissKeyboard))
        tapBg.cancelsTouchesInView = false
        scrollView.addGestureRecognizer(tapBg)

        // Profile header
        let profileStack = UIStackView()
        profileStack.axis = .vertical
        profileStack.alignment = .center
        profileStack.spacing = 6

        avatarShadowContainer.translatesAutoresizingMaskIntoConstraints = false
        avatarShadowContainer.layer.shadowColor = UIColor.black.cgColor
        avatarShadowContainer.layer.shadowOpacity = 0.08
        avatarShadowContainer.layer.shadowRadius = 12
        avatarShadowContainer.layer.shadowOffset = CGSize(width: 0, height: 4)

        avatarImageView.translatesAutoresizingMaskIntoConstraints = false
        avatarImageView.layer.cornerRadius = 44
        avatarImageView.layer.masksToBounds = true
        avatarImageView.clipsToBounds = true
        avatarImageView.contentMode = .scaleAspectFill
        avatarImageView.backgroundColor = .tertiarySystemFill
        avatarShadowContainer.addSubview(avatarImageView)

        NSLayoutConstraint.activate([
            avatarShadowContainer.widthAnchor.constraint(equalToConstant: 88),
            avatarShadowContainer.heightAnchor.constraint(equalToConstant: 88),
            avatarImageView.topAnchor.constraint(equalTo: avatarShadowContainer.topAnchor),
            avatarImageView.leadingAnchor.constraint(equalTo: avatarShadowContainer.leadingAnchor),
            avatarImageView.trailingAnchor.constraint(equalTo: avatarShadowContainer.trailingAnchor),
            avatarImageView.bottomAnchor.constraint(equalTo: avatarShadowContainer.bottomAnchor),
        ])

        nameLabel.font = .systemFont(ofSize: 23, weight: .bold)
        nameLabel.textAlignment = .center
        nameLabel.numberOfLines = 1

        idLabel.font = .systemFont(ofSize: 15, weight: .regular)
        idLabel.textColor = .secondaryLabel
        idLabel.textAlignment = .center
        idLabel.numberOfLines = 1

        bioLabel.font = .systemFont(ofSize: 14, weight: .regular)
        bioLabel.textColor = .secondaryLabel
        bioLabel.textAlignment = .center
        bioLabel.numberOfLines = 2

        profileStack.addArrangedSubview(avatarShadowContainer)
        profileStack.setCustomSpacing(14, after: avatarShadowContainer)
        profileStack.addArrangedSubview(nameLabel)
        profileStack.setCustomSpacing(4, after: nameLabel)
        profileStack.addArrangedSubview(idLabel)
        profileStack.setCustomSpacing(2, after: idLabel)
        profileStack.addArrangedSubview(bioLabel)

        contentStack.addArrangedSubview(profileStack)
        contentStack.setCustomSpacing(20, after: profileStack)

        // Pill search bar
        searchContainer.translatesAutoresizingMaskIntoConstraints = false
        searchContainer.layer.cornerRadius = 22
        searchContainer.layer.cornerCurve = .continuous
        searchContainer.layer.shadowColor = UIColor.black.cgColor
        searchContainer.layer.shadowOpacity = 0.04
        searchContainer.layer.shadowRadius = 8
        searchContainer.layer.shadowOffset = CGSize(width: 0, height: 2)

        let magIcon = UIImageView(image: UIImage(
            systemName: "magnifyingglass",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)
        ))
        magIcon.translatesAutoresizingMaskIntoConstraints = false
        magIcon.tintColor = .secondaryLabel
        magIcon.contentMode = .scaleAspectFit
        searchContainer.addSubview(magIcon)

        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.placeholder = "搜索"
        searchField.font = .systemFont(ofSize: 16, weight: .regular)
        searchField.returnKeyType = .search
        searchField.clearButtonMode = .never
        searchField.delegate = self
        searchField.addTarget(self, action: #selector(handleSearchChanged), for: .editingChanged)
        searchContainer.addSubview(searchField)

        clearSearchButton.translatesAutoresizingMaskIntoConstraints = false
        clearSearchButton.setImage(UIImage(
            systemName: "xmark.circle.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)
        ), for: .normal)
        clearSearchButton.tintColor = .tertiaryLabel
        clearSearchButton.isHidden = true
        clearSearchButton.addTarget(self, action: #selector(handleClearSearch), for: .touchUpInside)
        searchContainer.addSubview(clearSearchButton)

        NSLayoutConstraint.activate([
            searchContainer.heightAnchor.constraint(equalToConstant: 44),
            magIcon.leadingAnchor.constraint(equalTo: searchContainer.leadingAnchor, constant: 15),
            magIcon.centerYAnchor.constraint(equalTo: searchContainer.centerYAnchor),
            magIcon.widthAnchor.constraint(equalToConstant: 20),
            magIcon.heightAnchor.constraint(equalToConstant: 20),

            clearSearchButton.trailingAnchor.constraint(equalTo: searchContainer.trailingAnchor, constant: -12),
            clearSearchButton.centerYAnchor.constraint(equalTo: searchContainer.centerYAnchor),
            clearSearchButton.widthAnchor.constraint(equalToConstant: 24),
            clearSearchButton.heightAnchor.constraint(equalToConstant: 24),

            searchField.leadingAnchor.constraint(equalTo: magIcon.trailingAnchor, constant: 10),
            searchField.trailingAnchor.constraint(equalTo: clearSearchButton.leadingAnchor, constant: -6),
            searchField.centerYAnchor.constraint(equalTo: searchContainer.centerYAnchor),
            searchField.heightAnchor.constraint(equalToConstant: 36),
        ])

        contentStack.addArrangedSubview(searchContainer)
        contentStack.setCustomSpacing(22, after: searchContainer)

        // Sections container
        sectionsStack.axis = .vertical
        sectionsStack.alignment = .fill
        sectionsStack.spacing = 22
        contentStack.addArrangedSubview(sectionsStack)

        emptyStateLabel.text = "未找到相关设置"
        emptyStateLabel.font = .systemFont(ofSize: 15, weight: .regular)
        emptyStateLabel.textColor = .secondaryLabel
        emptyStateLabel.textAlignment = .center
        emptyStateLabel.isHidden = true
        contentStack.addArrangedSubview(emptyStateLabel)

        // Floating circular back button (top-left)
        backButton.translatesAutoresizingMaskIntoConstraints = false
        let backConfig = UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        backButton.setImage(UIImage(systemName: "chevron.left", withConfiguration: backConfig), for: .normal)
        backButton.layer.cornerRadius = 20
        backButton.layer.shadowColor = UIColor.black.cgColor
        backButton.layer.shadowOpacity = 0.08
        backButton.layer.shadowRadius = 10
        backButton.layer.shadowOffset = CGSize(width: 0, height: 3)
        backButton.accessibilityLabel = "返回"
        backButton.addTarget(self, action: #selector(handleBackTapped), for: .touchUpInside)
        view.addSubview(backButton)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            contentStack.topAnchor.constraint(equalTo: scrollView.topAnchor, constant: 60),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor, constant: 16),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor, constant: -16),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor, constant: -40),
            contentStack.widthAnchor.constraint(equalTo: scrollView.widthAnchor, constant: -32),

            backButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            backButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            backButton.widthAnchor.constraint(equalToConstant: 40),
            backButton.heightAnchor.constraint(equalToConstant: 40),
        ])
    }

    private func applyTheme() {
        let isDark = (overrideUserInterfaceStyle == .dark)
            || (overrideUserInterfaceStyle == .unspecified && traitCollection.userInterfaceStyle == .dark)
        let bg = isDark ? UIColor.black : UIColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 1.0)
        let cardBg = isDark ? UIColor(white: 0.11, alpha: 1.0) : UIColor.white
        let primaryInk: UIColor = isDark ? .white : UIColor(white: 0.08, alpha: 1.0)
        let secondaryInk: UIColor = isDark ? UIColor(white: 0.65, alpha: 1.0) : UIColor(white: 0.42, alpha: 1.0)
        view.backgroundColor = bg
        backButton.backgroundColor = cardBg
        backButton.tintColor = primaryInk
        searchContainer.backgroundColor = cardBg
        searchField.textColor = primaryInk
        searchField.attributedPlaceholder = NSAttributedString(
            string: "搜索",
            attributes: [.foregroundColor: secondaryInk]
        )
        nameLabel.textColor = primaryInk
        idLabel.textColor = secondaryInk
        bioLabel.textColor = secondaryInk
    }

    // MARK: - Profile Header

    private func refreshProfileHeader() {
        let profile = explicitProfile ?? LKHostUserProfile.currentHostProfile()
        nameLabel.text = profile.displayName
        idLabel.text = profile.subtitleID
        if let bio = profile.bio, !bio.isEmpty {
            bioLabel.text = bio
            bioLabel.isHidden = false
        } else {
            bioLabel.isHidden = true
        }

        if let url = profile.avatarURL {
            if loadedAvatarURL != url {
                loadedAvatarURL = url
                setFallbackAvatar()
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    guard let (data, response) = try? await URLSession.shared.data(from: url),
                          let http = response as? HTTPURLResponse,
                          (200..<300).contains(http.statusCode),
                          let image = UIImage(data: data),
                          self.loadedAvatarURL == url else {
                        return
                    }
                    self.avatarImageView.contentMode = .scaleAspectFill
                    self.avatarImageView.image = image
                }
            }
        } else {
            loadedAvatarURL = nil
            setFallbackAvatar()
        }
    }

    private func setFallbackAvatar() {
        let cfg = UIImage.SymbolConfiguration(pointSize: 36, weight: .regular)
        avatarImageView.contentMode = .center
        avatarImageView.image = UIImage(systemName: "person.fill", withConfiguration: cfg)
        avatarImageView.tintColor = .secondaryLabel
        avatarImageView.backgroundColor = .tertiarySystemFill
    }

    // MARK: - Menu Rendering

    private func rebuildMenu() {
        for sub in sectionsStack.arrangedSubviews {
            sectionsStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        let sections = LKSettingsMenuCatalog.filteredSections(query: activeQuery)
        emptyStateLabel.isHidden = !sections.isEmpty

        let isDark = (overrideUserInterfaceStyle == .dark)
            || (overrideUserInterfaceStyle == .unspecified && traitCollection.userInterfaceStyle == .dark)
        let cardBg = isDark ? UIColor.secondarySystemGroupedBackground : UIColor.white
        let cfg = configStore.config

        for section in sections {
            let groupStack = UIStackView()
            groupStack.axis = .vertical
            groupStack.alignment = .fill
            groupStack.spacing = 8

            let header = UILabel()
            header.text = section.title
            header.font = .systemFont(ofSize: 13.5, weight: .regular)
            header.textColor = .secondaryLabel

            let headerWrap = UIView()
            headerWrap.addSubview(header)
            header.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                header.leadingAnchor.constraint(equalTo: headerWrap.leadingAnchor, constant: 14),
                header.trailingAnchor.constraint(equalTo: headerWrap.trailingAnchor, constant: -14),
                header.topAnchor.constraint(equalTo: headerWrap.topAnchor),
                header.bottomAnchor.constraint(equalTo: headerWrap.bottomAnchor),
            ])
            groupStack.addArrangedSubview(headerWrap)

            let card = UIView()
            card.backgroundColor = cardBg
            card.layer.cornerRadius = 22
            card.layer.cornerCurve = .continuous
            card.clipsToBounds = true

            let rowsStack = UIStackView()
            rowsStack.axis = .vertical
            rowsStack.alignment = .fill
            rowsStack.spacing = 0
            rowsStack.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(rowsStack)

            NSLayoutConstraint.activate([
                rowsStack.topAnchor.constraint(equalTo: card.topAnchor),
                rowsStack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
                rowsStack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
                rowsStack.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            ])

            for (idx, item) in section.items.enumerated() {
                let badge = resolvedBadgeText(for: item, config: cfg)
                let isPillBadge = !item.isAvailable
                let row = LKSettingsMenuRowButton(
                    title: item.title,
                    symbolName: item.symbolName,
                    badgeText: badge,
                    isPillBadge: isPillBadge
                )
                row.onTap = { [weak self] in
                    self?.handleSelectItem(item)
                }
                rowsStack.addArrangedSubview(row)

                if idx < section.items.count - 1 {
                    let sepWrap = UIView()
                    sepWrap.translatesAutoresizingMaskIntoConstraints = false
                    let sep = UIView()
                    sep.translatesAutoresizingMaskIntoConstraints = false
                    sep.backgroundColor = .separator.withAlphaComponent(isDark ? 0.45 : 0.32)
                    sepWrap.addSubview(sep)
                    NSLayoutConstraint.activate([
                        sepWrap.heightAnchor.constraint(equalToConstant: 0.5),
                        sep.leadingAnchor.constraint(equalTo: sepWrap.leadingAnchor, constant: 60),
                        sep.trailingAnchor.constraint(equalTo: sepWrap.trailingAnchor, constant: -16),
                        sep.topAnchor.constraint(equalTo: sepWrap.topAnchor),
                        sep.bottomAnchor.constraint(equalTo: sepWrap.bottomAnchor),
                    ])
                    rowsStack.addArrangedSubview(sepWrap)
                }
            }

            groupStack.addArrangedSubview(card)
            sectionsStack.addArrangedSubview(groupStack)
        }
    }

    private func resolvedBadgeText(for item: LKSettingsMenuItem, config: LuminaConfig) -> String? {
        if let fixed = item.badgeText {
            return fixed
        }
        switch item.id {
        case .liquidGlass:
            return "\(config.glassMaterial.transparencyPercent)%"
        case .modulesAndDock:
            if !config.masterEnabled { return "已关闭" }
            return config.glassDockEnabled ? "已开启" : "仅总控"
        case .backdropAndAppearance:
            if !config.backdropMasterEnabled { return "已关闭" }
            return wallpaperStore.hasWallpaper ? "已设壁纸" : "默认"
        case .dmNotifications:
            return config.dmNotification.enabled ? "已开启" : "已关闭"
        case .messagesCanvas:
            return config.messagesCanvasEnabled ? "已开启" : "已关闭"
        case .profileAndFriends:
            return config.profileCanvasEnabled ? "已开启" : "已关闭"
        case .xStylePlayer:
            return config.xHomeFeedEnabled ? "已开启" : "已关闭"
        case .diagnosticsAndReset:
            return LKSettingsEntryFormatting.shortVersionBadge(from: LuminaVersion.semanticVersion)
        default:
            return nil
        }
    }

    // MARK: - Actions & Navigation

    @objc private func dismissKeyboard() {
        view.endEditing(true)
    }

    @objc private func handleSearchChanged() {
        activeQuery = searchField.text ?? ""
        clearSearchButton.isHidden = activeQuery.isEmpty
        rebuildMenu()
    }

    @objc private func handleClearSearch() {
        searchField.text = ""
        activeQuery = ""
        clearSearchButton.isHidden = true
        rebuildMenu()
    }

    public func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    @objc private func handleBackTapped() {
        if let nav = navigationController, nav.viewControllers.first !== self {
            nav.popViewController(animated: true)
        } else if let onRequestClose {
            onRequestClose()
        } else {
            dismiss(animated: true) { [weak self] in
                self?.notifyDismissIfNeeded()
            }
        }
    }

    private func handleSelectItem(_ item: LKSettingsMenuItem) {
        view.endEditing(true)
        guard item.isAvailable else {
            let alert = UIAlertController(
                title: item.title,
                message: "该模块将在后续版本开放，当前版本（\(LKSettingsEntryFormatting.shortVersionBadge(from: LuminaVersion.semanticVersion))）已包含液态玻璃、悬浮底栏、自定义壁纸与诊断能力。",
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: "知道了", style: .default))
            present(alert, animated: true)
            return
        }

        let detailVC = LKSettingsDetailViewController(
            destination: item.id,
            title: item.title,
            configStore: configStore,
            wallpaperStore: wallpaperStore,
            diagnosticProvider: diagnosticProvider,
            onPreviewDMBanner: onPreviewDMBanner,
            preferredHostInterfaceStyle: preferredHostInterfaceStyle
        )
        if let nav = navigationController {
            nav.pushViewController(detailVC, animated: true)
        } else {
            let nav = UINavigationController(rootViewController: detailVC)
            nav.modalPresentationStyle = .pageSheet
            nav.setNavigationBarHidden(true, animated: false)
            present(nav, animated: true)
        }
    }
}

// MARK: - Menu Row Button

@MainActor
private final class LKSettingsMenuRowButton: UIControl {
    var onTap: (() -> Void)?

    private let iconBox = UIView()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let badgeContainer = UIView()
    private let badgeLabel = UILabel()
    private let plainValueLabel = UILabel()
    private let chevronView = UIImageView()

    init(title: String, symbolName: String, badgeText: String?, isPillBadge: Bool) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setupUI(title: title, symbolName: symbolName, badgeText: badgeText, isPillBadge: isPillBadge)
        addTarget(self, action: #selector(handleTap), for: .touchUpInside)
        addTarget(self, action: #selector(handleDown), for: [.touchDown, .touchDragEnter])
        addTarget(self, action: #selector(handleUp), for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func setupUI(title: String, symbolName: String, badgeText: String?, isPillBadge: Bool) {
        backgroundColor = .clear

        iconBox.translatesAutoresizingMaskIntoConstraints = false
        iconBox.backgroundColor = .tertiarySystemFill
        iconBox.layer.cornerRadius = 9
        iconBox.layer.cornerCurve = .continuous
        iconBox.layer.masksToBounds = true
        iconBox.isUserInteractionEnabled = false
        addSubview(iconBox)

        let iconCfg = UIImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.image = UIImage(systemName: symbolName, withConfiguration: iconCfg)
            ?? UIImage(systemName: "circle", withConfiguration: iconCfg)
        iconView.contentMode = .scaleAspectFit
        iconView.tintColor = .label
        iconBox.addSubview(iconView)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = title
        titleLabel.font = .systemFont(ofSize: 16, weight: .medium)
        titleLabel.textColor = .label
        titleLabel.isUserInteractionEnabled = false
        addSubview(titleLabel)

        let chevronCfg = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        chevronView.translatesAutoresizingMaskIntoConstraints = false
        chevronView.image = UIImage(systemName: "chevron.right", withConfiguration: chevronCfg)
        chevronView.contentMode = .scaleAspectFit
        chevronView.tintColor = .tertiaryLabel
        chevronView.isUserInteractionEnabled = false
        addSubview(chevronView)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 58),

            iconBox.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            iconBox.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconBox.widthAnchor.constraint(equalToConstant: 32),
            iconBox.heightAnchor.constraint(equalToConstant: 32),

            iconView.centerXAnchor.constraint(equalTo: iconBox.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconBox.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 20),
            iconView.heightAnchor.constraint(equalToConstant: 20),

            titleLabel.leadingAnchor.constraint(equalTo: iconBox.trailingAnchor, constant: 12),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            chevronView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            chevronView.centerYAnchor.constraint(equalTo: centerYAnchor),
            chevronView.widthAnchor.constraint(equalToConstant: 10),
        ])

        if let badgeText, !badgeText.isEmpty {
            if isPillBadge {
                badgeContainer.translatesAutoresizingMaskIntoConstraints = false
                badgeContainer.backgroundColor = .tertiarySystemFill
                badgeContainer.layer.cornerRadius = 11
                badgeContainer.layer.cornerCurve = .continuous
                badgeContainer.layer.masksToBounds = true
                badgeContainer.isUserInteractionEnabled = false
                addSubview(badgeContainer)

                badgeLabel.translatesAutoresizingMaskIntoConstraints = false
                badgeLabel.text = badgeText
                badgeLabel.font = .systemFont(ofSize: 12, weight: .medium)
                badgeLabel.textColor = .secondaryLabel
                badgeContainer.addSubview(badgeLabel)

                NSLayoutConstraint.activate([
                    badgeContainer.trailingAnchor.constraint(equalTo: chevronView.leadingAnchor, constant: -10),
                    badgeContainer.centerYAnchor.constraint(equalTo: centerYAnchor),
                    badgeContainer.heightAnchor.constraint(equalToConstant: 22),

                    badgeLabel.leadingAnchor.constraint(equalTo: badgeContainer.leadingAnchor, constant: 9),
                    badgeLabel.trailingAnchor.constraint(equalTo: badgeContainer.trailingAnchor, constant: -9),
                    badgeLabel.centerYAnchor.constraint(equalTo: badgeContainer.centerYAnchor),

                    titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: badgeContainer.leadingAnchor, constant: -10),
                ])
            } else {
                plainValueLabel.translatesAutoresizingMaskIntoConstraints = false
                plainValueLabel.text = badgeText
                plainValueLabel.font = .systemFont(ofSize: 13.5, weight: .regular)
                plainValueLabel.textColor = .secondaryLabel
                plainValueLabel.isUserInteractionEnabled = false
                addSubview(plainValueLabel)

                NSLayoutConstraint.activate([
                    plainValueLabel.trailingAnchor.constraint(equalTo: chevronView.leadingAnchor, constant: -8),
                    plainValueLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
                    titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: plainValueLabel.leadingAnchor, constant: -10),
                ])
            }
        } else {
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: chevronView.leadingAnchor, constant: -10).isActive = true
        }
    }

    @objc private func handleDown() {
        backgroundColor = traitCollection.userInterfaceStyle == .dark
            ? UIColor.tertiarySystemGroupedBackground
            : UIColor(white: 0.95, alpha: 1.0)
    }

    @objc private func handleUp() {
        UIView.animate(withDuration: 0.16) {
            self.backgroundColor = .clear
        }
    }

    @objc private func handleTap() {
        onTap?()
    }
}

// MARK: - Sub-Page Controller Housing Real LuminaKit Controls

@MainActor
private final class LKSettingsDetailViewController: UIViewController, PHPickerViewControllerDelegate {
    private let destination: LKSettingsDestination
    private let pageTitle: String
    private let configStore: LuminaConfigStore
    private let wallpaperStore: LKWallpaperStore
    private let diagnosticProvider: () -> LKHostDiagnosticSnapshot
    private let onPreviewDMBanner: (() -> Void)?
    private let preferredHostInterfaceStyle: UIUserInterfaceStyle?

    private let backdropView = LKBackdropCanvasView()
    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()
    private let backButton = UIButton(type: .system)
    private let titleLabel = UILabel()

    private let opacityControl = LKLiquidGlassOpacityControlView()
    private var masterSwitch: UISwitch?
    private var dockSwitch: UISwitch?
    private var dockStyleSeg: UISegmentedControl?
    private var dockShowLabelsSwitch: UISwitch?
    private var dockAutoHideSwitch: UISwitch?
    private var floatingPillSwitch: UISwitch?

    private var backdropMasterSwitch: UISwitch?
    private var homeBackdropSwitch: UISwitch?
    private var messagesBackdropSwitch: UISwitch?
    private var chatBackdropSwitch: UISwitch?
    private var selfProfileBackdropSwitch: UISwitch?
    private var otherProfileBackdropSwitch: UISwitch?
    private var blurSlider: UISlider?
    private var blurValueLabel: UILabel?
    private var lightDimSlider: UISlider?
    private var lightDimValueLabel: UILabel?
    private var darkDimSlider: UISlider?
    private var darkDimValueLabel: UILabel?
    private var brightStrategySeg: UISegmentedControl?
    private var appearanceSeg: UISegmentedControl?
    private let wallpaperStatusLabel = UILabel()

    private var dmEnabledSwitch: UISwitch?
    private var chatCanvasSwitch: UISwitch?
    private var dmAutoDismissSlider: UISlider?
    private var dmAutoDismissLabel: UILabel?
    private var dmPreviewSwitch: UISwitch?
    private var dmMotionSeg: UISegmentedControl?

    private var messagesEnabledSwitch: UISwitch?
    private var messagesGroupedSwitch: UISwitch?
    private var messagesRadiusSlider: UISlider?
    private var messagesRadiusLabel: UILabel?
    private var messagesInsetSlider: UISlider?
    private var messagesInsetLabel: UILabel?
    private var messagesBorderSwitch: UISwitch?
    private var messagesHeaderSwitch: UISwitch?
    private var messagesSeparatorSwitch: UISwitch?

    private var profileEnabledSwitch: UISwitch?
    private var profileOtherGlassSwitch: UISwitch?
    private var profileHeaderCardSwitch: UISwitch?
    private var profileRadiusSlider: UISlider?
    private var profileRadiusLabel: UILabel?
    private var profileInsetSlider: UISlider?
    private var profileInsetLabel: UILabel?
    private var profileBorderSwitch: UISwitch?
    private var profileHeaderChromeSwitch: UISwitch?
    private var profileTabStripSwitch: UISwitch?

    private var xSkinEnabledSwitch: UISwitch?
    private var xHomeLayoutSeg: UISegmentedControl?
    private var xRailStyleSeg: UISegmentedControl?
    private var xBottomScrimSwitch: UISwitch?
    private var xBottomHeightSlider: UISlider?
    private var xBottomHeightLabel: UILabel?
    private var xBottomOpacitySlider: UISlider?
    private var xBottomOpacityLabel: UILabel?
    private var xTopScrimSwitch: UISwitch?
    private var xTopOpacitySlider: UISlider?
    private var xTopOpacityLabel: UILabel?
    private var xClearBottomSlabSwitch: UISwitch?
    private var xRailBorderSwitch: UISwitch?
    #if ENABLE_RECALL_VAULT
    private var recallVaultEnabledSwitch: UISwitch?
    private var recallRetentionSlider: UISlider?
    private var recallRetentionLabel: UILabel?
    #endif

    private let diagnosticLabel = UILabel()
    private var isSyncingUI = false

    init(
        destination: LKSettingsDestination,
        title: String,
        configStore: LuminaConfigStore,
        wallpaperStore: LKWallpaperStore,
        diagnosticProvider: @escaping () -> LKHostDiagnosticSnapshot,
        onPreviewDMBanner: (() -> Void)? = nil,
        preferredHostInterfaceStyle: UIUserInterfaceStyle? = nil
    ) {
        self.destination = destination
        self.pageTitle = title
        self.configStore = configStore
        self.wallpaperStore = wallpaperStore
        self.diagnosticProvider = diagnosticProvider
        self.onPreviewDMBanner = onPreviewDMBanner
        self.preferredHostInterfaceStyle = preferredHostInterfaceStyle
        super.init(nibName: nil, bundle: nil)
        hidesBottomBarWhenPushed = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupBaseLayout()
        buildContent()
        registerObservers()
        applyTheme()
        if #available(iOS 17.0, *) {
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: LKSettingsDetailViewController, _) in
                self.applyTheme()
                self.syncBackdropPreviewOnly()
            }
        }
        syncAllUIFromState()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: animated)
        syncAllUIFromState()
    }

    private func setupBaseLayout() {
        backdropView.translatesAutoresizingMaskIntoConstraints = false
        backdropView.isHidden = (destination != .liquidGlass)
        view.addSubview(backdropView)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        scrollView.contentInsetAdjustmentBehavior = .automatic
        view.addSubview(scrollView)

        contentStack.axis = .vertical
        contentStack.spacing = 14
        contentStack.alignment = .fill
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(contentStack)

        backButton.translatesAutoresizingMaskIntoConstraints = false
        let backCfg = UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        backButton.setImage(UIImage(systemName: "chevron.left", withConfiguration: backCfg), for: .normal)
        backButton.layer.cornerRadius = 20
        backButton.layer.shadowColor = UIColor.black.cgColor
        backButton.layer.shadowOpacity = 0.08
        backButton.layer.shadowRadius = 10
        backButton.layer.shadowOffset = CGSize(width: 0, height: 3)
        backButton.accessibilityLabel = "返回"
        backButton.addTarget(self, action: #selector(handleBack), for: .touchUpInside)
        view.addSubview(backButton)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = pageTitle
        titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        titleLabel.textAlignment = .center
        view.addSubview(titleLabel)

        NSLayoutConstraint.activate([
            backdropView.topAnchor.constraint(equalTo: view.topAnchor),
            backdropView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdropView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            backdropView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            contentStack.topAnchor.constraint(equalTo: scrollView.topAnchor, constant: 64),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor, constant: 16),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor, constant: -16),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor, constant: -36),
            contentStack.widthAnchor.constraint(equalTo: scrollView.widthAnchor, constant: -32),

            backButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            backButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            backButton.widthAnchor.constraint(equalToConstant: 40),
            backButton.heightAnchor.constraint(equalToConstant: 40),

            titleLabel.centerYAnchor.constraint(equalTo: backButton.centerYAnchor),
            titleLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            titleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: backButton.trailingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -68),
        ])
    }

    private func applyTheme() {
        let isDark = traitCollection.userInterfaceStyle == .dark
        let bg = isDark ? UIColor.systemGroupedBackground : UIColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 1.0)
        let cardBg = isDark ? UIColor.secondarySystemGroupedBackground : UIColor.white
        view.backgroundColor = bg
        backButton.backgroundColor = cardBg
        backButton.tintColor = .label
        titleLabel.textColor = .label
    }

    private func buildContent() {
        switch destination {
        case .liquidGlass:
            buildLiquidGlassSection()
        case .modulesAndDock:
            buildModulesSection()
        case .backdropAndAppearance:
            buildBackdropSection()
        case .dmNotifications:
            buildDMSection()
        case .messagesCanvas:
            buildMessagesCanvasSection()
        case .profileAndFriends:
            buildProfileCanvasSection()
        case .xStylePlayer:
            buildXTimelineSkinSection()
        case .diagnosticsAndReset:
            buildDiagnosticsSection()
        default:
            break
        }
    }

    private func buildLiquidGlassSection() {
        let (card, body) = makeCard(
            title: "全局液态玻璃透明度",
            subtitle: "持久 .clear 基底连续调节（无松手闪屏），全局同步作用于底栏、壁纸层、设置、后续消息/聊天/主页/首页与弹窗。",
            useGlass: true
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

    private func buildModulesSection() {
        let (card, body) = makeCard(
            title: "模块总控与安全回滚",
            subtitle: "关闭总开关或任一模块都会立即卸载对应覆盖层并还原宿主原生视图，无需重启 App。"
        )
        let (mRow, mSw) = makeSwitchRow("启用 LuminaKit 总开关") { [weak self] v in self?.mutateConfig { $0.masterEnabled = v } }
        masterSwitch = mSw
        body.addArrangedSubview(mRow)

        let (dRow, dSw) = makeSwitchRow("液态玻璃悬浮底栏") { [weak self] v in self?.mutateConfig { $0.glassDockEnabled = v } }
        dockSwitch = dSw
        body.addArrangedSubview(dRow)

        let seg = UISegmentedControl(items: ["原生 UITabBar（推荐）", "自定义胶囊"])
        seg.addAction(UIAction { [weak self, weak seg] _ in
            guard let self, let seg else { return }
            let next: DockRenderStyle = seg.selectedSegmentIndex == 0 ? .nativeUITabBar : .customGlassCapsule
            self.mutateConfig { $0.dockRenderStyle = next }
        }, for: .valueChanged)
        dockStyleSeg = seg
        body.addArrangedSubview(makeLabeledControl("底栏渲染引擎（原生模式拥有真实液滴折射与拖动切换）", control: seg))

        let (lblRow, lblSw) = makeSwitchRow("原生底栏显示文字标签（首页/朋友/消息/我）") { [weak self] v in self?.mutateConfig { $0.dockShowLabels = v } }
        dockShowLabelsSwitch = lblSw
        body.addArrangedSubview(lblRow)

        let (hRow, hSw) = makeSwitchRow("列表滚动时自动收起底栏") { [weak self] v in self?.mutateConfig { $0.dockAutoHideOnScroll = v } }
        dockAutoHideSwitch = hSw
        body.addArrangedSubview(hRow)

        let (pRow, pSw) = makeSwitchRow("显示桌面浮窗快捷入口（「功能」胶囊）") { [weak self] v in self?.mutateConfig { $0.showFloatingSettingsPill = v } }
        floatingPillSwitch = pSw
        body.addArrangedSubview(pRow)

        contentStack.addArrangedSubview(card)
    }

    private func buildBackdropSection() {
        let (card, body) = makeCard(
            title: "个性化背景壁纸（5 页独立作用域）",
            subtitle: "仅存于本机沙箱（不备份至 iCloud）；未选择壁纸时自动保持宿主默认背景。背景层永不拦截触摸。"
        )
        let (bmRow, bmSw) = makeSwitchRow("启用自定义相册壁纸总开关") { [weak self] v in self?.mutateConfig { $0.backdropMasterEnabled = v } }
        backdropMasterSwitch = bmSw
        body.addArrangedSubview(bmRow)

        let pickBtn = makeActionButton(title: "从相册选壁纸", symbolName: "photo.on.rectangle.angled", prominent: true) { [weak self] in
            self?.presentPhotoPicker()
        }
        let clearBtn = makeActionButton(title: "恢复默认背景", symbolName: "arrow.counterclockwise", prominent: false) { [weak self] in
            self?.wallpaperStore.clearWallpaper()
            self?.syncAllUIFromState()
        }
        let row = UIStackView(arrangedSubviews: [pickBtn, clearBtn])
        row.axis = .horizontal
        row.spacing = 10
        row.distribution = .fillEqually
        body.addArrangedSubview(row)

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
        for r in [homeR, msgR, chatR, selfR, otherR] { body.addArrangedSubview(r) }

        let (blurRow, bSlider, bLabel) = makeSliderRow(title: "壁纸模糊度", min: 0, max: 32) { [weak self] val, commit in
            guard let self else { return }
            self.blurValueLabel?.text = String(format: "%.0f pt", val)
            if commit { self.mutateConfig { $0.backdrop.blurRadius = Double(val) } }
        }
        blurSlider = bSlider
        blurValueLabel = bLabel
        body.addArrangedSubview(blurRow)

        let (lightRow, lSlider, lLabel) = makeSliderRow(title: "浅色模式暗化强度", min: 0, max: 0.65) { [weak self] val, commit in
            guard let self else { return }
            self.lightDimValueLabel?.text = String(format: "%.0f%%", val * 100)
            if commit { self.mutateConfig { $0.backdrop.lightModeDimming = Double(val) } }
        }
        lightDimSlider = lSlider
        lightDimValueLabel = lLabel
        body.addArrangedSubview(lightRow)

        let (darkRow, dSlider, dLabel) = makeSliderRow(title: "深色模式暗化强度", min: 0, max: 0.85) { [weak self] val, commit in
            guard let self else { return }
            self.darkDimValueLabel?.text = String(format: "%.0f%%", val * 100)
            if commit { self.mutateConfig { $0.backdrop.darkModeDimming = Double(val) } }
        }
        darkDimSlider = dSlider
        darkDimValueLabel = dLabel
        body.addArrangedSubview(darkRow)

        let bSeg = UISegmentedControl(items: ["智能反色（默认）", "暗化护眼"])
        bSeg.addAction(UIAction { [weak self, weak bSeg] _ in
            guard let self, let bSeg, !self.isSyncingUI else { return }
            self.mutateConfig { $0.mainPageBrightWallpaperStrategy = (bSeg.selectedSegmentIndex == 0) ? .smartInvert : .darkVeil }
        }, for: .valueChanged)
        brightStrategySeg = bSeg
        body.addArrangedSubview(makeLabeledControl("三主页面亮壁纸文字策略（聊天页固定按浅深规则）", control: bSeg))

        let aSeg = UISegmentedControl(items: ["跟随系统", "浅色模式", "深色模式"])
        aSeg.addAction(UIAction { [weak self, weak aSeg] _ in
            guard let self, let aSeg, !self.isSyncingUI else { return }
            let modes: [AppearanceMode] = [.system, .light, .dark]
            self.mutateConfig { $0.appearanceMode = modes[aSeg.selectedSegmentIndex] }
        }, for: .valueChanged)
        appearanceSeg = aSeg
        body.addArrangedSubview(makeLabeledControl("外观模式覆盖（实时切换浅/深）", control: aSeg))

        contentStack.addArrangedSubview(card)
    }

    private func buildDMSection() {
        let (card, body) = makeCard(
            title: "私信悬浮弹窗（全程静音）",
            subtitle: "仅在前台且处于安全白名单页面时生效；不产生已读回执，不播放任何提示音或音效。"
        )
        let (eRow, eSw) = makeSwitchRow("启用应用内私信悬浮弹窗（静音未读脉冲）") { [weak self] v in self?.mutateConfig { $0.dmNotification.enabled = v } }
        dmEnabledSwitch = eSw
        body.addArrangedSubview(eRow)

        let (cRow, cSw) = makeSwitchRow("启用私信聊天室玻璃画布（M4）") { [weak self] v in self?.mutateConfig { $0.chatRoomCanvasEnabled = v } }
        chatCanvasSwitch = cSw
        body.addArrangedSubview(cRow)

        let (dRow, dSlider, dLabel) = makeSliderRow(
            title: "自动收起时长",
            min: Float(DMNotificationSettings.minAutoDismissSeconds),
            max: Float(DMNotificationSettings.maxAutoDismissSeconds)
        ) { [weak self] val, commit in
            guard let self else { return }
            let rounded = (Double(val) * 2.0).rounded() / 2.0
            self.dmAutoDismissLabel?.text = String(format: "%.1f s", rounded)
            if commit { self.mutateConfig { $0.dmNotification.autoDismissSeconds = rounded } }
        }
        dmAutoDismissSlider = dSlider
        dmAutoDismissLabel = dLabel
        body.addArrangedSubview(dRow)

        let (pRow, pSw) = makeSwitchRow("显示消息摘要（关闭则显示“收到一条新私信”）") { [weak self] v in self?.mutateConfig { $0.dmNotification.showMessagePreview = v } }
        dmPreviewSwitch = pSw
        body.addArrangedSubview(pRow)

        let mSeg = UISegmentedControl(items: ["标准流体动效", "减弱动效"])
        mSeg.addAction(UIAction { [weak self, weak mSeg] _ in
            guard let self, let mSeg, !self.isSyncingUI else { return }
            self.mutateConfig { $0.dmNotification.motionIntensity = (mSeg.selectedSegmentIndex == 0) ? .standard : .reduced }
        }, for: .valueChanged)
        dmMotionSeg = mSeg
        body.addArrangedSubview(makeLabeledControl("动效强度（同时遵守系统减弱动态效果）", control: mSeg))

        let previewBtn = makeActionButton(title: "预览悬浮私信 → 展开/收起动效", symbolName: "sparkles.rectangle.stack", prominent: true) { [weak self] in
            self?.onPreviewDMBanner?()
        }
        body.addArrangedSubview(previewBtn)

        contentStack.addArrangedSubview(card)

        #if ENABLE_RECALL_VAULT
        let (rvCard, rvBody) = makeCard(
            title: "本地防撤回保管箱（M7 · 默认关）",
            subtitle: "仅存于本机沙箱并排除 iCloud 备份，绝不联网或上传；关闭或清空后立即停止并删除本地记录。"
        )
        let (rvRow, rvSw) = makeSwitchRow("启用本地防撤回记录（仅文本）") { [weak self] v in
            self?.mutateConfig { $0.recallVaultEnabled = v }
        }
        recallVaultEnabledSwitch = rvSw
        rvBody.addArrangedSubview(rvRow)

        let (rdRow, rdSlider, rdLabel) = makeSliderRow(
            title: "本地保留天数",
            min: Float(RecallVaultSettings.minRetentionDays),
            max: Float(RecallVaultSettings.maxRetentionDays)
        ) { [weak self] val, commit in
            guard let self else { return }
            let days = Int(val.rounded())
            self.recallRetentionLabel?.text = "\(days) 天"
            if commit { self.mutateConfig { $0.recallVault.retentionDays = days } }
        }
        recallRetentionSlider = rdSlider
        recallRetentionLabel = rdLabel
        rvBody.addArrangedSubview(rdRow)

        let clearRecallBtn = makeActionButton(title: "清空全部本地记录", symbolName: "trash", prominent: false) { [weak self] in
            LKLocalRecallVault.shared.clearAll()
            self?.syncAllUIFromState()
        }
        rvBody.addArrangedSubview(clearRecallBtn)
        contentStack.addArrangedSubview(rvCard)
        #endif
    }

    private func buildMessagesCanvasSection() {
        let (card, body) = makeCard(
            title: "消息页 Liquid Glass 分组卡片",
            subtitle: "零全局 UIView/CALayer Hook 安全透明化消息列表，将对话行重塑为分组液态玻璃卡片，自动联动全局透明度与壁纸；关闭立即无损还原。"
        )
        let (eRow, eSw) = makeSwitchRow("启用消息页玻璃画布") { [weak self] v in self?.mutateConfig { $0.messagesCanvasEnabled = v } }
        messagesEnabledSwitch = eSw
        body.addArrangedSubview(eRow)

        let (gRow, gSw) = makeSwitchRow("分组悬浮卡片样式") { [weak self] v in self?.mutateConfig { $0.messagesCanvas.groupedCardsEnabled = v } }
        messagesGroupedSwitch = gSw
        body.addArrangedSubview(gRow)

        let (rRow, rSlider, rLabel) = makeSliderRow(
            title: "卡片圆角半径",
            min: Float(MessagesCanvasSettings.minCornerRadius),
            max: Float(MessagesCanvasSettings.maxCornerRadius)
        ) { [weak self] val, commit in
            guard let self else { return }
            let rounded = val.rounded()
            self.messagesRadiusLabel?.text = String(format: "%.0f pt", rounded)
            if commit { self.mutateConfig { $0.messagesCanvas.cornerRadius = Double(rounded) } }
        }
        messagesRadiusSlider = rSlider
        messagesRadiusLabel = rLabel
        body.addArrangedSubview(rRow)

        let (iRow, iSlider, iLabel) = makeSliderRow(
            title: "卡片水平边距",
            min: Float(MessagesCanvasSettings.minHorizontalInset),
            max: Float(MessagesCanvasSettings.maxHorizontalInset)
        ) { [weak self] val, commit in
            guard let self else { return }
            let rounded = val.rounded()
            self.messagesInsetLabel?.text = String(format: "%.0f pt", rounded)
            if commit { self.mutateConfig { $0.messagesCanvas.horizontalInset = Double(rounded) } }
        }
        messagesInsetSlider = iSlider
        messagesInsetLabel = iLabel
        body.addArrangedSubview(iRow)

        let (bRow, bSw) = makeSwitchRow("显示玻璃高光描边") { [weak self] v in self?.mutateConfig { $0.messagesCanvas.showHairlineBorder = v } }
        messagesBorderSwitch = bSw
        body.addArrangedSubview(bRow)

        let (hRow, hSw) = makeSwitchRow("透明化顶部导航栏背景") { [weak self] v in self?.mutateConfig { $0.messagesCanvas.transparentizeHeader = v } }
        messagesHeaderSwitch = hSw
        body.addArrangedSubview(hRow)

        let (sRow, sSw) = makeSwitchRow("隐藏原生硬分割线（改用柔和细线）") { [weak self] v in self?.mutateConfig { $0.messagesCanvas.clearSeparators = v } }
        messagesSeparatorSwitch = sSw
        body.addArrangedSubview(sRow)

        contentStack.addArrangedSubview(card)
    }

    private func buildProfileCanvasSection() {
        let (card, body) = makeCard(
            title: "个人主页 / 他人主页玻璃画布（M5）",
            subtitle: "严格隔离「个人主页」与「他人主页」：个人主页支持 Liquid Glass 信息卡片与标签栏透明化；他人主页仅做壁纸透出与轻量自适应玻璃，绝不改动关注/私信按钮与作品网格。"
        )
        let (eRow, eSw) = makeSwitchRow("启用主页玻璃画布") { [weak self] v in self?.mutateConfig { $0.profileCanvasEnabled = v } }
        profileEnabledSwitch = eSw
        body.addArrangedSubview(eRow)

        let (oRow, oSw) = makeSwitchRow("允许他人主页自适应玻璃（仅壁纸与轻量透明）") { [weak self] v in self?.mutateConfig { $0.profileCanvas.otherProfileGlassEnabled = v } }
        profileOtherGlassSwitch = oSw
        body.addArrangedSubview(oRow)

        let (gRow, gSw) = makeSwitchRow("个人主页信息区液态玻璃卡片") { [weak self] v in self?.mutateConfig { $0.profileCanvas.glassHeaderCardEnabled = v } }
        profileHeaderCardSwitch = gSw
        body.addArrangedSubview(gRow)

        let (rRow, rSlider, rLabel) = makeSliderRow(
            title: "信息卡片圆角半径",
            min: Float(ProfileCanvasSettings.minCornerRadius),
            max: Float(ProfileCanvasSettings.maxCornerRadius)
        ) { [weak self] val, commit in
            guard let self else { return }
            let rounded = val.rounded()
            self.profileRadiusLabel?.text = String(format: "%.0f pt", rounded)
            if commit { self.mutateConfig { $0.profileCanvas.headerCornerRadius = Double(rounded) } }
        }
        profileRadiusSlider = rSlider
        profileRadiusLabel = rLabel
        body.addArrangedSubview(rRow)

        let (iRow, iSlider, iLabel) = makeSliderRow(
            title: "信息卡片水平边距",
            min: Float(ProfileCanvasSettings.minHorizontalInset),
            max: Float(ProfileCanvasSettings.maxHorizontalInset)
        ) { [weak self] val, commit in
            guard let self else { return }
            let rounded = val.rounded()
            self.profileInsetLabel?.text = String(format: "%.0f pt", rounded)
            if commit { self.mutateConfig { $0.profileCanvas.headerHorizontalInset = Double(rounded) } }
        }
        profileInsetSlider = iSlider
        profileInsetLabel = iLabel
        body.addArrangedSubview(iRow)

        let (bRow, bSw) = makeSwitchRow("显示玻璃高光描边") { [weak self] v in self?.mutateConfig { $0.profileCanvas.showHairlineBorder = v } }
        profileBorderSwitch = bSw
        body.addArrangedSubview(bRow)

        let (hRow, hSw) = makeSwitchRow("透明化顶部导航栏背景") { [weak self] v in self?.mutateConfig { $0.profileCanvas.transparentizeHeader = v } }
        profileHeaderChromeSwitch = hSw
        body.addArrangedSubview(hRow)

        let (tRow, tSw) = makeSwitchRow("透明化作品/喜欢分组标签栏背景（仅个人主页）") { [weak self] v in self?.mutateConfig { $0.profileCanvas.transparentizeTabStrip = v } }
        profileTabStripSwitch = tSw
        body.addArrangedSubview(tRow)

        contentStack.addArrangedSubview(card)
    }

    private func buildXTimelineSkinSection() {
        let (card, body) = makeCard(
            title: "X 样式首页播放界面（M6）",
            subtitle: "零全局 Hook 增强推荐首页沉浸感：柔和顶部/底部渐变遮罩、可选右侧玻璃操作栏胶囊与透明底部托板；直播间/搜索/评论区自动退出，不拦截点赞评论手势。"
        )
        let (eRow, eSw) = makeSwitchRow("启用 X 样式首页皮肤") { [weak self] v in self?.mutateConfig { $0.xHomeFeedEnabled = v } }
        xSkinEnabledSwitch = eSw
        body.addArrangedSubview(eRow)

        let layoutSeg = UISegmentedControl(items: ["全屏延伸 + 渐变（推荐）", "安全视口卡片"])
        layoutSeg.addAction(UIAction { [weak self, weak layoutSeg] _ in
            guard let self, let layoutSeg, !self.isSyncingUI else { return }
            self.mutateConfig {
                $0.homePortraitLayoutMode = (layoutSeg.selectedSegmentIndex == 0)
                    ? .fullscreenWithBottomGradient
                    : .safeViewportCard
            }
        }, for: .valueChanged)
        xHomeLayoutSeg = layoutSeg
        body.addArrangedSubview(makeLabeledControl("竖屏视频布局模式", control: layoutSeg))

        let railSeg = UISegmentedControl(items: ["原生", "极简玻璃胶囊", "暗化托底"])
        railSeg.addAction(UIAction { [weak self, weak railSeg] _ in
            guard let self, let railSeg, !self.isSyncingUI else { return }
            let styles: [XActionRailStyle] = [.native, .minimalGlassRail, .compactDarkScrim]
            self.mutateConfig { $0.xTimelineSkin.actionRailStyle = styles[railSeg.selectedSegmentIndex] }
        }, for: .valueChanged)
        xRailStyleSeg = railSeg
        body.addArrangedSubview(makeLabeledControl("右侧互动操作栏样式", control: railSeg))

        let (rbRow, rbSw) = makeSwitchRow("操作栏胶囊显示高光描边") { [weak self] v in self?.mutateConfig { $0.xTimelineSkin.showHairlineRailBorder = v } }
        xRailBorderSwitch = rbSw
        body.addArrangedSubview(rbRow)

        let (bRow, bSw) = makeSwitchRow("启用底部渐变可读性遮罩") { [weak self] v in self?.mutateConfig { $0.xTimelineSkin.bottomScrimEnabled = v } }
        xBottomScrimSwitch = bSw
        body.addArrangedSubview(bRow)

        let (bhRow, bhSlider, bhLabel) = makeSliderRow(
            title: "底部遮罩高度",
            min: Float(XTimelineSkinSettings.minBottomScrimHeight),
            max: Float(XTimelineSkinSettings.maxBottomScrimHeight)
        ) { [weak self] val, commit in
            guard let self else { return }
            let rounded = val.rounded()
            self.xBottomHeightLabel?.text = String(format: "%.0f pt", rounded)
            if commit { self.mutateConfig { $0.xTimelineSkin.bottomScrimHeight = Double(rounded) } }
        }
        xBottomHeightSlider = bhSlider
        xBottomHeightLabel = bhLabel
        body.addArrangedSubview(bhRow)

        let (boRow, boSlider, boLabel) = makeSliderRow(
            title: "底部遮罩浓度",
            min: Float(XTimelineSkinSettings.minScrimOpacity),
            max: Float(XTimelineSkinSettings.maxBottomScrimOpacity)
        ) { [weak self] val, commit in
            guard let self else { return }
            self.xBottomOpacityLabel?.text = String(format: "%.0f%%", val * 100)
            if commit { self.mutateConfig { $0.xTimelineSkin.bottomScrimOpacity = Double(val) } }
        }
        xBottomOpacitySlider = boSlider
        xBottomOpacityLabel = boLabel
        body.addArrangedSubview(boRow)

        let (tRow, tSw) = makeSwitchRow("启用顶部渐变可读性遮罩") { [weak self] v in self?.mutateConfig { $0.xTimelineSkin.topScrimEnabled = v } }
        xTopScrimSwitch = tSw
        body.addArrangedSubview(tRow)

        let (toRow, toSlider, toLabel) = makeSliderRow(
            title: "顶部遮罩浓度",
            min: Float(XTimelineSkinSettings.minScrimOpacity),
            max: Float(XTimelineSkinSettings.maxTopScrimOpacity)
        ) { [weak self] val, commit in
            guard let self else { return }
            self.xTopOpacityLabel?.text = String(format: "%.0f%%", val * 100)
            if commit { self.mutateConfig { $0.xTimelineSkin.topScrimOpacity = Double(val) } }
        }
        xTopOpacitySlider = toSlider
        xTopOpacityLabel = toLabel
        body.addArrangedSubview(toRow)

        let (cRow, cSw) = makeSwitchRow("清理底部不透明黑条背景") { [weak self] v in self?.mutateConfig { $0.xTimelineSkin.clearOpaqueBottomSlabs = v } }
        xClearBottomSlabSwitch = cSw
        body.addArrangedSubview(cRow)

        contentStack.addArrangedSubview(card)
    }

    private func buildDiagnosticsSection() {
        let (card, body) = makeCard(
            title: "宿主诊断与恢复默认",
            subtitle: "诊断信息仅包含公开 UIKit 类名与作用域状态，不含任何账号或聊天隐私数据。"
        )
        diagnosticLabel.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        diagnosticLabel.textColor = .secondaryLabel
        diagnosticLabel.numberOfLines = 0
        body.addArrangedSubview(diagnosticLabel)

        let copyBtn = makeActionButton(title: "复制诊断报告", symbolName: "doc.on.doc", prominent: false) { [weak self] in
            guard let self else { return }
            let report = self.diagnosticProvider().formattedReport()
            UIPasteboard.general.string = report
            self.diagnosticLabel.text = report + "\n\n✓ 已复制到剪贴板"
        }
        let resetBtn = makeActionButton(title: "恢复全部默认", symbolName: "trash", prominent: false) { [weak self] in
            self?.confirmResetAllDefaults()
        }
        let row = UIStackView(arrangedSubviews: [copyBtn, resetBtn])
        row.axis = .horizontal
        row.spacing = 10
        row.distribution = .fillEqually
        body.addArrangedSubview(row)

        contentStack.addArrangedSubview(card)
    }

    // MARK: - Actions

    @objc private func handleBack() {
        if let nav = navigationController, nav.viewControllers.first !== self {
            nav.popViewController(animated: true)
        } else {
            dismiss(animated: true)
        }
    }

    private func mutateConfig(_ block: (inout LuminaConfig) -> Void) {
        guard !isSyncingUI else { return }
        configStore.update(block)
        syncAllUIFromState()
    }

    private func registerObservers() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWallpaperChanged),
            name: LKWallpaperStore.didChangeNotification,
            object: wallpaperStore
        )
    }

    @objc private func handleWallpaperChanged() {
        syncAllUIFromState()
    }

    private func presentPhotoPicker() {
        var cfg = PHPickerConfiguration()
        cfg.filter = .images
        cfg.selectionLimit = 1
        let picker = PHPickerViewController(configuration: cfg)
        picker.delegate = self
        present(picker, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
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

    private func resolvedStyle(for mode: AppearanceMode) -> ResolvedInterfaceStyle {
        switch mode {
        case .light: return .light
        case .dark: return .dark
        case .system: return traitCollection.userInterfaceStyle == .light ? .light : .dark
        }
    }

    private func syncAllUIFromState() {
        let cfg = configStore.config
        isSyncingUI = true

        switch cfg.appearanceMode {
        case .system:
            if let screenStyle = view.window?.windowScene?.screen.traitCollection.userInterfaceStyle,
               screenStyle != .unspecified {
                overrideUserInterfaceStyle = screenStyle
            } else if let host = preferredHostInterfaceStyle, host != .unspecified {
                overrideUserInterfaceStyle = host
            } else {
                overrideUserInterfaceStyle = .unspecified
            }
        case .light: overrideUserInterfaceStyle = .light
        case .dark: overrideUserInterfaceStyle = .dark
        }
        applyTheme()

        masterSwitch?.isOn = cfg.masterEnabled
        dockSwitch?.isOn = cfg.glassDockEnabled
        dockStyleSeg?.selectedSegmentIndex = (cfg.dockRenderStyle == .nativeUITabBar) ? 0 : 1
        dockShowLabelsSwitch?.isOn = cfg.dockShowLabels
        dockAutoHideSwitch?.isOn = cfg.dockAutoHideOnScroll
        floatingPillSwitch?.isOn = cfg.showFloatingSettingsPill

        backdropMasterSwitch?.isOn = cfg.backdropMasterEnabled
        homeBackdropSwitch?.isOn = cfg.backdrop.homeEnabled
        messagesBackdropSwitch?.isOn = cfg.backdrop.messagesEnabled
        chatBackdropSwitch?.isOn = cfg.backdrop.chatRoomEnabled
        selfProfileBackdropSwitch?.isOn = cfg.backdrop.profileEnabled
        otherProfileBackdropSwitch?.isOn = cfg.backdrop.profileOtherEnabled
        blurSlider?.value = Float(cfg.backdrop.blurRadius)
        blurValueLabel?.text = String(format: "%.0f pt", cfg.backdrop.blurRadius)
        lightDimSlider?.value = Float(cfg.backdrop.lightModeDimming)
        lightDimValueLabel?.text = String(format: "%.0f%%", cfg.backdrop.lightModeDimming * 100)
        darkDimSlider?.value = Float(cfg.backdrop.darkModeDimming)
        darkDimValueLabel?.text = String(format: "%.0f%%", cfg.backdrop.darkModeDimming * 100)
        brightStrategySeg?.selectedSegmentIndex = (cfg.mainPageBrightWallpaperStrategy == .smartInvert) ? 0 : 1
        switch cfg.appearanceMode {
        case .system: appearanceSeg?.selectedSegmentIndex = 0
        case .light: appearanceSeg?.selectedSegmentIndex = 1
        case .dark: appearanceSeg?.selectedSegmentIndex = 2
        }

        dmEnabledSwitch?.isOn = cfg.dmNotification.enabled
        chatCanvasSwitch?.isOn = cfg.chatRoomCanvasEnabled
        dmAutoDismissSlider?.value = Float(cfg.dmNotification.autoDismissSeconds)
        dmAutoDismissLabel?.text = String(format: "%.1f s", cfg.dmNotification.autoDismissSeconds)
        dmPreviewSwitch?.isOn = cfg.dmNotification.showMessagePreview
        dmMotionSeg?.selectedSegmentIndex = (cfg.dmNotification.motionIntensity == .standard) ? 0 : 1

        messagesEnabledSwitch?.isOn = cfg.messagesCanvasEnabled
        messagesGroupedSwitch?.isOn = cfg.messagesCanvas.groupedCardsEnabled
        messagesRadiusSlider?.value = Float(cfg.messagesCanvas.cornerRadius)
        messagesRadiusLabel?.text = String(format: "%.0f pt", cfg.messagesCanvas.cornerRadius)
        messagesInsetSlider?.value = Float(cfg.messagesCanvas.horizontalInset)
        messagesInsetLabel?.text = String(format: "%.0f pt", cfg.messagesCanvas.horizontalInset)
        messagesBorderSwitch?.isOn = cfg.messagesCanvas.showHairlineBorder
        messagesHeaderSwitch?.isOn = cfg.messagesCanvas.transparentizeHeader
        messagesSeparatorSwitch?.isOn = cfg.messagesCanvas.clearSeparators

        profileEnabledSwitch?.isOn = cfg.profileCanvasEnabled
        profileOtherGlassSwitch?.isOn = cfg.profileCanvas.otherProfileGlassEnabled
        profileHeaderCardSwitch?.isOn = cfg.profileCanvas.glassHeaderCardEnabled
        profileRadiusSlider?.value = Float(cfg.profileCanvas.headerCornerRadius)
        profileRadiusLabel?.text = String(format: "%.0f pt", cfg.profileCanvas.headerCornerRadius)
        profileInsetSlider?.value = Float(cfg.profileCanvas.headerHorizontalInset)
        profileInsetLabel?.text = String(format: "%.0f pt", cfg.profileCanvas.headerHorizontalInset)
        profileBorderSwitch?.isOn = cfg.profileCanvas.showHairlineBorder
        profileHeaderChromeSwitch?.isOn = cfg.profileCanvas.transparentizeHeader
        profileTabStripSwitch?.isOn = cfg.profileCanvas.transparentizeTabStrip

        xSkinEnabledSwitch?.isOn = cfg.xHomeFeedEnabled
        xHomeLayoutSeg?.selectedSegmentIndex = (cfg.homePortraitLayoutMode == .fullscreenWithBottomGradient) ? 0 : 1
        switch cfg.xTimelineSkin.actionRailStyle {
        case .native: xRailStyleSeg?.selectedSegmentIndex = 0
        case .minimalGlassRail: xRailStyleSeg?.selectedSegmentIndex = 1
        case .compactDarkScrim: xRailStyleSeg?.selectedSegmentIndex = 2
        }
        xRailBorderSwitch?.isOn = cfg.xTimelineSkin.showHairlineRailBorder
        xBottomScrimSwitch?.isOn = cfg.xTimelineSkin.bottomScrimEnabled
        xBottomHeightSlider?.value = Float(cfg.xTimelineSkin.bottomScrimHeight)
        xBottomHeightLabel?.text = String(format: "%.0f pt", cfg.xTimelineSkin.bottomScrimHeight)
        xBottomOpacitySlider?.value = Float(cfg.xTimelineSkin.bottomScrimOpacity)
        xBottomOpacityLabel?.text = String(format: "%.0f%%", cfg.xTimelineSkin.bottomScrimOpacity * 100)
        xTopScrimSwitch?.isOn = cfg.xTimelineSkin.topScrimEnabled
        xTopOpacitySlider?.value = Float(cfg.xTimelineSkin.topScrimOpacity)
        xTopOpacityLabel?.text = String(format: "%.0f%%", cfg.xTimelineSkin.topScrimOpacity * 100)
        xClearBottomSlabSwitch?.isOn = cfg.xTimelineSkin.clearOpaqueBottomSlabs
        #if ENABLE_RECALL_VAULT
        recallVaultEnabledSwitch?.isOn = cfg.recallVaultEnabled
        recallRetentionSlider?.value = Float(cfg.recallVault.retentionDays)
        recallRetentionLabel?.text = "\(cfg.recallVault.retentionDays) 天"
        #endif

        if LKGlobalGlassThemeController.shared.transparencyPercent != cfg.glassMaterial.transparencyPercent {
            LKGlobalGlassThemeController.shared.setTransparency(cfg.glassMaterial.transparency)
        }

        isSyncingUI = false
        syncBackdropPreviewOnly()
        diagnosticLabel.text = diagnosticProvider().formattedReport()
    }

    private func syncBackdropPreviewOnly() {
        let cfg = configStore.config
        let style = resolvedStyle(for: cfg.appearanceMode)
        let effBlur = min(max(cfg.backdrop.blurRadius / 32.0, 0.0), 1.0)
        let effDim = (style == .light) ? cfg.backdrop.lightModeDimming : cfg.backdrop.darkModeDimming
        let image = wallpaperStore.currentImage
        let rawZones = wallpaperStore.sampledZones ?? LKBackdropFallbackPalette.darkAurora.estimatedZones
        let params = LKBackdropRenderParameters(
            hasCustomImage: image != nil,
            fallbackPalette: style == .dark ? .darkAurora : .splitContrast,
            blurStrength: effBlur,
            dimmingStrength: effDim,
            rawZoneLuminance: rawZones
        )
        if destination == .liquidGlass {
            backdropView.applySnapshot(image: image, parameters: params)
            opacityControl.updateBackdrop(image: image, parameters: params)
        }
        if let zones = wallpaperStore.sampledZones {
            let eff = params.effectiveZoneLuminance
            wallpaperStatusLabel.text = String(
                format: "当前壁纸：已导入自定义相册壁纸 ｜ 有效分区亮度 顶%.2f / 中%.2f / 底%.2f（原图 %.2f）",
                eff.topChrome, eff.middleContent, eff.bottomDock, zones.middleContent
            )
        } else {
            wallpaperStatusLabel.text = "当前壁纸：未设置（宿主页面保持默认背景）"
        }
    }

    // MARK: - UI Builders

    private func makeCard(title: String, subtitle: String, useGlass: Bool = false) -> (UIView, UIStackView) {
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

        if useGlass {
            let surface = LKGlassSurface(shape: .rounded(24), style: .clear)
            surface.contentView.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.topAnchor.constraint(equalTo: surface.contentView.topAnchor, constant: 14),
                stack.leadingAnchor.constraint(equalTo: surface.contentView.leadingAnchor, constant: 14),
                stack.trailingAnchor.constraint(equalTo: surface.contentView.trailingAnchor, constant: -14),
                stack.bottomAnchor.constraint(equalTo: surface.contentView.bottomAnchor, constant: -14),
            ])
            return (surface, stack)
        } else {
            let card = UIView()
            card.backgroundColor = .secondarySystemGroupedBackground
            card.layer.cornerRadius = 22
            card.layer.cornerCurve = .continuous
            card.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 16),
                stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
                stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
                stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -16),
            ])
            return (card, stack)
        }
    }

    private func makeActionButton(title: String, symbolName: String, prominent: Bool, action: @escaping () -> Void) -> UIButton {
        var config = prominent ? UIButton.Configuration.filled() : UIButton.Configuration.tinted()
        config.title = title
        config.image = UIImage(systemName: symbolName)
        config.imagePadding = 6
        config.cornerStyle = .capsule
        if !prominent {
            config.baseForegroundColor = .label
            config.baseBackgroundColor = .tertiarySystemFill
        }
        let btn = UIButton(configuration: config)
        btn.heightAnchor.constraint(equalToConstant: 42).isActive = true
        btn.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return btn
    }

    private func makeSwitchRow(_ title: String, onChange: @escaping (Bool) -> Void) -> (UIView, UISwitch) {
        let container = UIView()
        container.translatesAutoresizingMaskIntoConstraints = false

        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = title
        label.font = .systemFont(ofSize: 14, weight: .medium)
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
            label.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            label.topAnchor.constraint(greaterThanOrEqualTo: container.topAnchor, constant: 2),
            label.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor, constant: -2),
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
        tLbl.font = .systemFont(ofSize: 13.5, weight: .semibold)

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
