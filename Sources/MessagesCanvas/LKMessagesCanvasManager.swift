#if canImport(UIKit)
import UIKit
import LuminaCore
import LKGlassKit

/// Single unified Liquid Glass slab (`LK`-prefixed so host scanners ignore it) spanning an entire
/// conversation category block (`置顶` / `好友` / `群聊` / `其他`) inside the scroll view.
///
/// Rendering ONE `UIGlassEffect` per block (max 4 total on screen) eliminates per-row notification-bar
/// capsule seams and matches genuine grouped iOS 27 Liquid Glass aesthetics at locked 120Hz.
@MainActor
private final class LKMessagesGroupGlassCardView: UIView {
    private let glassSurface = LKGlassSurface(shape: .rounded(24), style: .clear)
    private let borderLayer = CAShapeLayer()
    private var separatorViews: [UIView] = []
    private var currentCornerRadius: CGFloat = 24
    private var currentBorderWidth: CGFloat = 0
    private var currentBorderColor: CGColor?
    private var lastAppliedStyle: LKMessagesSurfaceStyle?
    private var lastAppliedSeparatorYs: [CGFloat] = []
    private var lastAppliedShowSeparators: Bool = false
    private var lastBorderBoundsSize: CGSize = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        layer.cornerCurve = .continuous
        layer.zPosition = -100
        clipsToBounds = true

        glassSurface.isUserInteractionEnabled = false
        glassSurface.translatesAutoresizingMaskIntoConstraints = false
        glassSurface.followsGlobalGlassMaterial = true
        addSubview(glassSurface)

        borderLayer.fillColor = UIColor.clear.cgColor
        borderLayer.lineJoin = .round
        layer.addSublayer(borderLayer)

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

    override func layoutSubviews() {
        super.layoutSubviews()
        updateBorderPath()
    }

    func apply(style: LKMessagesSurfaceStyle, localSeparatorYs: [CGFloat], showSeparators: Bool) {
        let styleChanged = (lastAppliedStyle != style)
        if styleChanged {
            lastAppliedStyle = style
            let radius = max(20, CGFloat(style.cornerRadius))
            currentCornerRadius = radius
            layer.cornerRadius = radius
            glassSurface.updateShapeOnly(.rounded(radius))
            // Only push tint updates when style actually changes -> avoids UIGlassEffect churn & 1-frame white flash.
            glassSurface.configure(
                tintColor: UIColor(white: style.fillWhite, alpha: style.fillAlpha),
                updateTint: true
            )
            currentBorderWidth = CGFloat(style.borderWidth)
            currentBorderColor = UIColor(white: style.borderWhite, alpha: style.borderAlpha).cgColor
            lastBorderBoundsSize = .zero
            updateBorderPath()
        } else if lastBorderBoundsSize != bounds.size {
            updateBorderPath()
        }

        let sepsChanged = (lastAppliedShowSeparators != showSeparators)
            || !separatorArraysRoughlyEqual(lastAppliedSeparatorYs, localSeparatorYs)
        guard styleChanged || sepsChanged || lastBorderBoundsSize != bounds.size else {
            return
        }
        lastAppliedShowSeparators = showSeparators
        lastAppliedSeparatorYs = localSeparatorYs

        let sepCount = showSeparators ? localSeparatorYs.count : 0
        while separatorViews.count < sepCount {
            let line = UIView()
            line.isUserInteractionEnabled = false
            addSubview(line)
            separatorViews.append(line)
        }
        let sepColor = UIColor(white: style.separatorWhite, alpha: max(0.11, style.separatorAlpha))
        let leadingX: CGFloat = 72
        let trailingPad: CGFloat = 16
        for (idx, line) in separatorViews.enumerated() {
            if idx < sepCount {
                line.isHidden = false
                if line.backgroundColor != sepColor {
                    line.backgroundColor = sepColor
                }
                let nextFrame = CGRect(
                    x: leadingX,
                    y: localSeparatorYs[idx],
                    width: max(0, bounds.width - leadingX - trailingPad),
                    height: 0.5
                )
                if line.frame != nextFrame {
                    line.frame = nextFrame
                }
            } else if !line.isHidden {
                line.isHidden = true
            }
        }
    }

    private func separatorArraysRoughlyEqual(_ a: [CGFloat], _ b: [CGFloat]) -> Bool {
        guard a.count == b.count else { return false }
        for i in 0..<a.count where abs(a[i] - b[i]) > 0.5 {
            return false
        }
        return true
    }

    private func updateBorderPath() {
        guard currentBorderWidth > 0, let color = currentBorderColor, bounds.width > 2, bounds.height > 2 else {
            borderLayer.isHidden = true
            lastBorderBoundsSize = bounds.size
            return
        }
        if lastBorderBoundsSize == bounds.size && !borderLayer.isHidden {
            return
        }
        lastBorderBoundsSize = bounds.size
        let inset = currentBorderWidth * 0.5
        let rect = bounds.insetBy(dx: inset, dy: inset)
        let r = min(currentCornerRadius, min(rect.width, rect.height) * 0.5)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        borderLayer.isHidden = false
        borderLayer.frame = bounds
        borderLayer.path = UIBezierPath(roundedRect: rect, cornerRadius: r).cgPath
        borderLayer.lineWidth = currentBorderWidth
        borderLayer.strokeColor = color
        CATransaction.commit()
    }
}

