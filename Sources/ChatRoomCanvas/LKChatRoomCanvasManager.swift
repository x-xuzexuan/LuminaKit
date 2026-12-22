#if canImport(UIKit)
import UIKit
import LuminaCore
import LKGlassKit

/// Safe, zero-global-swizzle M4 Private Chat Room canvas manager.
///
/// Strictly scoped to `.chatRoom`:
/// - **Zero global `UIView`/`CALayer` swizzles** (`globalHooks=0`).
/// - **100% lossless rollback** on leaving `.chatRoom`, toggle-off, or `masterEnabled = false`.
/// - Reveals custom wallpaper behind the conversation list & top header while keeping the composer,
///   send button, keyboard, avatars, media thumbnails, and individual message bubbles intact.
@MainActor
public final class LKChatRoomCanvasManager {
    public static let shared = LKChatRoomCanvasManager()

    private struct SavedViewState {
        let backgroundColor: UIColor?
        let isOpaque: Bool
    }

    private final class SavedViewBox {
        let value: SavedViewState
        init(_ value: SavedViewState) { self.value = value }
    }

    private struct SavedTableState {
        let separatorStyle: UITableViewCell.SeparatorStyle
        let backgroundView: UIView?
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

    private let savedViewStates = NSMapTable<UIView, SavedViewBox>.weakToStrongObjects()
    private let savedTableStates = NSMapTable<UITableView, SavedTableBox>.weakToStrongObjects()
    private let clearedViews = NSHashTable<UIView>.weakObjects()
    private let trackedLists = NSHashTable<UIScrollView>.weakObjects()
    private let clearedChrome = NSHashTable<UIView>.weakObjects()
    private let styledCells = NSHashTable<UIView>.weakObjects()

    private init() {}

    public var diagnosticSummary: String {
        let vcName = activeVC.map { String(describing: type(of: $0)) } ?? "none"
        return "chat-canvas=\(isActive ? "ON" : "OFF")(vc=\(vcName),lists=\(trackedLists.allObjects.count),cells=\(styledCells.allObjects.count),cleared=\(clearedViews.allObjects.count),hdr=\(clearedChrome.allObjects.count))"
    }

