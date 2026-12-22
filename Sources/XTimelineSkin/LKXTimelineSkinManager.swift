#if canImport(UIKit)
import UIKit
import LuminaCore
import LKGlassKit

/// Non-intercepting gradient scrim (`LK`-prefixed so host scanners always skip it).
@MainActor
private final class LKXTimelineScrimView: UIView {
    private let gradientLayer = CAGradientLayer()
    private let isTopEdge: Bool
    private var heightConstraint: NSLayoutConstraint?

    init(isTopEdge: Bool) {
        self.isTopEdge = isTopEdge
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        gradientLayer.startPoint = CGPoint(x: 0.5, y: isTopEdge ? 0.0 : 1.0)
        gradientLayer.endPoint = CGPoint(x: 0.5, y: isTopEdge ? 1.0 : 0.0)
        gradientLayer.locations = [0.0, 0.55, 1.0]
        layer.addSublayer(gradientLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.frame = bounds
        CATransaction.commit()
    }

    func attach(to host: UIView, height: CGFloat) {
        if superview !== host {
            removeFromSuperview()
            translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(self)
            let h = heightAnchor.constraint(equalToConstant: height)
            heightConstraint = h
            var constraints: [NSLayoutConstraint] = [
                leadingAnchor.constraint(equalTo: host.leadingAnchor),
                trailingAnchor.constraint(equalTo: host.trailingAnchor),
                h,
            ]
            constraints.append(isTopEdge
                ? topAnchor.constraint(equalTo: host.topAnchor)
                : bottomAnchor.constraint(equalTo: host.bottomAnchor))
            NSLayoutConstraint.activate(constraints)
        } else if abs((heightConstraint?.constant ?? 0) - height) > 0.5 {
            heightConstraint?.constant = height
        }
    }

    func apply(alpha: Double, visible: Bool) {
        isHidden = !visible
        guard visible else { return }
        let strong = UIColor(white: 0.0, alpha: alpha).cgColor
        let mid = UIColor(white: 0.0, alpha: alpha * 0.42).cgColor
        let clear = UIColor(white: 0.0, alpha: 0.0).cgColor
        gradientLayer.colors = [strong, mid, clear]
    }
}

/// Non-intercepting trailing glass capsule backing the home feed engagement rail.
@MainActor
private final class LKXTimelineRailCapsuleView: UIView {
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

    func attach(to rail: UIView) {
        if superview !== rail {
            removeFromSuperview()
            translatesAutoresizingMaskIntoConstraints = false
            rail.insertSubview(self, at: 0)
            NSLayoutConstraint.activate([
                topAnchor.constraint(equalTo: rail.topAnchor, constant: -8),
                bottomAnchor.constraint(equalTo: rail.bottomAnchor, constant: 8),
                leadingAnchor.constraint(equalTo: rail.leadingAnchor, constant: -4),
                trailingAnchor.constraint(equalTo: rail.trailingAnchor, constant: 4),
            ])
        } else if rail.subviews.first !== self {
            rail.sendSubviewToBack(self)
        }
    }

    func apply(style: LKXTimelineSurfaceStyle) {
        let shouldShow = style.railStyle != .native && style.railFillAlpha > 0.005
        isHidden = !shouldShow
        guard shouldShow else { return }
        backgroundColor = UIColor(white: style.railFillWhite, alpha: style.railFillAlpha)
        layer.cornerRadius = max(22, min(bounds.width * 0.5, 34))
        layer.borderWidth = CGFloat(style.railBorderWidth)
        layer.borderColor = UIColor(white: style.railBorderWhite, alpha: style.railBorderAlpha).cgColor
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = max(22, min(bounds.width * 0.5, 34))
    }
}

/// Safe, zero-global-swizzle M6 X-Style Home Timeline Skin manager.
///
/// Design invariants:
/// - **Zero global `UIView`/`CALayer` swizzles** (`globalHooks=0`).
/// - **Strictly scoped to `.homeFeed`**; automatically detaches on live rooms, search, comments, and other tabs.
/// - **Never blocks, hides, or moves engagement buttons** (`赞`/`评论`/`收藏`/`转发`/`关注`).
/// - **100% lossless rollback** on toggle-off, leaving `.homeFeed`, or `masterEnabled = false`.
/// - Live-tracks `LKGlobalGlassThemeController` preview & commit notifications for 120Hz tuning.
@MainActor
public final class LKXTimelineSkinManager {
    public static let shared = LKXTimelineSkinManager()

