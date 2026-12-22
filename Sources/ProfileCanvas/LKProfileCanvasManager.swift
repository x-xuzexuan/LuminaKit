#if canImport(UIKit)
import UIKit
import LuminaCore
import LKGlassKit

/// Dedicated non-intercepting Liquid Glass header backdrop (`LK`-prefixed so host scanners ignore it)
/// mounted behind the Self Profile info block ONLY in `.selfFull` mode.
@MainActor
private final class LKProfileHeaderGlassView: UIView {
    private var leadingConstraint: NSLayoutConstraint?
    private var trailingConstraint: NSLayoutConstraint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.cornerCurve = .continuous
        clipsToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func attach(to host: UIView, horizontalInset: CGFloat) {
        if superview !== host {
            removeFromSuperview()
            translatesAutoresizingMaskIntoConstraints = false
            host.insertSubview(self, at: 0)
            let lead = leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: horizontalInset)
            let trail = trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -horizontalInset)
            leadingConstraint = lead
            trailingConstraint = trail
            NSLayoutConstraint.activate([
                topAnchor.constraint(equalTo: host.topAnchor, constant: 4),
                bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -4),
                lead,
                trail,
            ])
        } else {
            if host.subviews.first !== self {
                host.sendSubviewToBack(self)
            }
            if abs((leadingConstraint?.constant ?? 0) - horizontalInset) > 0.5 {
                leadingConstraint?.constant = horizontalInset
                trailingConstraint?.constant = -horizontalInset
            }
        }
    }

    func apply(style: LKProfileSurfaceStyle) {
        backgroundColor = UIColor(white: style.fillWhite, alpha: style.fillAlpha)
        layer.cornerRadius = CGFloat(style.cornerRadius)
        layer.borderWidth = CGFloat(style.borderWidth)
        layer.borderColor = UIColor(white: style.borderWhite, alpha: style.borderAlpha).cgColor
    }
}

/// Safe, zero-global-swizzle M5 Profile Canvas manager with strict `.profileSelf` vs `.profileOther` isolation.
///
/// Design invariants:
/// - **Zero global `UIView`/`CALayer` swizzles** (`globalHooks=0`).
/// - **Strict scope isolation**: `.selfFull` applies optional glass header card & tab-strip cleanup;
///   `.otherGlassOnly` applies ONLY gentle adaptive wallpaper reveal without cards or button restyling.
/// - **Protects avatars, video/photo media grid cells, and action buttons (`关注`/`私信`/`编辑资料`)**.
/// - **100% lossless rollback** on toggle-off, leaving profile scope, or `masterEnabled = false`.
/// - Live-tracks `LKGlobalGlassThemeController` preview & commit notifications for 120Hz tuning.
@MainActor
public final class LKProfileCanvasManager {
    public static let shared = LKProfileCanvasManager()

    private struct SavedViewState {
        let backgroundColor: UIColor?
        let isOpaque: Bool
        let cornerRadius: CGFloat
        let borderWidth: CGFloat
        let borderColor: CGColor?
    }

    private final class SavedViewBox {
        let value: SavedViewState
        init(_ value: SavedViewState) { self.value = value }
    }

    public private(set) var isActive = false
    public private(set) var activeMode: LKProfileCanvasMode = .inactive
    private weak var activeVC: UIViewController?
    private weak var activeWindow: UIWindow?
    private weak var observedScrollView: UIScrollView?
    private var scrollObservation: NSKeyValueObservation?
    private var reconcileTimer: Timer?

    private var lastConfig: LuminaConfig = .default
    private var lastStyle = LKProfileSurfaceStyle.resolve(
        settings: .default,
        mode: .inactive,
        globalTransparency: GlobalGlassMaterialSettings.default.transparency,
        isDark: true,
        middlePolarity: .lightInkOnDarkGlass,
        hasWallpaper: false
    )
    private var lastHasWallpaper = false
    private var lastIsDark = true
    private var lastMiddlePolarity: TextPolarity = .lightInkOnDarkGlass
    private var protectedButtonsCount = 0

    private let savedViewStates = NSMapTable<UIView, SavedViewBox>.weakToStrongObjects()
    private let clearedViews = NSHashTable<UIView>.weakObjects()
    private let clearedChrome = NSHashTable<UIView>.weakObjects()
    private let headerCards = NSMapTable<UIView, LKProfileHeaderGlassView>.weakToStrongObjects()
    private let allHeaderCards = NSHashTable<LKProfileHeaderGlassView>.weakObjects()