    public func sync(
        config: LuminaConfig,
        scope: SceneScope,
        targetViewController: UIViewController?,
        window: UIWindow?,
        hasWallpaper: Bool
    ) {
        let shouldRun = LKChatRoomCanvasPolicy.shouldActivate(
            masterEnabled: config.masterEnabled,
            chatRoomCanvasEnabled: config.chatRoomCanvasEnabled,
            scope: scope
        )
        guard shouldRun, hasWallpaper, let vc = targetViewController, let rootView = vc.viewIfLoaded, let window else {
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
        applyToHierarchy(rootView: rootView, window: window)
        startReconcileTimerIfNeeded()
    }

    public func restoreAll() {
        scrollObservation?.invalidate()
        scrollObservation = nil
        observedScrollView = nil
        reconcileTimer?.invalidate()
        reconcileTimer = nil

        for case let table as UITableView in trackedLists.allObjects {
            if let saved = savedTableStates.object(forKey: table)?.value {
                table.separatorStyle = saved.separatorStyle
                table.backgroundView = saved.backgroundView
            }
        }
        savedTableStates.removeAllObjects()

        for view in clearedViews.allObjects {
            if let saved = savedViewStates.object(forKey: view)?.value {
                view.backgroundColor = saved.backgroundColor
                view.isOpaque = saved.isOpaque
            }
        }

        savedViewStates.removeAllObjects()
        clearedViews.removeAllObjects()
        trackedLists.removeAllObjects()
        clearedChrome.removeAllObjects()
        styledCells.removeAllObjects()
        activeVC = nil
        activeWindow = nil
        isActive = false
    }

    // MARK: - Scoped Reconciliation (Zero Global Swizzles)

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
                guard let self, self.isActive else { return }
                if let tv = self.observedScrollView as? UITableView {
                    self.clearVisibleCellWrappers(in: tv.visibleCells)
                } else if let cv = self.observedScrollView as? UICollectionView {
                    self.clearVisibleCellWrappers(in: cv.visibleCells)
                }
            }
        }
    }

    private func applyToHierarchy(rootView: UIView, window: UIWindow) {
        clearBackgroundIfNeeded(rootView)

        var primaryList: UIScrollView?
        var primaryArea: CGFloat = 0

        func scan(_ view: UIView, depth: Int) {
            guard depth < 12, !view.isHidden, view.alpha > 0.05 else { return }
            if String(describing: type(of: view)).hasPrefix("LK") { return }

            if let tv = view as? UITableView {
                trackedLists.add(tv)
                if savedTableStates.object(forKey: tv) == nil {
                    savedTableStates.setObject(
                        SavedTableBox(SavedTableState(separatorStyle: tv.separatorStyle, backgroundView: tv.backgroundView)),
                        forKey: tv
                    )
                }
                clearBackgroundIfNeeded(tv)
                if let bg = tv.backgroundView { clearBackgroundIfNeeded(bg) }
                if tv.separatorStyle != .none { tv.separatorStyle = .none }
                clearVisibleCellWrappers(in: tv.visibleCells)
                let area = tv.bounds.width * tv.bounds.height
                if area > primaryArea && tv.bounds.height >= 240 {
                    primaryArea = area
                    primaryList = tv
                }
                return
            }

            if let cv = view as? UICollectionView, !cv.isPagingEnabled {
                if cv.bounds.height >= 240 && cv.bounds.width >= window.bounds.width * 0.72 {
                    trackedLists.add(cv)
                    clearBackgroundIfNeeded(cv)
                    clearVisibleCellWrappers(in: cv.visibleCells)
                    let area = cv.bounds.width * cv.bounds.height
                    if area > primaryArea {
                        primaryArea = area
                        primaryList = cv
                    }
                    return
                }
            }

            let frameInWin = view.convert(view.bounds, to: window)
            if LKChatRoomElementFilter.isClearableTopChrome(
                frameInWindow: frameInWin,
                windowBounds: window.bounds,
                hasScrollContent: contains(view, where: { $0 is UIScrollView }, maxDepth: 3),
                containsTextInput: contains(view, where: { $0 is UITextField || $0 is UITextView }, maxDepth: 3),
                isWindow: view === window
            ) {
                if clearBackgroundIfNeeded(view) {
                    clearedChrome.add(view)
                }
            } else if depth <= 3
                && !(view is UILabel)
                && !(view is UIImageView)
                && !(view is UIControl)
                && !contains(view, where: { $0 is UITextField || $0 is UITextView }, maxDepth: 1) {
                if frameInWin.width >= window.bounds.width * 0.85 && frameInWin.height >= window.bounds.height * 0.55 {
                    clearBackgroundIfNeeded(view)
                }
            }

            for sub in view.subviews {
                scan(sub, depth: depth + 1)
            }
        }

        scan(rootView, depth: 0)
        if let primaryList {
            attachScrollObserverIfNeeded(to: primaryList)
        }
    }

    private func clearVisibleCellWrappers(in cells: [UIView]) {
        for cell in cells {
            clearBackgroundIfNeeded(cell)
            if let tvCell = cell as? UITableViewCell {
                clearBackgroundIfNeeded(tvCell.contentView)
                if let bg = tvCell.backgroundView { clearBackgroundIfNeeded(bg) }
                walkCellWrappers(root: tvCell.contentView, cell: cell, depth: 0)
            } else if let cvCell = cell as? UICollectionViewCell {
                clearBackgroundIfNeeded(cvCell.contentView)
                if let bg = cvCell.backgroundView { clearBackgroundIfNeeded(bg) }
                walkCellWrappers(root: cvCell.contentView, cell: cell, depth: 0)
            }
            styledCells.add(cell)
        }
    }

    private func walkCellWrappers(root: UIView, cell: UIView, depth: Int) {
        guard depth < 2 else { return }
        for sub in root.subviews {
            if String(describing: type(of: sub)).hasPrefix("LK") { continue }
            let frameInCell = sub.convert(sub.bounds, to: cell)
            let clearable = LKChatRoomElementFilter.isClearableCellWrapper(
                frameInCell: frameInCell,
                cellBounds: cell.bounds,
                cornerRadius: sub.layer.cornerRadius,
                isImageView: sub is UIImageView,
                isControlOrButton: sub is UIControl,
                isLabel: sub is UILabel,
                isScrollView: sub is UIScrollView,
                isTextInput: (sub is UITextField || sub is UITextView)
            )
            if clearable {
                clearBackgroundIfNeeded(sub)
                walkCellWrappers(root: sub, cell: cell, depth: depth + 1)
            }
        }
    }

    @discardableResult
    private func clearBackgroundIfNeeded(_ view: UIView) -> Bool {
        guard let existing = view.backgroundColor, existing != .clear else {
            return false
        }
        if savedViewStates.object(forKey: view) == nil {
            savedViewStates.setObject(
                SavedViewBox(SavedViewState(backgroundColor: existing, isOpaque: view.isOpaque)),
                forKey: view
            )
            clearedViews.add(view)
        }
        view.backgroundColor = .clear
        view.isOpaque = false
        return true
    }

    private func contains(_ root: UIView, where predicate: (UIView) -> Bool, maxDepth: Int, depth: Int = 0) -> Bool {
        guard depth < maxDepth else { return false }
        if predicate(root) { return true }
        for sub in root.subviews {
            if contains(sub, where: predicate, maxDepth: maxDepth, depth: depth + 1) {
                return true
            }
        }
        return false
    }
}
#endif