/// Safe, zero-global-swizzle M3/M7.5 Messages Canvas manager.
///
/// Renders at most **4 unified Liquid Glass slabs** (`置顶` / `好友` / `群聊` / `其他`) directly
/// behind visible rows inside the scroll view — zero per-row capsule strips, zero global hooks,
/// 100% lossless rollback, and live 120Hz tracking of `LKGlobalGlassThemeController`.
@MainActor
public final class LKMessagesCanvasManager {
    public static let shared = LKMessagesCanvasManager()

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

    private struct SavedLabelAppearance {
        let originalColor: UIColor?
        let originalAttributedText: NSAttributedString?
        var lastAppliedColor: UIColor?
        var lastAppliedAttributedText: NSAttributedString?
    }

    private final class SavedLabelBox {
        var value: SavedLabelAppearance
        init(_ value: SavedLabelAppearance) { self.value = value }
    }

    private struct SavedTableState {
        let separatorStyle: UITableViewCell.SeparatorStyle
        let separatorColor: UIColor?
        let backgroundView: UIView?
    }

    private final class SavedViewBox {
        let value: SavedViewState
        init(_ value: SavedViewState) { self.value = value }
    }

    private final class SavedTableBox {
        let value: SavedTableState
        init(_ value: SavedTableState) { self.value = value }
    }

    private struct SavedNavBarState {
        let isTranslucent: Bool
        let standardAppearance: UINavigationBarAppearance
        let scrollEdgeAppearance: UINavigationBarAppearance?
        let compactAppearance: UINavigationBarAppearance?
    }

    private final class SavedNavBarBox {
        let value: SavedNavBarState
        init(_ value: SavedNavBarState) { self.value = value }
    }

    public private(set) var isActive = false
    public private(set) var activeMode: LKMessagesCanvasMode = .inactive
    private weak var activeVC: UIViewController?
    private weak var activeWindow: UIWindow?
    private var savedOverrideStyle: UIUserInterfaceStyle?
    private weak var styledVC: UIViewController?
    private weak var observedScrollView: UIScrollView?
    private weak var groupCardHostScrollView: UIScrollView?
    private var scrollObservation: NSKeyValueObservation?
    private var reconcileTimer: Timer?

    private var lastConfig: LuminaConfig = .default
    private var lastStyle = LKMessagesSurfaceStyle.resolve(
        settings: .default,
        globalTransparency: GlobalGlassMaterialSettings.default.transparency,
        isDark: true,
        middlePolarity: .lightInkOnDarkGlass,
        hasWallpaper: false
    )
    private var lastHasWallpaper = false
    private var lastIsDark = true
    private var lastMiddlePolarity: TextPolarity = .lightInkOnDarkGlass

    private let savedViewStates = NSMapTable<UIView, SavedViewBox>.weakToStrongObjects()
    private let savedLayerStates = NSMapTable<CALayer, SavedLayerBox>.weakToStrongObjects()
    private let modifiedLayers = NSHashTable<CALayer>.weakObjects()
    private let savedTableStates = NSMapTable<UITableView, SavedTableBox>.weakToStrongObjects()
    private let savedNavBarStates = NSMapTable<UINavigationBar, SavedNavBarBox>.weakToStrongObjects()
    private let trackedNavBars = NSHashTable<UINavigationBar>.weakObjects()
    private let savedLabelAppearances = NSMapTable<UILabel, SavedLabelBox>.weakToStrongObjects()
    private let recoloredLabels = NSHashTable<UILabel>.weakObjects()
    private let clearedViews = NSHashTable<UIView>.weakObjects()
    private let trackedLists = NSHashTable<UIScrollView>.weakObjects()
    private let styledCells = NSHashTable<UIView>.weakObjects()
    private let clearedChrome = NSHashTable<UIView>.weakObjects()

