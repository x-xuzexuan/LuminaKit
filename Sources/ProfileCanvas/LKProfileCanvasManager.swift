#if canImport(UIKit)
import UIKit
import LuminaCore
import LKGlassKit

/// Dedicated non-intercepting Liquid Glass header backdrop (`LK`-prefixed so host scanners ignore it)
/// mounted behind the Self Profile info block ONLY in `.selfFull` mode using genuine iOS 26/27 `LKGlassSurface`.
@MainActor
private final class LKProfileHeaderGlassView: UIView {
    private let glassSurface = LKGlassSurface(shape: .rounded(24), style: .clear)
    private var leadingConstraint: NSLayoutConstraint?
    private var trailingConstraint: NSLayoutConstraint?
    private var lastAppliedStyle: LKProfileSurfaceStyle?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        layer.cornerCurve = .continuous
        clipsToBounds = true

        glassSurface.translatesAutoresizingMaskIntoConstraints = false
        glassSurface.isUserInteractionEnabled = false
        glassSurface.followsGlobalGlassMaterial = true
        addSubview(glassSurface)

        NSLayoutConstraint.activate([
            glassSurface.topAnchor.constraint(equalTo: topAnchor),
            glassSurface.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassSurface.trailingAnchor.constraint(equalTo: trailingAnchor),
            glassSurface.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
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
        guard lastAppliedStyle != style else { return }
        lastAppliedStyle = style
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backgroundColor = .clear
        layer.cornerRadius = CGFloat(style.cornerRadius)
        glassSurface.updateShapeOnly(.rounded(CGFloat(style.cornerRadius)))
        glassSurface.configure(
            tintColor: UIColor(white: style.fillWhite, alpha: style.fillAlpha * 0.60),
            updateTint: true
        )
        layer.borderWidth = CGFloat(style.borderWidth)
        layer.borderColor = UIColor(white: style.borderWhite, alpha: style.borderAlpha).cgColor
        CATransaction.commit()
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
        let layerBackgroundColor: CGColor?
        let alpha: CGFloat
        let isOpaque: Bool
        let cornerRadius: CGFloat
        let borderWidth: CGFloat
        let borderColor: CGColor?
    }

    private struct SavedLayerOpacity {
        let opacity: Float
        let isHidden: Bool
    }

    private final class SavedLayerBox {
        let value: SavedLayerOpacity
        init(_ value: SavedLayerOpacity) { self.value = value }
    }

    private struct SavedLabelColor {
        let originalColor: UIColor?
        var lastAppliedColor: UIColor?
    }

    private final class SavedLabelBox {
        var value: SavedLabelColor
        init(_ value: SavedLabelColor) { self.value = value }
    }

    private final class SavedViewBox {
        let value: SavedViewState
        init(_ value: SavedViewState) { self.value = value }
    }

    public private(set) var isActive = false
    public private(set) var activeMode: LKProfileCanvasMode = .inactive
    private weak var activeVC: UIViewController?
    private weak var activeWindow: UIWindow?
    private var savedOverrideStyle: UIUserInterfaceStyle?
    private weak var styledVC: UIViewController?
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
    private var topCoverProbe: String = "none"

    private let savedViewStates = NSMapTable<UIView, SavedViewBox>.weakToStrongObjects()
    private let savedLayerStates = NSMapTable<CALayer, SavedLayerBox>.weakToStrongObjects()
    private let modifiedLayers = NSHashTable<CALayer>.weakObjects()
    private let savedLabelColors = NSMapTable<UILabel, SavedLabelBox>.weakToStrongObjects()
    private let recoloredLabels = NSHashTable<UILabel>.weakObjects()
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
        return "profile-canvas=\(isActive ? "ON" : "OFF")(mode=\(activeMode.rawValue),vc=\(vcName),cleared=\(clearedViews.allObjects.count),hdr=\(clearedChrome.allObjects.count),cards=\(allHeaderCards.allObjects.count),protectedBtns=\(protectedButtonsCount),topCover=\(topCoverProbe))"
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
            scope: scope,
            hasWallpaper: hasWallpaper
        )
        guard mode != .inactive, let vc = targetViewController, let rootView = vc.viewIfLoaded, let window else {
            if isActive {
                restoreAll()
            }
            return
        }

