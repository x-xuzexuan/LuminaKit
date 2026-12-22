#if canImport(UIKit)
import UIKit
import LuminaCore
import LKGlassKit

/// Dedicated non-intercepting Liquid Glass card backdrop (`LK`-prefixed so host scanners ignore it)
/// mounted inside a message row behind `cell.contentView` using genuine iOS 26/27 `UIGlassEffect` (`LKGlassSurface`).
@MainActor
private final class LKMessagesCardBackdropView: UIView {
    private let glassSurface = LKGlassSurface(shape: .rounded(22), style: .clear)
    private let hairlineSeparator = UIView()
    private let edgeBorderLayer = CAShapeLayer()
    private var leadingConstraint: NSLayoutConstraint?
    private var trailingConstraint: NSLayoutConstraint?
    private var lastCornerPosition: LKMessagesCardCornerPosition = .single
    private var lastCornerRadius: CGFloat = 22
    private var lastBorderWidth: CGFloat = 0
    private var lastBorderColor: CGColor?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        layer.cornerCurve = .continuous
        clipsToBounds = true

        glassSurface.isUserInteractionEnabled = false
        glassSurface.translatesAutoresizingMaskIntoConstraints = false
        glassSurface.followsGlobalGlassMaterial = true
        addSubview(glassSurface)

        hairlineSeparator.isUserInteractionEnabled = false
        hairlineSeparator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hairlineSeparator)

        edgeBorderLayer.fillColor = UIColor.clear.cgColor
        edgeBorderLayer.lineJoin = .round
        edgeBorderLayer.lineCap = .round
        layer.addSublayer(edgeBorderLayer)

        NSLayoutConstraint.activate([
            glassSurface.topAnchor.constraint(equalTo: topAnchor),
            glassSurface.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassSurface.trailingAnchor.constraint(equalTo: trailingAnchor),
            glassSurface.bottomAnchor.constraint(equalTo: bottomAnchor),

            hairlineSeparator.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 72),
            hairlineSeparator.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            hairlineSeparator.bottomAnchor.constraint(equalTo: bottomAnchor),
            hairlineSeparator.heightAnchor.constraint(equalToConstant: 0.5),
        ])
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateOuterEdgeBorderPath()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func attach(to cell: UIView, horizontalInset: CGFloat) {
        if superview !== cell {
            removeFromSuperview()
            translatesAutoresizingMaskIntoConstraints = false
            cell.insertSubview(self, at: 0)
            let lead = leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: horizontalInset)
            let trail = trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -horizontalInset)
            leadingConstraint = lead
            trailingConstraint = trail
            NSLayoutConstraint.activate([
                topAnchor.constraint(equalTo: cell.topAnchor),
                bottomAnchor.constraint(equalTo: cell.bottomAnchor),
                lead,
                trail,
            ])
        } else {
            if cell.subviews.first !== self {
                cell.sendSubviewToBack(self)
            }
            if abs((leadingConstraint?.constant ?? 0) - horizontalInset) > 0.5 {
                leadingConstraint?.constant = horizontalInset
                trailingConstraint?.constant = -horizontalInset
            }
        }
    }

    func apply(style: LKMessagesSurfaceStyle, cornerPosition: LKMessagesCardCornerPosition, showSeparator: Bool) {
        backgroundColor = .clear
        layer.cornerRadius = CGFloat(style.cornerRadius)
        glassSurface.updateShapeOnly(.rounded(CGFloat(style.cornerRadius)))
        // Rich frosted glass surface over custom wallpaper (no extra *0.65 thinning).
        glassSurface.configure(
            tintColor: UIColor(white: style.fillWhite, alpha: style.fillAlpha),
            updateTint: true
        )
        switch cornerPosition {
        case .single:
            layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        case .top:
            layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        case .middle:
            layer.maskedCorners = []
        case .bottom:
            layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        }
        layer.borderWidth = 0
        layer.borderColor = nil
        lastCornerPosition = cornerPosition
        lastCornerRadius = CGFloat(style.cornerRadius)
        lastBorderWidth = CGFloat(style.borderWidth)
        lastBorderColor = UIColor(white: style.borderWhite, alpha: style.borderAlpha).cgColor
        updateOuterEdgeBorderPath()
        hairlineSeparator.backgroundColor = UIColor(white: style.separatorWhite, alpha: style.separatorAlpha)
        hairlineSeparator.isHidden = !showSeparator
    }

    private func updateOuterEdgeBorderPath() {
        guard lastBorderWidth > 0, let color = lastBorderColor, bounds.width > 1, bounds.height > 1 else {
            edgeBorderLayer.isHidden = true
            return
        }
        let inset = lastBorderWidth * 0.5
        let rect = bounds.insetBy(dx: inset, dy: inset)
        let r = min(lastCornerRadius, min(rect.width, rect.height) * 0.5)
        let path = UIBezierPath()
        switch lastCornerPosition {
        case .single:
            path.append(UIBezierPath(roundedRect: rect, cornerRadius: r))
        case .top:
            path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
            path.addArc(withCenter: CGPoint(x: rect.minX + r, y: rect.minY + r), radius: r, startAngle: .pi, endAngle: .pi * 1.5, clockwise: true)
            path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
            path.addArc(withCenter: CGPoint(x: rect.maxX - r, y: rect.minY + r), radius: r, startAngle: .pi * 1.5, endAngle: 0, clockwise: true)
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        case .middle:
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        case .bottom:
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - r))
            path.addArc(withCenter: CGPoint(x: rect.minX + r, y: rect.maxY - r), radius: r, startAngle: .pi, endAngle: .pi * 0.5, clockwise: false)
            path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.maxY))
            path.addArc(withCenter: CGPoint(x: rect.maxX - r, y: rect.maxY - r), radius: r, startAngle: .pi * 0.5, endAngle: 0, clockwise: false)
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        edgeBorderLayer.isHidden = false
        edgeBorderLayer.frame = bounds
        edgeBorderLayer.path = path.cgPath
        edgeBorderLayer.lineWidth = lastBorderWidth
        edgeBorderLayer.strokeColor = color
        CATransaction.commit()
    }
}