    private struct SavedViewState {
        let backgroundColor: UIColor?
        let isOpaque: Bool
    }

    private final class SavedViewBox {
        let value: SavedViewState
        init(_ value: SavedViewState) { self.value = value }
    }

    public private(set) var isActive = false
    private weak var activeVC: UIViewController?
    private weak var activeWindow: UIWindow?
    private var reconcileTimer: Timer?

    private let topScrim = LKXTimelineScrimView(isTopEdge: true)
    private let bottomScrim = LKXTimelineScrimView(isTopEdge: false)
    private let railCapsule = LKXTimelineRailCapsuleView()

    private var lastConfig: LuminaConfig = .default
    private var lastStyle = LKXTimelineSurfaceStyle.resolve(
        settings: .default,
        globalTransparency: GlobalGlassMaterialSettings.default.transparency,
        brightStrategy: .smartInvert,
        isDark: true
    )
    private var lastIsDark = true
    private var protectedButtonsCount = 0

    private let savedViewStates = NSMapTable<UIView, SavedViewBox>.weakToStrongObjects()
    private let clearedSlabs = NSHashTable<UIView>.weakObjects()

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
        let hasRail = railCapsule.superview != nil && !railCapsule.isHidden ? 1 : 0
        let hasTop = topScrim.superview != nil && !topScrim.isHidden ? 1 : 0
        let hasBot = bottomScrim.superview != nil && !bottomScrim.isHidden ? 1 : 0
        return "x-skin=\(isActive ? "ON" : "OFF")(vc=\(vcName),rail=\(lastStyle.railStyle.rawValue)/\(hasRail),scrimTop=\(hasTop),scrimBot=\(hasBot),cleared=\(clearedSlabs.allObjects.count),protected=\(protectedButtonsCount))"
    }

    /// Synchronizes XTimelineSkin against current host state, scope, and appearance.
    public func sync(
        config: LuminaConfig,
        scope: SceneScope,
        targetViewController: UIViewController?,
        window: UIWindow?,
        appearance: ResolvedInterfaceStyle
    ) {
        let vcClass = targetViewController.map { NSStringFromClass(type(of: $0)) } ?? ""
        let excluded = LKXTimelineElementFilter.isExcludedClass(vcClass)
        let shouldRun = LKXTimelineSkinPolicy.shouldActivate(
            masterEnabled: config.masterEnabled,
            xHomeFeedEnabled: config.xHomeFeedEnabled,
            scope: scope,
            isExcludedClass: excluded
        )
        guard shouldRun, let vc = targetViewController, let rootView = vc.viewIfLoaded, let window else {
            if isActive {
                restoreAll()
            }
            return
        }

        if activeVC !== vc {
            restoreAll()
        }

        isActive = true
        activeVC = vc
        activeWindow = window
        lastConfig = config
        lastIsDark = (appearance == .dark)
        lastStyle = LKXTimelineSurfaceStyle.resolve(
            settings: config.xTimelineSkin,
            globalTransparency: LKGlobalGlassThemeController.shared.transparency,
            brightStrategy: config.mainPageBrightWallpaperStrategy,
            isDark: lastIsDark,
            reduceTransparency: UIAccessibility.isReduceTransparencyEnabled
        )

        applyToHierarchy(rootView: rootView, window: window)
        startReconcileTimerIfNeeded()
    }

    /// Losslessly restores every cleared bottom slab and removes all X-skin overlay views.
    public func restoreAll() {
        reconcileTimer?.invalidate()
        reconcileTimer = nil

        topScrim.removeFromSuperview()
        bottomScrim.removeFromSuperview()
        railCapsule.removeFromSuperview()

        for view in clearedSlabs.allObjects {
            if let saved = savedViewStates.object(forKey: view)?.value {
                view.backgroundColor = saved.backgroundColor
                view.isOpaque = saved.isOpaque
            }
        }
        savedViewStates.removeAllObjects()
        clearedSlabs.removeAllObjects()

        activeVC = nil
        activeWindow = nil
        protectedButtonsCount = 0
        isActive = false
    }

    // MARK: - Live Global Glass Slider Sync