        if let activeVC, activeVC !== vc && activeVC.viewIfLoaded?.window == nil {
            restoreAll()
        } else if activeMode != mode && isActive {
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

        // Sync host UIUserInterfaceStyle immediately so Douyin paints bio (`点击添加介绍`),
        // `编辑主页`, action icons (`我的订单`...), and tabs (`作品/日常/评价`) in crisp white
        // on frame 0 over dark wallpapers instead of flashing black and recoloring 0.45s later!
        if mode == .selfFull && hasWallpaper {
            let targetStyle: UIUserInterfaceStyle = lastStyle.useDarkInkSurface ? .dark : .light
            if styledVC !== vc {
                if let oldVC = styledVC, let saved = savedOverrideStyle {
                    oldVC.overrideUserInterfaceStyle = saved
                }
                styledVC = vc
                savedOverrideStyle = vc.overrideUserInterfaceStyle
            }
            if vc.overrideUserInterfaceStyle != targetStyle {
                vc.overrideUserInterfaceStyle = targetStyle
            }
        }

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
                view.layer.backgroundColor = saved.layerBackgroundColor
                view.alpha = saved.alpha
                view.isOpaque = saved.isOpaque
                view.layer.cornerRadius = saved.cornerRadius
                view.layer.borderWidth = saved.borderWidth
                view.layer.borderColor = saved.borderColor
            }
        }

        for layer in modifiedLayers.allObjects {
            if let saved = savedLayerStates.object(forKey: layer)?.value {
                layer.opacity = saved.opacity
                layer.isHidden = saved.isHidden
            }
        }
        savedLayerStates.removeAllObjects()
        modifiedLayers.removeAllObjects()

        for label in recoloredLabels.allObjects {
            if let saved = savedLabelColors.object(forKey: label)?.value {
                label.textColor = saved.originalColor
            }
        }
        savedLabelColors.removeAllObjects()
        recoloredLabels.removeAllObjects()

        savedViewStates.removeAllObjects()
        clearedViews.removeAllObjects()
        clearedChrome.removeAllObjects()

        if let oldVC = styledVC, let saved = savedOverrideStyle {
            oldVC.overrideUserInterfaceStyle = saved
        }
        styledVC = nil
        savedOverrideStyle = nil
        activeVC = nil
        activeWindow = nil
        activeMode = .inactive
        protectedButtonsCount = 0
        topCoverProbe = "none"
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
        var detectedCover = "none"

        func scan(_ view: UIView, depth: Int) {
            guard depth < 16, !view.isHidden, view.alpha > 0.05 else { return }
            if String(describing: type(of: view)).hasPrefix("LK") { return }

            if let button = view as? UIButton,
               LKProfileElementFilter.isProtectedActionLabel(button.currentTitle ?? button.accessibilityLabel) {
                protectedCount += 1
                return
            }

            if let label = view as? UILabel {
                if mode == .selfFull && hasWallpaper {
                    applyAdaptiveInkIfNeeded(to: label)
                }
                return
            }

            let frameInWin = view.convert(view.bounds, to: window)

            // In Self Profile over custom wallpaper, fade BOTH the top cover image/blur AND Douyin's
            // dominant-color flat slab (`CAGradientLayer` / solid `CALayer` / `UIImageView`) extending
            // down to ~72% of screen height behind stats & tabs, so wallpaper renders edge-to-edge.
            if mode == .selfFull && hasWallpaper,
               frameInWin.width >= window.bounds.width * 0.78,
               frameInWin.height >= 72,
               frameInWin.height <= window.bounds.height * 0.72,
               frameInWin.maxY >= 80,
               frameInWin.minY <= 160 {
                let isDecorative = isDecorativeBannerSubtree(view)
                let isTopBannerImage = (view is UIImageView) && isDecorative
                let isTopBlur = (view is UIVisualEffectView) && view.subviews.count <= 2 && isDecorative
                let hasLayerImage = (view.layer.contents != nil && isDecorative && !(view is UILabel) && !(view is UIControl))
                if isTopBannerImage || isTopBlur || hasLayerImage {
                    if view.alpha > 0.01 {
                        saveViewStateIfNeeded(view)
                        CATransaction.begin()
                        CATransaction.setDisableActions(true)
                        view.alpha = 0.0
                        CATransaction.commit()
                    }
                    if detectedCover == "none" {
                        detectedCover = "\(String(describing: type(of: view))):\(Int(frameInWin.height))"
                    }
                    return
                }
                // Always hide decorative gradient & flat dominant-color sublayers on wide top containers,
                // even when the container also holds labels/buttons (`God`, `4 获赞`, `编辑主页`).
                if !(view is UIControl), !(view is UIScrollView), !(view is UIImageView) {
                    if hideTopBackdropSublayersIfNeeded(in: view.layer) && detectedCover == "none" {
                        detectedCover = "L(\(String(describing: type(of: view)))):\(Int(frameInWin.height))"
                    }
                }
            }

            // Never enter or clear tall media grid cells (video/photo cover tiles),
            // while still allowing short horizontal tab-strip pills (`作品`/`日常`/`评价`) to receive ink updates.
            if let cell = view as? UICollectionViewCell,
               cell.bounds.height >= 90,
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

            let hasScroll = containsScrollView(view, depth: 0)
            let hasProtectedBtn = containsProtectedActionButton(view, depth: 0)

            if lastConfig.profileCanvas.transparentizeHeader,
               LKProfileElementFilter.isClearableTopChrome(
                   frameInWindow: frameInWin,
                   windowBounds: window.bounds,
                   hasScrollContent: hasScroll,
                   containsProtectedAction: false,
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
                containsProtectedAction: (mode == .otherGlassOnly ? hasProtectedBtn : false),
                mode: mode
            ) {
                // In `.selfFull` with glassHeaderCardEnabled, pick at most 1 clean header info container.
                if mode == .selfFull,
                   lastConfig.profileCanvas.glassHeaderCardEnabled,
                   headerCardHost == nil,
                   depth >= 1, depth <= 6,
                   LKProfileElementFilter.isGlassCardHeaderCandidate(
                       frameInWindow: frameInWin,
                       windowBounds: window.bounds,
                       hasScrollContent: hasScroll,
                       mode: mode
                   ) {
                    headerCardHost = view
                }
                if depth <= 15 {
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
        topCoverProbe = detectedCover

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
        let existingViewBg = view.backgroundColor
        let existingLayerBg = view.layer.backgroundColor
        let hasOpaqueViewBg = (existingViewBg != nil && existingViewBg != .clear)
        let hasOpaqueLayerBg = (existingLayerBg != nil && (existingLayerBg?.alpha ?? 0) > 0.01)
        guard hasOpaqueViewBg || hasOpaqueLayerBg else {
            return false
        }
        saveViewStateIfNeeded(view)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        view.backgroundColor = .clear
        view.layer.backgroundColor = nil
        view.isOpaque = false
        CATransaction.commit()
        return true
    }

    private func saveViewStateIfNeeded(_ view: UIView) {
        guard savedViewStates.object(forKey: view) == nil else { return }
        savedViewStates.setObject(
            SavedViewBox(SavedViewState(
                backgroundColor: view.backgroundColor,
                layerBackgroundColor: view.layer.backgroundColor,
                alpha: view.alpha,
                isOpaque: view.isOpaque,
                cornerRadius: view.layer.cornerRadius,
                borderWidth: view.layer.borderWidth,
                borderColor: view.layer.borderColor
            )),
            forKey: view
        )
        clearedViews.add(view)
    }

    private func isDecorativeBannerSubtree(_ root: UIView, depth: Int = 0) -> Bool {
        if depth > 3 { return false }
        for sub in root.subviews {
            if sub is UIControl || sub is UILabel || sub is UIScrollView || sub is UITextField || sub is UITextView {
                return false
            }
            if !isDecorativeBannerSubtree(sub, depth: depth + 1) {
                return false
            }
        }
        return true
    }

    @discardableResult
    private func hideTopBackdropSublayersIfNeeded(in layer: CALayer) -> Bool {
        guard let sublayers = layer.sublayers else { return false }
        var hidAny = false
        for sub in sublayers {
            guard !sub.isHidden, sub.opacity > 0.02 else { continue }
            let isGradient = sub is CAGradientLayer
            let isSolidColorLeaf = (type(of: sub) == CALayer.self)
                && sub.contents == nil
                && (sub.sublayers?.isEmpty ?? true)
                && (sub.backgroundColor?.alpha ?? 0) > 0.08
            guard isGradient || isSolidColorLeaf else { continue }
            guard sub.bounds.width >= layer.bounds.width * 0.72,
                  sub.bounds.height >= 48 else { continue }
            if savedLayerStates.object(forKey: sub) == nil {
                savedLayerStates.setObject(
                    SavedLayerBox(SavedLayerOpacity(opacity: sub.opacity, isHidden: sub.isHidden)),
                    forKey: sub
                )
                modifiedLayers.add(sub)
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            sub.opacity = 0.0
            sub.isHidden = true
            CATransaction.commit()
            hidAny = true
        }
        return hidAny
    }

    private func applyAdaptiveInkIfNeeded(to label: UILabel) {
        // Refresh baseline if Douyin reassigned textColor (e.g. cell reuse / dynamic theme update).
        let currentColor = label.textColor
        let box: SavedLabelBox
        if let existing = savedLabelColors.object(forKey: label) {
            if let lastApplied = existing.value.lastAppliedColor,
               let currentColor,
               !colorsRoughlyEqual(currentColor, lastApplied) {
                existing.value = SavedLabelColor(originalColor: currentColor, lastAppliedColor: nil)
            }
            box = existing
        } else {
            box = SavedLabelBox(SavedLabelColor(originalColor: currentColor, lastAppliedColor: nil))
            savedLabelColors.setObject(box, forKey: label)
            recoloredLabels.add(label)
        }
        guard let original = box.value.originalColor else { return }
        // Never overwrite vivid badge/pill labels or labels sitting inside vividly colored chips.
        if hasVividPillAncestor(label) {
            if box.value.lastAppliedColor != nil {
                label.textColor = original
                box.value.lastAppliedColor = nil
            }
            return
        }
        let resolved = original.resolvedColor(with: label.traitCollection)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0, w: CGFloat = 0
        let lum: Double
        if resolved.getRed(&r, green: &g, blue: &b, alpha: &a) {
            let spread = max(r, max(g, b)) - min(r, min(g, b))
            if spread >= 0.28 {
                if box.value.lastAppliedColor != nil {
                    label.textColor = original
                    box.value.lastAppliedColor = nil
                }
                return
            }
            lum = WCAGContrastChecker.relativeLuminance(r: Double(r), g: Double(g), b: Double(b))
        } else if resolved.getWhite(&w, alpha: &a) {
            lum = WCAGContrastChecker.relativeLuminance(r: Double(w), g: Double(w), b: Double(w))
        } else {
            return
        }
        if lastStyle.useDarkInkSurface && lum < 0.42 {
            let targetAlpha: CGFloat = lum < 0.12 ? 0.96 : 0.78
            let next = UIColor(white: 1.0, alpha: targetAlpha)
            if let cur = label.textColor, colorsRoughlyEqual(cur, next) {
                box.value.lastAppliedColor = next
            } else {
                label.textColor = next
                box.value.lastAppliedColor = next
            }
        } else if !lastStyle.useDarkInkSurface && lum > 0.65 {
            let next = UIColor(white: 0.08, alpha: lum > 0.85 ? 0.94 : 0.72)
            if let cur = label.textColor, colorsRoughlyEqual(cur, next) {
                box.value.lastAppliedColor = next
            } else {
                label.textColor = next
                box.value.lastAppliedColor = next
            }
        } else if box.value.lastAppliedColor != nil {
            if let cur = label.textColor, !colorsRoughlyEqual(cur, original) {
                label.textColor = original
            }
            box.value.lastAppliedColor = nil
        }
    }

    private func hasVividPillAncestor(_ label: UILabel) -> Bool {
        var cursor = label.superview
        var hops = 0
        while let view = cursor, hops < 2 {
            if let bg = view.backgroundColor?.resolvedColor(with: view.traitCollection),
               isVividOpaqueColor(bg) {
                return true
            }
            if let layerBg = view.layer.backgroundColor,
               isVividOpaqueColor(UIColor(cgColor: layerBg)) {
                return true
            }
            cursor = view.superview
            hops += 1
        }
        return false
    }

    private func isVividOpaqueColor(_ color: UIColor) -> Bool {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard color.getRed(&r, green: &g, blue: &b, alpha: &a), a >= 0.65 else {
            return false
        }
        return (max(r, max(g, b)) - min(r, min(g, b))) >= 0.28
    }

    private func colorsRoughlyEqual(_ a: UIColor, _ b: UIColor) -> Bool {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        if a.getRed(&r1, green: &g1, blue: &b1, alpha: &a1),
           b.getRed(&r2, green: &g2, blue: &b2, alpha: &a2) {
            return abs(r1 - r2) < 0.02 && abs(g1 - g2) < 0.02 && abs(b1 - b2) < 0.02 && abs(a1 - a2) < 0.02
        }
        var w1: CGFloat = 0, w2: CGFloat = 0
        if a.getWhite(&w1, alpha: &a1), b.getWhite(&w2, alpha: &a2) {
            return abs(w1 - w2) < 0.02 && abs(a1 - a2) < 0.02
        }
        return a == b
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