    /// Strictly capped pool of 4 reusable big Liquid Glass group cards (`置顶`/`好友`/`群聊`/`其他`).
    private var groupCardPool: [LKMessagesGroupGlassCardView] = []
    private var visibleGroupCardCount: Int = 0
    private var topOpaqueProbe: String = "none"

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
        return "messages-canvas=\(isActive ? "ON" : "OFF")(mode=\(activeMode.rawValue),vc=\(vcName),lists=\(trackedLists.allObjects.count),cells=\(styledCells.allObjects.count),cleared=\(clearedViews.allObjects.count),cards=\(visibleGroupCardCount),hdr=\(clearedChrome.allObjects.count),blk=\(topOpaqueProbe))"
    }

    /// Synchronizes MessagesCanvas against current host state, scope, appearance, and wallpaper.
    public func sync(
        config: LuminaConfig,
        scope: SceneScope,
        targetViewController: UIViewController?,
        window: UIWindow?,
        appearance: ResolvedInterfaceStyle,
        middlePolarity: TextPolarity,
        hasWallpaper: Bool
    ) {
        let mode = LKMessagesCanvasPolicy.resolveMode(
            masterEnabled: config.masterEnabled,
            messagesCanvasEnabled: config.messagesCanvasEnabled,
            hasWallpaper: hasWallpaper,
            scope: scope
        )
        guard mode != .inactive, let vc = targetViewController, let rootView = vc.viewIfLoaded, let window else {
            if isActive {
                restoreAll()
            }
            return
        }

        if let activeVC, activeVC !== vc, activeVC.viewIfLoaded?.window == nil {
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
        lastStyle = LKMessagesSurfaceStyle.resolve(
            settings: config.messagesCanvas,
            globalTransparency: LKGlobalGlassThemeController.shared.transparency,
            isDark: lastIsDark,
            middlePolarity: middlePolarity,
            hasWallpaper: hasWallpaper,
            reduceTransparency: UIAccessibility.isReduceTransparencyEnabled
        )

        // Drive host UIKit style natively so dark wallpapers emit crisp white ink on frame 0
        // without waiting 0.45s for manual UILabel recoloring (eliminates black-to-white flashes).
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

        applyToHierarchy(rootView: rootView, window: window)
        startReconcileTimerIfNeeded()
    }

    /// Losslessly restores every modified host view, table separator, attributed text, and removes all group cards.
    public func restoreAll() {
        scrollObservation?.invalidate()
        scrollObservation = nil
        observedScrollView = nil
        reconcileTimer?.invalidate()
        reconcileTimer = nil

        for card in groupCardPool {
            card.removeFromSuperview()
        }
        groupCardHostScrollView = nil
        visibleGroupCardCount = 0

        for case let table as UITableView in trackedLists.allObjects {
            if let saved = savedTableStates.object(forKey: table)?.value {
                table.separatorStyle = saved.separatorStyle
                table.separatorColor = saved.separatorColor
                table.backgroundView = saved.backgroundView
            }
        }
        savedTableStates.removeAllObjects()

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
            if let saved = savedLabelAppearances.object(forKey: label)?.value {
                if let origAttr = saved.originalAttributedText {
                    label.attributedText = origAttr
                } else {
                    label.textColor = saved.originalColor
                }
            }
        }
        savedLabelAppearances.removeAllObjects()
        recoloredLabels.removeAllObjects()

        for bar in trackedNavBars.allObjects {
            if let saved = savedNavBarStates.object(forKey: bar)?.value {
                bar.isTranslucent = saved.isTranslucent
                bar.standardAppearance = saved.standardAppearance
                bar.scrollEdgeAppearance = saved.scrollEdgeAppearance
                bar.compactAppearance = saved.compactAppearance
            }
        }
        savedNavBarStates.removeAllObjects()
        trackedNavBars.removeAllObjects()

        savedViewStates.removeAllObjects()
        clearedViews.removeAllObjects()
        trackedLists.removeAllObjects()
        styledCells.removeAllObjects()
        clearedChrome.removeAllObjects()
        topOpaqueProbe = "none"

        if let oldVC = styledVC, let saved = savedOverrideStyle {
            oldVC.overrideUserInterfaceStyle = saved
        }
        styledVC = nil
        savedOverrideStyle = nil
        activeMode = .inactive
        activeVC = nil
        activeWindow = nil
        isActive = false
    }

    // MARK: - Live Global Glass Slider Sync

    @objc private func handleGlassThemeChanged() {
        guard isActive else { return }
        lastStyle = LKMessagesSurfaceStyle.resolve(
            settings: lastConfig.messagesCanvas,
            globalTransparency: LKGlobalGlassThemeController.shared.transparency,
            isDark: lastIsDark,
            middlePolarity: lastMiddlePolarity,
            hasWallpaper: lastHasWallpaper,
            reduceTransparency: UIAccessibility.isReduceTransparencyEnabled
        )
        refreshVisibleListAndGroupCards()
    }

    private func refreshVisibleListAndGroupCards() {
        guard let rootView = activeVC?.viewIfLoaded, let window = activeWindow else { return }
        if let tv = observedScrollView as? UITableView {
            styleVisibleTableCells(in: tv, window: window)
        } else if let cv = observedScrollView as? UICollectionView {
            styleVisibleCollectionCells(in: cv, window: window)
        }
        if rootView.window == nil {
            restoreAll()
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
                self.applyToHierarchy(rootView: rootView, window: window)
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
                guard let self, self.isActive, let window = self.activeWindow else { return }
                if let tv = self.observedScrollView as? UITableView {
                    self.styleVisibleTableCells(in: tv, window: window)
                } else if let cv = self.observedScrollView as? UICollectionView {
                    self.styleVisibleCollectionCells(in: cv, window: window)
                }
            }
        }
    }

    // MARK: - Scoped Hierarchy Traversal

    private func applyToHierarchy(rootView: UIView, window: UIWindow) {
        clearBackgroundIfNeeded(rootView)
        if let navBar = activeVC?.navigationController?.navigationBar,
           lastConfig.messagesCanvas.transparentizeHeader {
            makeNavBarTransparentIfNeeded(navBar)
        }
        if let navView = activeVC?.navigationController?.viewIfLoaded, navView !== rootView, navView !== window {
            clearBackgroundIfNeeded(navView)
            for sub in navView.subviews where sub !== rootView && !String(describing: type(of: sub)).hasPrefix("LK") {
                let f = sub.convert(sub.bounds, to: window)
                if f.minY <= 96 && f.height <= 168 && f.width >= window.bounds.width * 0.78 && !containsScrollView(sub, depth: 0) {
                    if clearBackgroundIfNeeded(sub) {
                        clearedChrome.add(sub)
                    }
                    clearTopChromeSublayers(in: sub, depth: 0)
                }
            }
        }
        if let parent = rootView.superview, parent !== window, parent !== activeVC?.navigationController?.viewIfLoaded {
            for sub in parent.subviews where sub !== rootView && !String(describing: type(of: sub)).hasPrefix("LK") {
                let f = sub.convert(sub.bounds, to: window)
                if f.minY <= 96 && f.height <= 168 && f.width >= window.bounds.width * 0.78 && !containsScrollView(sub, depth: 0) {
                    if clearBackgroundIfNeeded(sub) {
                        clearedChrome.add(sub)
                    }
                    clearTopChromeSublayers(in: sub, depth: 0)
                }
            }
        }

        var primaryList: UIScrollView?
        var primaryArea: CGFloat = 0
        var detectedProbe = "none"

        func scan(_ view: UIView, depth: Int) {
            guard depth < 16, !view.isHidden, view.alpha > 0.05 else { return }
            if String(describing: type(of: view)).hasPrefix("LK") { return }

            if let tv = view as? UITableView {
                trackedLists.add(tv)
                clearTableChrome(tv, window: window)
                let area = tv.bounds.width * tv.bounds.height
                if area > primaryArea && tv.bounds.height >= 240 {
                    primaryArea = area
                    primaryList = tv
                }
                return
            }

            if let cv = view as? UICollectionView, !cv.isPagingEnabled {
                let area = cv.bounds.width * cv.bounds.height
                // Horizontal stories strip (`限时日常`): clear opaque white background & adapt caption labels.
                if cv.bounds.height >= 64 && cv.bounds.height < 240 && cv.bounds.width >= window.bounds.width * 0.72 {
                    clearStoriesStripCollectionView(cv)
                    return
                }
                if cv.bounds.height >= 240 && cv.bounds.width >= window.bounds.width * 0.72 {
                    trackedLists.add(cv)
                    clearBackgroundIfNeeded(cv)
                    if let bgView = cv.backgroundView {
                        clearBackgroundIfNeeded(bgView)
                    }
                    clearScrollWrapperSubviews(in: cv, window: window)
                    styleVisibleCollectionCells(in: cv, window: window)
                    if area > primaryArea {
                        primaryArea = area
                        primaryList = cv
                    }
                    return
                }
            }

            let frameInWin = view.convert(view.bounds, to: window)
            if detectedProbe == "none",
               frameInWin.minY <= 120,
               frameInWin.width >= window.bounds.width * 0.78,
               frameInWin.height >= 44 {
                if let bg = view.backgroundColor?.resolvedColor(with: view.traitCollection),
                   bg.cgColor.alpha >= 0.85,
                   bg != .clear {
                    detectedProbe = "\(String(describing: type(of: view))):\(Int(frameInWin.height))"
                } else if let lbg = view.layer.backgroundColor, lbg.alpha >= 0.85 {
                    detectedProbe = "L(\(String(describing: type(of: view)))):\(Int(frameInWin.height))"
                } else if view is UIVisualEffectView {
                    detectedProbe = "FX(\(String(describing: type(of: view)))):\(Int(frameInWin.height))"
                }
            }
            if let navBar = view as? UINavigationBar, lastConfig.messagesCanvas.transparentizeHeader {
                makeNavBarTransparentIfNeeded(navBar)
            }
            if lastConfig.messagesCanvas.transparentizeHeader,
               LKMessagesCellFilter.isClearableTopChrome(
                   frameInWindow: frameInWin,
                   windowBounds: window.bounds,
                   hasScrollContent: containsScrollView(view, depth: 0),
                   isWindow: view === window
               ) {
                if clearBackgroundIfNeeded(view) {
                    clearedChrome.add(view)
                }
                clearTopChromeSublayers(in: view, depth: 0)
            } else if LKMessagesCellFilter.isClearableBottomChrome(
                frameInWindow: frameInWin,
                windowBounds: window.bounds,
                hasScrollContent: containsScrollView(view, depth: 0),
                isWindow: view === window
            ) {
                if clearBackgroundIfNeeded(view) {
                    clearedChrome.add(view)
                }
            } else if !(view is UILabel) && !(view is UIImageView) && !(view is UIControl) {
                if frameInWin.width >= window.bounds.width * 0.78 && frameInWin.height >= 48 {
                    clearBackgroundIfNeeded(view)
                }
            }

            for sub in view.subviews {
                scan(sub, depth: depth + 1)
            }
        }

        scan(rootView, depth: 0)
        topOpaqueProbe = detectedProbe

        if let primaryList {
            attachScrollObserverIfNeeded(to: primaryList)
        }
    }

    private func clearStoriesStripCollectionView(_ cv: UICollectionView) {
        clearBackgroundIfNeeded(cv)
        if let bgView = cv.backgroundView {
            clearBackgroundIfNeeded(bgView)
        }
        if let superV = cv.superview, superV.bounds.height < 240 {
            clearBackgroundIfNeeded(superV)
            if let grandV = superV.superview, grandV.bounds.height < 240 {
                clearBackgroundIfNeeded(grandV)
            }
        }
        for cell in cv.visibleCells {
            clearBackgroundIfNeeded(cell)
            clearBackgroundIfNeeded(cell.contentView)
            clearHeaderSubtree(cell.contentView, depth: 0)
        }
    }

    private func clearTableChrome(_ tableView: UITableView, window: UIWindow) {
        if savedTableStates.object(forKey: tableView) == nil {
            savedTableStates.setObject(
                SavedTableBox(SavedTableState(
                    separatorStyle: tableView.separatorStyle,
                    separatorColor: tableView.separatorColor,
                    backgroundView: tableView.backgroundView
                )),
                forKey: tableView
            )
        }
        clearBackgroundIfNeeded(tableView)
        if let bgView = tableView.backgroundView {
            clearBackgroundIfNeeded(bgView)
        }
        clearScrollWrapperSubviews(in: tableView, window: window)
        if lastConfig.messagesCanvas.clearSeparators {
            if tableView.separatorStyle != .none {
                tableView.separatorStyle = .none
            }
            if tableView.separatorColor != .clear {
                tableView.separatorColor = .clear
            }
        } else if let saved = savedTableStates.object(forKey: tableView)?.value {
            tableView.separatorStyle = saved.separatorStyle
            tableView.separatorColor = saved.separatorColor
        }
        if let header = tableView.tableHeaderView {
            clearStoriesAndSubCollections(in: header, depth: 0)
            clearHeaderSubtree(header, depth: 0)
        }
        if let footer = tableView.tableFooterView {
            clearHeaderSubtree(footer, depth: 0)
        }
        styleVisibleTableCells(in: tableView, window: window)
    }

    private func clearStoriesAndSubCollections(in view: UIView, depth: Int) {
        guard depth < 6 else { return }
        if let cv = view as? UICollectionView {
            clearStoriesStripCollectionView(cv)
            return
        }
        clearBackgroundIfNeeded(view)
        for sub in view.subviews where !String(describing: type(of: sub)).hasPrefix("LK") {
            clearStoriesAndSubCollections(in: sub, depth: depth + 1)
        }
    }

    // MARK: - 4-Block Unified Liquid Glass Slabs

    private func styleVisibleTableCells(in tableView: UITableView, window: UIWindow) {
        var rowFrames: [LKMessagesRowFrame] = []

        for cell in tableView.visibleCells {
            guard LKMessagesCellFilter.isStyleableRow(
                frameWidth: cell.bounds.width,
                windowWidth: window.bounds.width,
                frameHeight: cell.bounds.height
            ) else {
                continue
            }
            clearCellBackgroundHierarchy(cell: cell, contentView: cell.contentView)
            styledCells.add(cell)

            if activeMode == .fullGroupedCards && lastConfig.messagesCanvas.groupedCardsEnabled {
                let texts = collectCellTexts(from: cell)
                let ip = tableView.indexPath(for: cell)
                let sectionIdx = ip?.section ?? 0
                let headerTitle: String? = ip.flatMap {
                    tableView.dataSource?.tableView?(tableView, titleForHeaderInSection: $0.section) ?? nil
                }
                let category = LKMessagesGroupClassifier.classify(
                    texts: texts,
                    sectionHeaderText: headerTitle,
                    sectionIndex: sectionIdx
                )
                let frameInTable = cell.convert(cell.bounds, to: tableView)
                rowFrames.append(LKMessagesRowFrame(
                    minY: frameInTable.minY,
                    maxY: frameInTable.maxY,
                    category: category
                ))
            }
        }

        renderGroupGlassCards(in: tableView, rowFrames: rowFrames)
    }

    private func styleVisibleCollectionCells(in collectionView: UICollectionView, window: UIWindow) {
        var rowFrames: [LKMessagesRowFrame] = []

        for cell in collectionView.visibleCells {
            // Also clean compact stories row inside a vertical collection view header/section.
            if cell.bounds.height >= 64 && cell.bounds.height <= 168 && cell.bounds.width >= window.bounds.width * 0.72 {
                clearStoriesAndSubCollections(in: cell.contentView, depth: 0)
            }
            guard LKMessagesCellFilter.isStyleableRow(
                frameWidth: cell.bounds.width,
                windowWidth: window.bounds.width,
                frameHeight: cell.bounds.height
            ) else {
                continue
            }
            clearCellBackgroundHierarchy(cell: cell, contentView: cell.contentView)
            styledCells.add(cell)

            if activeMode == .fullGroupedCards && lastConfig.messagesCanvas.groupedCardsEnabled {
                let texts = collectCellTexts(from: cell)
                // Skip horizontal stories wrapper cell so it doesn't get wrapped in a glass slab.
                if texts.contains(where: { $0.contains("限时日常") }) {
                    continue
                }
                let ip = collectionView.indexPath(for: cell)
                let sectionIdx = ip?.section ?? 0
                let category = LKMessagesGroupClassifier.classify(
                    texts: texts,
                    sectionHeaderText: nil,
                    sectionIndex: sectionIdx
                )
                let frameInList = cell.convert(cell.bounds, to: collectionView)
                rowFrames.append(LKMessagesRowFrame(
                    minY: frameInList.minY,
                    maxY: frameInList.maxY,
                    category: category
                ))
            }
        }

        renderGroupGlassCards(in: collectionView, rowFrames: rowFrames)
    }

    private func renderGroupGlassCards(in scrollView: UIScrollView, rowFrames: [LKMessagesRowFrame]) {
        guard activeMode == .fullGroupedCards && lastConfig.messagesCanvas.groupedCardsEnabled else {
            for card in groupCardPool {
                card.removeFromSuperview()
            }
            groupCardHostScrollView = nil
            visibleGroupCardCount = 0
            return
        }
        // Ignore transient empty layout frames so UIGlassEffect backdrop cache never drops/white-flashes.
        guard !rowFrames.isEmpty else {
            return
        }

        let spans = LKMessagesGroupSpanPlanner.plan(rows: rowFrames, maxBlocks: 4, blockGap: 10)
        ensureGroupCardPool(count: spans.count, mountedIn: scrollView)

        let inset = CGFloat(lastStyle.horizontalInset)
        let cardWidth = max(0, scrollView.bounds.width - inset * 2)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for idx in 0..<groupCardPool.count {
            let card = groupCardPool[idx]
            if idx < spans.count {
                let span = spans[idx]
                if card.alpha < 1 {
                    card.alpha = 1
                }
                if card.isHidden {
                    card.isHidden = false
                }
                let targetFrame = CGRect(
                    x: inset,
                    y: span.minY,
                    width: cardWidth,
                    height: max(24, span.maxY - span.minY)
                )
                if abs(card.frame.origin.x - targetFrame.origin.x) > 0.5
                    || abs(card.frame.origin.y - targetFrame.origin.y) > 0.5
                    || abs(card.frame.size.width - targetFrame.size.width) > 0.5
                    || abs(card.frame.size.height - targetFrame.size.height) > 0.5 {
                    card.frame = targetFrame
                }
                let localSeps = span.separatorYs.map { $0 - span.minY }
                card.apply(
                    style: lastStyle,
                    localSeparatorYs: localSeps,
                    showSeparators: lastConfig.messagesCanvas.clearSeparators
                )
            } else if card.alpha > 0 {
                // Fade to alpha=0 instead of isHidden=true to keep UIGlassEffect optical cache warm (0 white flash).
                card.alpha = 0
            }
        }
        CATransaction.commit()
        visibleGroupCardCount = spans.count
    }

    private func ensureGroupCardPool(count: Int, mountedIn scrollView: UIScrollView) {
        let needed = min(4, max(0, count))
        while groupCardPool.count < needed {
            let card = LKMessagesGroupGlassCardView()
            card.alpha = 0
            groupCardPool.append(card)
        }
        if groupCardHostScrollView !== scrollView {
            for card in groupCardPool {
                card.removeFromSuperview()
                scrollView.insertSubview(card, at: 0)
            }
            groupCardHostScrollView = scrollView
        } else {
            for card in groupCardPool where card.superview !== scrollView {
                scrollView.insertSubview(card, at: 0)
            }
        }
    }

    private func collectCellTexts(from cell: UIView) -> [String] {
        var collected: [String] = []
        if let acc = cell.accessibilityLabel, !acc.isEmpty {
            collected.append(acc)
        }
        func walk(_ view: UIView, depth: Int) {
            guard depth < 6, collected.count < 8 else { return }
            if String(describing: type(of: view)).hasPrefix("LK") { return }
            if let label = view as? UILabel {
                if let text = label.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                    collected.append(text)
                } else if let attr = label.attributedText?.string.trimmingCharacters(in: .whitespacesAndNewlines), !attr.isEmpty {
                    collected.append(attr)
                }
                return
            }
            if let acc = view.accessibilityLabel, !acc.isEmpty, acc.count <= 40 {
                collected.append(acc)
            }
            for sub in view.subviews {
                walk(sub, depth: depth + 1)
            }
        }
        walk(cell, depth: 0)
        return collected
    }

    // MARK: - Background Clearing & Lossless Adaptive Ink

    private func clearCellBackgroundHierarchy(cell: UIView, contentView: UIView) {
        clearBackgroundIfNeeded(cell)
        clearBackgroundIfNeeded(contentView)
        if let tvCell = cell as? UITableViewCell, let bgView = tvCell.backgroundView {
            clearBackgroundIfNeeded(bgView)
        } else if let cvCell = cell as? UICollectionViewCell, let bgView = cvCell.backgroundView {
            clearBackgroundIfNeeded(bgView)
        }

        func walk(_ container: UIView, depth: Int) {
            guard depth < 8 else { return }
            for sub in container.subviews {
                if String(describing: type(of: sub)).hasPrefix("LK") { continue }
                if let label = sub as? UILabel {
                    applyAdaptiveInkIfNeeded(to: label)
                    continue
                }
                let frameInCell = sub.convert(sub.bounds, to: cell)
                let clearable = LKMessagesCellFilter.isClearableRowSubcontainer(
                    frameInCell: frameInCell,
                    cellBounds: cell.bounds,
                    cornerRadius: sub.layer.cornerRadius,
                    isImageView: sub is UIImageView,
                    isControlOrButton: sub is UIControl,
                    isLabel: false,
                    isScrollView: sub is UIScrollView,
                    isTextInput: (sub is UITextField || sub is UITextView)
                )
                if clearable {
                    clearBackgroundIfNeeded(sub)
                }
                if !(sub is UIImageView) && !(sub is UIControl) && !(sub is UIScrollView) {
                    walk(sub, depth: depth + 1)
                }
            }
        }
        walk(contentView, depth: 0)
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
        // Disable implicit CoreAnimation fade so reused white cells snap straight to clear (0 white flash).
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

    private func clearScrollWrapperSubviews(in scrollView: UIScrollView, window: UIWindow) {
        for sub in scrollView.subviews {
            if sub is UITableViewCell || sub is UICollectionViewCell { continue }
            if sub is UIControl || sub is UIImageView || sub is UILabel { continue }
            if String(describing: type(of: sub)).hasPrefix("LK") { continue }
            if sub.bounds.width >= window.bounds.width * 0.78 && sub.bounds.height >= 40 {
                clearBackgroundIfNeeded(sub)
            }
        }
    }

    private func clearTopChromeSublayers(in chrome: UIView, depth: Int) {
        guard depth < 5 else { return }
        hideTopBackdropSublayersIfNeeded(in: chrome.layer)
        for sub in chrome.subviews {
            if String(describing: type(of: sub)).hasPrefix("LK") { continue }
            if let blur = sub as? UIVisualEffectView {
                if blur.alpha > 0.01 {
                    saveViewStateIfNeeded(blur)
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    blur.alpha = 0
                    CATransaction.commit()
                }
                continue
            }
            if let img = sub as? UIImageView,
               img.bounds.width >= chrome.bounds.width * 0.72 && img.bounds.height >= chrome.bounds.height * 0.55 {
                if img.alpha > 0.01 {
                    saveViewStateIfNeeded(img)
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    img.alpha = 0
                    CATransaction.commit()
                }
                continue
            }
            if let label = sub as? UILabel {
                applyAdaptiveInkIfNeeded(to: label)
                continue
            }
            if !(sub is UIControl) && !(sub is UIImageView) {
                clearBackgroundIfNeeded(sub)
                clearTopChromeSublayers(in: sub, depth: depth + 1)
            }
        }
    }

    private func hideTopBackdropSublayersIfNeeded(in layer: CALayer) {
        guard let sublayers = layer.sublayers else { return }
        for sub in sublayers {
            guard !sub.isHidden, sub.opacity > 0.02 else { continue }
            let isGradient = sub is CAGradientLayer
            let isSolidColorLeaf = (type(of: sub) == CALayer.self)
                && sub.contents == nil
                && (sub.sublayers?.isEmpty ?? true)
                && (sub.backgroundColor?.alpha ?? 0) > 0.08
            guard isGradient || isSolidColorLeaf else { continue }
            guard sub.bounds.width >= layer.bounds.width * 0.72,
                  sub.bounds.height >= 36 else { continue }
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
        }
    }

    private func clearHeaderSubtree(_ root: UIView, depth: Int) {
        guard depth < 7, !root.isHidden, root.alpha > 0.05 else { return }
        if String(describing: type(of: root)).hasPrefix("LK") { return }
        if let label = root as? UILabel {
            applyAdaptiveInkIfNeeded(to: label)
            return
        }
        if root is UIImageView || root is UIControl {
            return
        }
        clearBackgroundIfNeeded(root)
        for sub in root.subviews {
            clearHeaderSubtree(sub, depth: depth + 1)
        }
    }

    private func applyAdaptiveInkIfNeeded(to label: UILabel) {
        guard lastHasWallpaper else { return }
        if hasVividPillAncestor(label) { return }

        let currentAttr = label.attributedText
        let currentColor = label.textColor

        let box: SavedLabelBox
        if let existing = savedLabelAppearances.object(forKey: label) {
            if let lastAttr = existing.value.lastAppliedAttributedText,
               let currentAttr,
               currentAttr !== lastAttr && currentAttr.string != lastAttr.string {
                existing.value = SavedLabelAppearance(
                    originalColor: currentColor,
                    originalAttributedText: currentAttr,
                    lastAppliedColor: nil,
                    lastAppliedAttributedText: nil
                )
            } else if let lastColor = existing.value.lastAppliedColor,
                      let currentColor,
                      !colorsRoughlyEqual(currentColor, lastColor),
                      currentAttr == nil {
                existing.value = SavedLabelAppearance(
                    originalColor: currentColor,
                    originalAttributedText: nil,
                    lastAppliedColor: nil,
                    lastAppliedAttributedText: nil
                )
            }
            box = existing
        } else {
            box = SavedLabelBox(SavedLabelAppearance(
                originalColor: currentColor,
                originalAttributedText: currentAttr,
                lastAppliedColor: nil,
                lastAppliedAttributedText: nil
            ))
            savedLabelAppearances.setObject(box, forKey: label)
            recoloredLabels.add(label)
        }

        // Handle NSAttributedString neutral dark spans without touching orange/red/green badges.
        if let origAttr = box.value.originalAttributedText, origAttr.length > 0 {
            if lastStyle.useDarkInkSurface {
                let mutable = NSMutableAttributedString(attributedString: origAttr)
                var changed = false
                let fullRange = NSRange(location: 0, length: mutable.length)
                mutable.enumerateAttribute(.foregroundColor, in: fullRange, options: []) { value, range, _ in
                    guard let color = value as? UIColor else { return }
                    if let target = adaptedColor(from: color, traits: label.traitCollection, forDarkGlass: true) {
                        mutable.addAttribute(.foregroundColor, value: target, range: range)
                        changed = true
                    }
                }
                if changed {
                    if let cur = label.attributedText, cur.isEqual(to: mutable) {
                        box.value.lastAppliedAttributedText = mutable
                    } else {
                        label.attributedText = mutable
                        box.value.lastAppliedAttributedText = mutable
                    }
                    return
                }
            } else if box.value.lastAppliedAttributedText != nil {
                label.attributedText = origAttr
                box.value.lastAppliedAttributedText = nil
            }
        }

        guard let original = box.value.originalColor else { return }
        if let next = adaptedColor(from: original, traits: label.traitCollection, forDarkGlass: lastStyle.useDarkInkSurface) {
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

    private func adaptedColor(from original: UIColor, traits: UITraitCollection, forDarkGlass: Bool) -> UIColor? {
        let resolved = original.resolvedColor(with: traits)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0, w: CGFloat = 0
        let lum: Double
        if resolved.getRed(&r, green: &g, blue: &b, alpha: &a) {
            let spread = max(r, max(g, b)) - min(r, min(g, b))
            if spread >= 0.28 { return nil }
            lum = WCAGContrastChecker.relativeLuminance(r: Double(r), g: Double(g), b: Double(b))
        } else if resolved.getWhite(&w, alpha: &a) {
            lum = WCAGContrastChecker.relativeLuminance(r: Double(w), g: Double(w), b: Double(w))
        } else {
            return nil
        }
        if forDarkGlass && lum < 0.45 {
            return UIColor(white: 1.0, alpha: lum < 0.14 ? 0.96 : 0.76)
        }
        if !forDarkGlass && lum > 0.65 {
            return UIColor(white: 0.08, alpha: lum > 0.85 ? 0.94 : 0.70)
        }
        return nil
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

    private func makeNavBarTransparentIfNeeded(_ navBar: UINavigationBar) {
        if savedNavBarStates.object(forKey: navBar) == nil {
            savedNavBarStates.setObject(
                SavedNavBarBox(SavedNavBarState(
                    isTranslucent: navBar.isTranslucent,
                    standardAppearance: navBar.standardAppearance,
                    scrollEdgeAppearance: navBar.scrollEdgeAppearance,
                    compactAppearance: navBar.compactAppearance
                )),
                forKey: navBar
            )
            trackedNavBars.add(navBar)
        }
        let clearAppearance = UINavigationBarAppearance()
        clearAppearance.configureWithTransparentBackground()
        clearAppearance.backgroundColor = .clear
        clearAppearance.shadowColor = .clear
        if lastStyle.useDarkInkSurface {
            clearAppearance.titleTextAttributes = [.foregroundColor: UIColor.white]
        }
        navBar.isTranslucent = true
        navBar.standardAppearance = clearAppearance
        navBar.scrollEdgeAppearance = clearAppearance
        navBar.compactAppearance = clearAppearance
        clearBackgroundIfNeeded(navBar)
        clearTopChromeSublayers(in: navBar, depth: 0)
    }

    private func containsScrollView(_ root: UIView, depth: Int) -> Bool {
        guard depth < 3 else { return false }
        if root is UIScrollView { return true }
        for sub in root.subviews {
            if containsScrollView(sub, depth: depth + 1) { return true }
        }
        return false
    }
}
#endif