/// Safe, zero-global-swizzle M3 Messages Canvas manager.
///
/// Design invariants:
/// - **Zero global `UIView`/`CALayer` swizzles** (`globalHooks=0` preserved from M2.12).
/// - **100% lossless rollback** on toggle-off, leaving `.messages`, or `masterEnabled = false`.
/// - **Single-scroll KVO + lightweight 0.45s reconciliation timer** active ONLY on `.messages`.
/// - Live-tracks `LKGlobalGlassThemeController` preview & commit notifications for zero-stall 120Hz tuning.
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

    private struct SavedLabelColor {
        let originalColor: UIColor?
        var lastAppliedColor: UIColor?
    }

    private final class SavedLabelBox {
        var value: SavedLabelColor
        init(_ value: SavedLabelColor) { self.value = value }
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

    public private(set) var isActive = false
    private weak var activeVC: UIViewController?
    private weak var activeWindow: UIWindow?
    private weak var observedScrollView: UIScrollView?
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

    private let savedViewStates = NSMapTable<UIView, SavedViewBox>.weakToStrongObjects()
    private let savedLayerStates = NSMapTable<CALayer, SavedLayerBox>.weakToStrongObjects()
    private let modifiedLayers = NSHashTable<CALayer>.weakObjects()
    private let savedTableStates = NSMapTable<UITableView, SavedTableBox>.weakToStrongObjects()
    private let savedNavBarStates = NSMapTable<UINavigationBar, SavedNavBarBox>.weakToStrongObjects()
    private let trackedNavBars = NSHashTable<UINavigationBar>.weakObjects()
    private let savedLabelColors = NSMapTable<UILabel, SavedLabelBox>.weakToStrongObjects()
    private let recoloredLabels = NSHashTable<UILabel>.weakObjects()
    private let clearedViews = NSHashTable<UIView>.weakObjects()
    private let trackedLists = NSHashTable<UIScrollView>.weakObjects()
    private let styledCells = NSHashTable<UIView>.weakObjects()
    private let clearedChrome = NSHashTable<UIView>.weakObjects()
    private let cardBackdrops = NSMapTable<UIView, LKMessagesCardBackdropView>.weakToStrongObjects()
    private let allCardBackdrops = NSHashTable<LKMessagesCardBackdropView>.weakObjects()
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
        return "messages-canvas=\(isActive ? "ON" : "OFF")(vc=\(vcName),lists=\(trackedLists.allObjects.count),cells=\(styledCells.allObjects.count),cleared=\(clearedViews.allObjects.count),cards=\(allCardBackdrops.allObjects.count),hdr=\(clearedChrome.allObjects.count),blk=\(topOpaqueProbe))"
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
        let shouldRun = LKMessagesCanvasPolicy.shouldActivate(
            masterEnabled: config.masterEnabled,
            messagesCanvasEnabled: config.messagesCanvasEnabled,
            scope: scope
        )
        guard shouldRun, let vc = targetViewController, let rootView = vc.viewIfLoaded, let window else {
            if isActive {
                restoreAll()
            }
            return
        }

        if let activeVC, activeVC !== vc, activeVC.viewIfLoaded?.window == nil {
            restoreAll()
        }

        isActive = true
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

        applyToHierarchy(rootView: rootView, window: window)
        startReconcileTimerIfNeeded()
    }

    /// Losslessly restores every modified host view, table separator, and removes all card backdrops.
    public func restoreAll() {
        scrollObservation?.invalidate()
        scrollObservation = nil
        observedScrollView = nil
        reconcileTimer?.invalidate()
        reconcileTimer = nil

        for backdrop in allCardBackdrops.allObjects {
            backdrop.removeFromSuperview()
        }
        allCardBackdrops.removeAllObjects()
        cardBackdrops.removeAllObjects()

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
            if let saved = savedLabelColors.object(forKey: label)?.value {
                label.textColor = saved.originalColor
            }
        }
        savedLabelColors.removeAllObjects()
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
        refreshVisibleCardStylesOnly()
    }

    private func refreshVisibleCardStylesOnly() {
        guard let rootView = activeVC?.viewIfLoaded, let window = activeWindow else { return }
        for list in trackedLists.allObjects {
            if let tv = list as? UITableView {
                styleVisibleTableCells(in: tv, window: window)
            } else if let cv = list as? UICollectionView {
                styleVisibleCollectionCells(in: cv, window: window)
            }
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
        // Clear any opaque black header sibling sitting directly inside nav/container above `rootView`.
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
        if let header = tableView.tableHeaderView, lastConfig.messagesCanvas.transparentizeHeader {
            clearHeaderSubtree(header, depth: 0)
        }
        if let footer = tableView.tableFooterView {
            clearHeaderSubtree(footer, depth: 0)
        }
        styleVisibleTableCells(in: tableView, window: window)
    }

    private func styleVisibleTableCells(in tableView: UITableView, window: UIWindow) {
        let grouped = lastConfig.messagesCanvas.groupedCardsEnabled
        let inset = CGFloat(lastStyle.horizontalInset)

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

            if grouped {
                let ip = tableView.indexPath(for: cell)
                let count = ip.map { tableView.numberOfRows(inSection: $0.section) } ?? 1
                let row = ip?.row ?? 0
                let pos = LKMessagesCardCornerPosition.resolve(row: row, rowCountInSection: count)
                let showSep = (pos == .top || pos == .middle) && lastConfig.messagesCanvas.clearSeparators
                let backdrop = ensureCardBackdrop(for: cell, horizontalInset: inset)
                backdrop.apply(style: lastStyle, cornerPosition: pos, showSeparator: showSep)
            } else {
                removeCardBackdrop(for: cell)
            }
        }
    }

    private func styleVisibleCollectionCells(in collectionView: UICollectionView, window: UIWindow) {
        let grouped = lastConfig.messagesCanvas.groupedCardsEnabled
        let inset = CGFloat(lastStyle.horizontalInset)

        for cell in collectionView.visibleCells {
            guard LKMessagesCellFilter.isStyleableRow(
                frameWidth: cell.bounds.width,
                windowWidth: window.bounds.width,
                frameHeight: cell.bounds.height
            ) else {
                continue
            }
            clearCellBackgroundHierarchy(cell: cell, contentView: cell.contentView)
            styledCells.add(cell)

            if grouped {
                let ip = collectionView.indexPath(for: cell)
                let count = ip.map { collectionView.numberOfItems(inSection: $0.section) } ?? 1
                let row = ip?.item ?? 0
                let pos = LKMessagesCardCornerPosition.resolve(row: row, rowCountInSection: count)
                let showSep = (pos == .top || pos == .middle) && lastConfig.messagesCanvas.clearSeparators
                let backdrop = ensureCardBackdrop(for: cell, horizontalInset: inset)
                backdrop.apply(style: lastStyle, cornerPosition: pos, showSeparator: showSep)
            } else {
                removeCardBackdrop(for: cell)
            }
        }
    }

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
                if sub is LKMessagesCardBackdropView { continue }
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

    private func ensureCardBackdrop(for cell: UIView, horizontalInset: CGFloat) -> LKMessagesCardBackdropView {
        if let existing = cardBackdrops.object(forKey: cell) {
            existing.attach(to: cell, horizontalInset: horizontalInset)
            return existing
        }
        let backdrop = LKMessagesCardBackdropView()
        backdrop.attach(to: cell, horizontalInset: horizontalInset)
        cardBackdrops.setObject(backdrop, forKey: cell)
        allCardBackdrops.add(backdrop)
        return backdrop
    }

    private func removeCardBackdrop(for cell: UIView) {
        guard let existing = cardBackdrops.object(forKey: cell) else { return }
        existing.removeFromSuperview()
        cardBackdrops.removeObject(forKey: cell)
        allCardBackdrops.remove(existing)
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
        view.backgroundColor = .clear
        view.layer.backgroundColor = nil
        view.isOpaque = false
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
                saveViewStateIfNeeded(blur)
                blur.alpha = 0
                continue
            }
            if let img = sub as? UIImageView,
               img.bounds.width >= chrome.bounds.width * 0.72 && img.bounds.height >= chrome.bounds.height * 0.55 {
                saveViewStateIfNeeded(img)
                img.alpha = 0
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
            sub.opacity = 0.0
            sub.isHidden = true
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
        // Refresh baseline if cell reuse or host theme update replaced textColor.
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
        // Never overwrite vivid badge/unread/streak labels (red, orange, green, blue) or labels inside colored pills.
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
            let targetAlpha: CGFloat = lum < 0.12 ? 0.96 : 0.74
            let next = UIColor(white: 1.0, alpha: targetAlpha)
            label.textColor = next
            box.value.lastAppliedColor = next
        } else if !lastStyle.useDarkInkSurface && lum > 0.65 {
            let next = UIColor(white: 0.08, alpha: lum > 0.85 ? 0.94 : 0.68)
            label.textColor = next
            box.value.lastAppliedColor = next
        } else if box.value.lastAppliedColor != nil {
            label.textColor = original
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