    private init() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleGlassThemeChanged),
            name: LKGlobalGlassThemeController.didPreviewChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleGlassThemeChanged),
            name: LKGlobalGlassThemeController.didChangeNotification,
            object: nil
        )
    }

    public var diagnosticSummary: String {
        let vcName = activeVC.map { String(describing: type(of: $0)) } ?? "none"
        return "profile-canvas=\(isActive ? "ON" : "OFF")(mode=\(activeMode.rawValue),vc=\(vcName),cleared=\(clearedViews.allObjects.count),hdr=\(clearedChrome.allObjects.count),cards=\(allHeaderCards.allObjects.count),protectedBtns=\(protectedButtonsCount))"
    }

    /// Synchronizes ProfileCanvas against current host state, scope, appearance, and wallpaper.
    public func sync(
        config: LuminaConfig,
        scope: SceneScope,
        targetViewController: UIViewController?,
        window: UIWindow?,
        appearance: ResolvedInterfaceStyle,
        middlePolarity: TextPolarity,
        hasWallpaper: Bool
    ) {
        let mode = LKProfileCanvasPolicy.resolveMode(
            masterEnabled: config.masterEnabled,
            profileCanvasEnabled: config.profileCanvasEnabled,
            otherProfileGlassEnabled: config.profileCanvas.otherProfileGlassEnabled,
            scope: scope
        )
        guard mode != .inactive, let vc = targetViewController, let rootView = vc.viewIfLoaded, let window else {
            if isActive {
                restoreAll()
            }
            return
        }

        if activeVC !== vc || activeMode != mode {
            restoreAll()
        }

        isActive = true
        activeMode = mode
        activeVC = vc
        activeWindow = window
        lastConfig = config
        lastIsDark = (appearance == .dark)
        lastMiddlePolarity = middlePolarity
        lastHasWallpaper = hasWallpaper
        lastStyle = LKProfileSurfaceStyle.resolve(
            settings: config.profileCanvas,
            mode: mode,
            globalTransparency: LKGlobalGlassThemeController.shared.transparency,
            isDark: lastIsDark,
            middlePolarity: middlePolarity,
            hasWallpaper: hasWallpaper,
            reduceTransparency: UIAccessibility.isReduceTransparencyEnabled
        )

        applyToHierarchy(rootView: rootView, window: window, mode: mode, hasWallpaper: hasWallpaper)
        startReconcileTimerIfNeeded()
    }

    /// Losslessly restores every modified host view and removes all Self Profile glass header backdrops.
    public func restoreAll() {
        scrollObservation?.invalidate()
        scrollObservation = nil
        observedScrollView = nil
        reconcileTimer?.invalidate()
        reconcileTimer = nil

        for card in allHeaderCards.allObjects {
            card.removeFromSuperview()
        }
        allHeaderCards.removeAllObjects()
        headerCards.removeAllObjects()

        for view in clearedViews.allObjects {
            if let saved = savedViewStates.object(forKey: view)?.value {
                view.backgroundColor = saved.backgroundColor
                view.isOpaque = saved.isOpaque
                view.layer.cornerRadius = saved.cornerRadius
                view.layer.borderWidth = saved.borderWidth
                view.layer.borderColor = saved.borderColor
            }
        }

        savedViewStates.removeAllObjects()
        clearedViews.removeAllObjects()
        clearedChrome.removeAllObjects()

        activeVC = nil
        activeWindow = nil
        activeMode = .inactive
        protectedButtonsCount = 0
        isActive = false
    }

    // MARK: - Live Global Glass Slider Sync

    @objc private func handleGlassThemeChanged() {
        guard isActive else { return }
        lastStyle = LKProfileSurfaceStyle.resolve(
            settings: lastConfig.profileCanvas,
            mode: activeMode,
            globalTransparency: LKGlobalGlassThemeController.shared.transparency,
            isDark: lastIsDark,
            middlePolarity: lastMiddlePolarity,
            hasWallpaper: lastHasWallpaper,
            reduceTransparency: UIAccessibility.isReduceTransparencyEnabled
        )
        for card in allHeaderCards.allObjects {
            card.apply(style: lastStyle)
        }
    }

    // MARK: - Timer & Scroll KVO (Zero Global Swizzles)

    private func startReconcileTimerIfNeeded() {
        guard reconcileTimer == nil else { return }
        let timer = Timer(timeInterval: 0.45, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isActive else { return }
                guard let rootView = self.activeVC?.viewIfLoaded,
                      let window = self.activeWindow,
                      rootView.window != nil else {
                    self.restoreAll()
                    return
                }
                self.applyToHierarchy(
                    rootView: rootView,
                    window: window,
                    mode: self.activeMode,
                    hasWallpaper: self.lastHasWallpaper
                )
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        reconcileTimer = timer
    }

    private func attachScrollObserverIfNeeded(to scrollView: UIScrollView) {
        guard observedScrollView !== scrollView else { return }
        scrollObservation?.invalidate()
        observedScrollView = scrollView
        scrollObservation = scrollView.observe(\.contentOffset, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, self.isActive else { return }
                for card in self.allHeaderCards.allObjects {
                    card.apply(style: self.lastStyle)
                }
            }
        }
    }

    // MARK: - Scoped Hierarchy Traversal

    private func applyToHierarchy(
        rootView: UIView,
        window: UIWindow,
        mode: LKProfileCanvasMode,
        hasWallpaper: Bool
    ) {
        // Without a custom wallpaper in `.otherGlassOnly`, leave Others' Profile strictly native.
        if mode == .otherGlassOnly && !hasWallpaper {
            for card in allHeaderCards.allObjects {
                card.removeFromSuperview()
            }
            allHeaderCards.removeAllObjects()
            headerCards.removeAllObjects()
            return
        }

        clearBackgroundIfNeeded(rootView)
        var primaryScroll: UIScrollView?
        var primaryArea: CGFloat = 0
        var headerCardHost: UIView?
        var protectedCount = 0

        func scan(_ view: UIView, depth: Int) {
            guard depth < 11, !view.isHidden, view.alpha > 0.05 else { return }
            if String(describing: type(of: view)).hasPrefix("LK") { return }

            if let button = view as? UIButton,
               LKProfileElementFilter.isProtectedActionLabel(button.currentTitle ?? button.accessibilityLabel) {
                protectedCount += 1
                return
            }

            // Never enter or clear media grid cells (video/photo cover tiles).
            if let cell = view as? UICollectionViewCell,
               LKProfileElementFilter.isMediaGridCell(
                   frameWidth: cell.bounds.width,
                   frameHeight: cell.bounds.height,
                   windowWidth: window.bounds.width
               ) {
                return
            }

            if let sv = view as? UIScrollView {
                if !sv.isPagingEnabled {
                    let area = sv.bounds.width * sv.bounds.height
                    if area > primaryArea && sv.bounds.height >= 220 {
                        primaryArea = area
                        primaryScroll = sv
                    }
                }
                if mode == .selfFull || hasWallpaper {
                    clearBackgroundIfNeeded(sv)
                }
            }

            let frameInWin = view.convert(view.bounds, to: window)
            let hasScroll = containsScrollView(view, depth: 0)
            let hasProtectedBtn = containsProtectedActionButton(view, depth: 0)

            if lastConfig.profileCanvas.transparentizeHeader,
               LKProfileElementFilter.isClearableTopChrome(
                   frameInWindow: frameInWin,
                   windowBounds: window.bounds,
                   hasScrollContent: hasScroll,
                   containsProtectedAction: hasProtectedBtn,
                   isWindow: view === window
               ) {
                if clearBackgroundIfNeeded(view) {
                    clearedChrome.add(view)
                }
            } else if LKProfileElementFilter.isClearableBottomChrome(
                frameInWindow: frameInWin,
                windowBounds: window.bounds,
                hasScrollContent: hasScroll,
                isWindow: view === window,
                mode: mode
            ) {
                if clearBackgroundIfNeeded(view) {
                    clearedChrome.add(view)
                }
            } else if lastConfig.profileCanvas.transparentizeTabStrip,
                      LKProfileElementFilter.isClearableTabStrip(
                          frameInWindow: frameInWin,
                          windowBounds: window.bounds,
                          hasScrollContent: hasScroll,
                          mode: mode
                      ),
                      !(view is UIControl), !(view is UIImageView), !(view is UILabel) {
                if clearBackgroundIfNeeded(view) {
                    clearedChrome.add(view)
                }
            } else if LKProfileElementFilter.isClearableContainer(
                frameInWindow: frameInWin,
                windowBounds: window.bounds,
                cornerRadius: view.layer.cornerRadius,
                isImageView: view is UIImageView,
                isControlOrButton: view is UIControl,
                isLabel: view is UILabel,
                isScrollView: view is UIScrollView,
                isTextInput: (view is UITextField || view is UITextView),
                containsProtectedAction: hasProtectedBtn,
                mode: mode
            ) {
                // In `.selfFull` with glassHeaderCardEnabled, pick at most 1 clean header info container.
                if mode == .selfFull,
                   lastConfig.profileCanvas.glassHeaderCardEnabled,
                   headerCardHost == nil,
                   depth >= 1, depth <= 5,
                   LKProfileElementFilter.isGlassCardHeaderCandidate(
                       frameInWindow: frameInWin,
                       windowBounds: window.bounds,
                       hasScrollContent: hasScroll,
                       mode: mode
                   ) {
                    headerCardHost = view
                }
                if depth <= 4 {
                    clearBackgroundIfNeeded(view)
                }
            }

            // Avoid descending into full-width paging collection views containing media grids
            // when in `.otherGlassOnly` mode.
            if mode == .otherGlassOnly, let cv = view as? UICollectionView, cv.isPagingEnabled {
                return
            }

            for sub in view.subviews {
                scan(sub, depth: depth + 1)
            }
        }

        scan(rootView, depth: 0)
        protectedButtonsCount = protectedCount

        if let host = headerCardHost, mode == .selfFull, lastConfig.profileCanvas.glassHeaderCardEnabled {
            for existing in allHeaderCards.allObjects where existing.superview !== host {
                existing.removeFromSuperview()
                allHeaderCards.remove(existing)
            }
            if headerCards.object(forKey: host) == nil {
                headerCards.removeAllObjects()
            }
            let card = ensureHeaderCard(for: host, horizontalInset: CGFloat(lastStyle.horizontalInset))
            card.apply(style: lastStyle)
        } else {
            for existing in allHeaderCards.allObjects {
                existing.removeFromSuperview()
            }
            allHeaderCards.removeAllObjects()
            headerCards.removeAllObjects()
        }

        if let primaryScroll {
            attachScrollObserverIfNeeded(to: primaryScroll)
        }
    }

    private func ensureHeaderCard(for host: UIView, horizontalInset: CGFloat) -> LKProfileHeaderGlassView {
        if let existing = headerCards.object(forKey: host) {
            existing.attach(to: host, horizontalInset: horizontalInset)
            return existing
        }
        let card = LKProfileHeaderGlassView()
        card.attach(to: host, horizontalInset: horizontalInset)
        headerCards.setObject(card, forKey: host)
        allHeaderCards.add(card)
        return card
    }

    @discardableResult
    private func clearBackgroundIfNeeded(_ view: UIView) -> Bool {
        guard let existing = view.backgroundColor, existing != .clear else {
            return false
        }
        if savedViewStates.object(forKey: view) == nil {
            savedViewStates.setObject(
                SavedViewBox(SavedViewState(
                    backgroundColor: existing,
                    isOpaque: view.isOpaque,
                    cornerRadius: view.layer.cornerRadius,
                    borderWidth: view.layer.borderWidth,
                    borderColor: view.layer.borderColor
                )),
                forKey: view
            )
            clearedViews.add(view)
        }
        view.backgroundColor = .clear
        view.isOpaque = false
        return true
    }

    private func containsScrollView(_ root: UIView, depth: Int) -> Bool {
        guard depth < 3 else { return false }
        if root is UIScrollView { return true }
        for sub in root.subviews {
            if containsScrollView(sub, depth: depth + 1) { return true }
        }
        return false
    }

    private func containsProtectedActionButton(_ root: UIView, depth: Int) -> Bool {
        guard depth < 3 else { return false }
        if let btn = root as? UIButton,
           LKProfileElementFilter.isProtectedActionLabel(btn.currentTitle ?? btn.accessibilityLabel) {
            return true
        }
        for sub in root.subviews {
            if containsProtectedActionButton(sub, depth: depth + 1) { return true }
        }
        return false
    }
}
#endif