    @objc private func handleGlassThemeChanged() {
        guard isActive else { return }
        lastStyle = LKXTimelineSurfaceStyle.resolve(
            settings: lastConfig.xTimelineSkin,
            globalTransparency: LKGlobalGlassThemeController.shared.transparency,
            brightStrategy: lastConfig.mainPageBrightWallpaperStrategy,
            isDark: lastIsDark,
            reduceTransparency: UIAccessibility.isReduceTransparencyEnabled
        )
        topScrim.apply(alpha: lastStyle.topScrimAlpha, visible: lastStyle.topScrimEnabled)
        bottomScrim.apply(alpha: lastStyle.bottomScrimAlpha, visible: lastStyle.bottomScrimEnabled)
        railCapsule.apply(style: lastStyle)
    }

    // MARK: - Lightweight Timer (Zero Global Swizzles)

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

    // MARK: - Scoped Hierarchy Traversal

    private func applyToHierarchy(rootView: UIView, window: UIWindow) {
        // 1. Top & bottom gradient scrims mounted directly on the home VC root view (never intercepts touches).
        let topHeight: CGFloat = max(96, window.safeAreaInsets.top + 68)
        topScrim.attach(to: rootView, height: topHeight)
        topScrim.apply(alpha: lastStyle.topScrimAlpha, visible: lastStyle.topScrimEnabled)

        let bottomHeight = CGFloat(lastStyle.bottomScrimHeight)
        bottomScrim.attach(to: rootView, height: bottomHeight)
        bottomScrim.apply(alpha: lastStyle.bottomScrimAlpha, visible: lastStyle.bottomScrimEnabled)

        // 2. Scan safely for optional trailing action rail & opaque bottom slabs.
        var railCandidate: UIView?
        var bestRailScore = 0
        var protectedCount = 0

        func scan(_ view: UIView, depth: Int) {
            guard depth < 11, !view.isHidden, view.alpha > 0.05 else { return }
            if String(describing: type(of: view)).hasPrefix("LK") { return }

            if let button = view as? UIButton,
               LKXTimelineElementFilter.isProtectedEngagementLabel(button.currentTitle ?? button.accessibilityLabel) {
                protectedCount += 1
                return
            }

            let frameInWin = view.convert(view.bounds, to: window)
            let hasScroll = containsScrollView(view, depth: 0)

            if lastConfig.xTimelineSkin.clearOpaqueBottomSlabs,
               LKXTimelineElementFilter.isClearableBottomSlab(
                   frameInWindow: frameInWin,
                   windowBounds: window.bounds,
                   hasScrollContent: hasScroll,
                   isWindow: view === window
               ),
               !(view is UIImageView), !(view is UILabel), !(view is UIControl) {
                clearBackgroundIfNeeded(view)
            }

            if lastStyle.railStyle != .native,
               !(view is UIControl), !(view is UIImageView), !(view is UILabel),
               LKXTimelineElementFilter.isRightActionRailCandidate(
                   frameInWindow: frameInWin,
                   windowBounds: window.bounds,
                   hasScrollContent: hasScroll
               ) {
                let controls = countInteractiveChildren(in: view, depth: 0)
                if controls >= 3 && controls > bestRailScore {
                    bestRailScore = controls
                    railCandidate = view
                }
            }

            for sub in view.subviews {
                scan(sub, depth: depth + 1)
            }
        }

        scan(rootView, depth: 0)
        protectedButtonsCount = protectedCount

        if let rail = railCandidate, lastStyle.railStyle != .native {
            railCapsule.attach(to: rail)
            railCapsule.apply(style: lastStyle)
        } else {
            railCapsule.removeFromSuperview()
        }
    }

    private func clearBackgroundIfNeeded(_ view: UIView) {
        guard let existing = view.backgroundColor, existing != .clear else { return }
        if savedViewStates.object(forKey: view) == nil {
            savedViewStates.setObject(
                SavedViewBox(SavedViewState(backgroundColor: existing, isOpaque: view.isOpaque)),
                forKey: view
            )
            clearedSlabs.add(view)
        }
        view.backgroundColor = .clear
        view.isOpaque = false
    }

    private func containsScrollView(_ root: UIView, depth: Int) -> Bool {
        guard depth < 3 else { return false }
        if root is UIScrollView { return true }
        for sub in root.subviews {
            if containsScrollView(sub, depth: depth + 1) { return true }
        }
        return false
    }

    private func countInteractiveChildren(in root: UIView, depth: Int) -> Int {
        guard depth < 3 else { return 0 }
        var total = 0
        for sub in root.subviews where !sub.isHidden && sub.alpha > 0.05 {
            if sub is UIControl {
                total += 1
            } else {
                total += countInteractiveChildren(in: sub, depth: depth + 1)
            }
        }
        return total
    }
}
#endif
