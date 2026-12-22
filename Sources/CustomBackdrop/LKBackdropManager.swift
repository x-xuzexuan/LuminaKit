import Foundation
import LuminaCore
import LKGlassKit
#if canImport(UIKit)
import UIKit
#endif

/// Cross-platform pure decision result for CustomBackdrop rendering and adaptive contrast.
public struct LKResolvedBackdropDecision: Equatable, Sendable {
    public let shouldDisplayBackdrop: Bool
    public let blurStrength: Double
    public let dimmingStrength: Double
    public let effectiveZones: ZoneLuminanceSnapshot
    public let zonePolarity: ZonePolaritySnapshot

    public init(
        shouldDisplayBackdrop: Bool,
        blurStrength: Double,
        dimmingStrength: Double,
        effectiveZones: ZoneLuminanceSnapshot,
        zonePolarity: ZonePolaritySnapshot
    ) {
        self.shouldDisplayBackdrop = shouldDisplayBackdrop
        self.blurStrength = blurStrength
        self.dimmingStrength = dimmingStrength
        self.effectiveZones = effectiveZones
        self.zonePolarity = zonePolarity
    }
}

/// Pure-Swift policy engine deciding whether custom photo wallpaper renders for a given 6-Scope
/// and resolving per-zone text polarity with hysteresis (never flickers on scroll or video playback).
public enum LKBackdropPolicyResolver {
    public static func resolve(
        config: LuminaConfig,
        scope: SceneScope,
        appearance: ResolvedInterfaceStyle,
        hasWallpaper: Bool,
        rawZones: ZoneLuminanceSnapshot,
        currentPolarity: ZonePolaritySnapshot,
        isDynamicVideoPlaying: Bool = false,
        opaqueBottomSurfaceLuminance: Double? = nil,
        hysteresis: LuminanceHysteresisResolver = LuminanceHysteresisResolver()
    ) -> LKResolvedBackdropDecision {
        let shouldDisplay = config.masterEnabled
            && config.backdropMasterEnabled
            && hasWallpaper
            && config.backdrop.isEnabled(for: scope)

        let blur = config.backdrop.normalizedBlurStrength
        let dimming = config.backdrop.dimming(for: appearance)
        let factor = max(0.0, 1.0 - dimming)

        var effective = shouldDisplay
            ? ZoneLuminanceSnapshot(
                topChrome: rawZones.topChrome * factor,
                middleContent: rawZones.middleContent * factor,
                bottomDock: rawZones.bottomDock * factor
            )
            : (appearance == .dark ? .uniform(0.14) : .uniform(0.88))

        // When an un-skinned opaque host layer (e.g. native Messages cells in M2) physically covers
        // the bottom dock region, evaluate bottom dock contrast against the visible surface itself.
        if let opaqueBottom = opaqueBottomSurfaceLuminance {
            effective.bottomDock = min(max(opaqueBottom, 0.0), 1.0)
        }

        let polarity = hysteresis.resolveZones(
            snapshot: effective,
            current: currentPolarity,
            scope: scope,
            strategy: config.mainPageBrightWallpaperStrategy,
            appearanceStyle: appearance,
            isDynamicVideoPlaying: isDynamicVideoPlaying
        )

        return LKResolvedBackdropDecision(
            shouldDisplayBackdrop: shouldDisplay,
            blurStrength: blur,
            dimmingStrength: dimming,
            effectiveZones: effective,
            zonePolarity: polarity
        )
    }
}

#if canImport(UIKit)
/// Manages non-intercepting (`isUserInteractionEnabled = false`) 5-page custom photo wallpapers
/// across Home, Messages, Chat Room, Self Profile, and Others' Profile with 100% lossless rollback.
@MainActor
public final class LKBackdropManager {
    private let wallpaperStore: LKWallpaperStore
    private let backdropView = LKBackdropCanvasView()
    private weak var mountedHostView: UIView?

    /// Stores original background colors (UIView + CALayer) of host containers gently cleared for lossless rollback.
    private struct SavedColors {
        let viewBackground: UIColor?
        let layerBackground: CGColor?
        let isOpaque: Bool
    }
    private final class SavedColorsBox {
        let value: SavedColors
        init(_ value: SavedColors) { self.value = value }
    }
    private let savedBackgroundColors = NSMapTable<UIView, SavedColorsBox>.weakToStrongObjects()
    private var clearedContainerViews: [WeakViewBox] = []

    public private(set) var currentDecision: LKResolvedBackdropDecision = LKResolvedBackdropDecision(
        shouldDisplayBackdrop: false,
        blurStrength: 0,
        dimmingStrength: 0,
        effectiveZones: .uniform(0.14),
        zonePolarity: .uniform(.lightInkOnDarkGlass)
    )

    public var onDecisionUpdated: ((LKResolvedBackdropDecision) -> Void)?

    public init(wallpaperStore: LKWallpaperStore = .shared) {
        self.wallpaperStore = wallpaperStore
        backdropView.translatesAutoresizingMaskIntoConstraints = false
        backdropView.isUserInteractionEnabled = false
    }

    /// Evaluates policy for the active host VC & scope, mounting or cleanly rolling back the backdrop layer.
    @discardableResult
    public func sync(
        config: LuminaConfig,
        scope: SceneScope,
        targetViewController: UIViewController?,
        appearance: ResolvedInterfaceStyle,
        isDynamicVideoPlaying: Bool = false,
        opaqueBottomSurfaceLuminance: Double? = nil
    ) -> LKResolvedBackdropDecision {
        let rawZones = wallpaperStore.sampledZones ?? ZoneLuminanceSnapshot.uniform(0.20)
        let decision = LKBackdropPolicyResolver.resolve(
            config: config,
            scope: scope,
            appearance: appearance,
            hasWallpaper: wallpaperStore.hasWallpaper,
            rawZones: rawZones,
            currentPolarity: currentDecision.zonePolarity,
            isDynamicVideoPlaying: isDynamicVideoPlaying,
            opaqueBottomSurfaceLuminance: opaqueBottomSurfaceLuminance
        )
        currentDecision = decision

        guard decision.shouldDisplayBackdrop,
              let image = wallpaperStore.currentImage,
              let hostRootView = targetViewController?.viewIfLoaded else {
            // Do not flash-detach if we just saw a transient nil VC while still on a wallpapered scope.
            if targetViewController != nil || !config.masterEnabled || !config.backdropMasterEnabled || !wallpaperStore.hasWallpaper || !config.backdrop.isEnabled(for: scope) {
                detachAndRestore()
            }
            onDecisionUpdated?(decision)
            return decision
        }

        if mountedHostView !== hostRootView {
            // Avoid 1-frame white flash during container VC handoff inside the same tab.
            detachAndRestore()
            mountedHostView = hostRootView
            hostRootView.insertSubview(backdropView, at: 0)
            NSLayoutConstraint.activate([
                backdropView.topAnchor.constraint(equalTo: hostRootView.topAnchor),
                backdropView.leadingAnchor.constraint(equalTo: hostRootView.leadingAnchor),
                backdropView.trailingAnchor.constraint(equalTo: hostRootView.trailingAnchor),
                backdropView.bottomAnchor.constraint(equalTo: hostRootView.bottomAnchor),
            ])
        } else if hostRootView.subviews.first !== backdropView {
            hostRootView.sendSubviewToBack(backdropView)
        }
        // Clear opaque wrappers both inside `hostRootView` (depth < 5 to eliminate frame-0 white flash)
        // AND direct nav container up to window.
        makeTopLevelScrollContainersTransparent(in: hostRootView)
        if let navView = targetViewController?.navigationController?.viewIfLoaded,
           navView !== hostRootView {
            clearBackgroundSafely(navView)
        }

        backdropView.setCustomPhotoWallpaper(image, precomputedZones: rawZones)
        backdropView.updateAdjustments(
            blurStrength: decision.blurStrength,
            dimmingStrength: decision.dimmingStrength
        )
        onDecisionUpdated?(decision)
        return decision
    }

    /// Immediately removes the custom wallpaper layer and restores every modified host view background.
    public func detachAndRestore() {
        backdropView.removeFromSuperview()
        mountedHostView = nil
        for box in clearedContainerViews {
            guard let view = box.view else { continue }
            if let original = savedBackgroundColors.object(forKey: view)?.value {
                view.backgroundColor = original.viewBackground
                view.layer.backgroundColor = original.layerBackground
                view.isOpaque = original.isOpaque
            }
        }
        clearedContainerViews.removeAll()
        savedBackgroundColors.removeAllObjects()
    }

    /// Makes direct top-level structural wrappers and scroll containers reveal the fixed wallpaper
    /// underneath while preserving original colors for exact rollback. Never touches video/media player views.
    private func makeTopLevelScrollContainersTransparent(in root: UIView) {
        clearBackgroundSafely(root)
        func walk(_ container: UIView, depth: Int) {
            guard depth < 8 else { return }
            for sub in container.subviews {
                if sub === backdropView { continue }
                if String(describing: type(of: sub)).hasPrefix("LK") { continue }
                if sub is UIImageView || sub is UILabel || sub is UIControl { continue }
                let matchesWidth = sub.bounds.width >= max(1, root.bounds.width * 0.78)
                if sub is UITableView || sub is UICollectionView || (matchesWidth && sub.bounds.height >= root.bounds.height * 0.28) {
                    clearBackgroundSafely(sub)
                    walk(sub, depth: depth + 1)
                }
            }
        }
        walk(root, depth: 0)
    }

    private func clearBackgroundSafely(_ view: UIView) {
        let viewBg = view.backgroundColor
        let layerBg = view.layer.backgroundColor
        let hasOpaqueViewBg = (viewBg != nil && viewBg != .clear)
        let hasOpaqueLayerBg = (layerBg != nil && (layerBg?.alpha ?? 0) > 0.01)
        guard hasOpaqueViewBg || hasOpaqueLayerBg else { return }
        if savedBackgroundColors.object(forKey: view) == nil {
            savedBackgroundColors.setObject(
                SavedColorsBox(SavedColors(viewBackground: viewBg, layerBackground: layerBg, isOpaque: view.isOpaque)),
                forKey: view
            )
            clearedContainerViews.append(WeakViewBox(view: view))
        }
        view.backgroundColor = .clear
        view.layer.backgroundColor = nil
        view.isOpaque = false
    }
}

@MainActor
private final class WeakViewBox {
    weak var view: UIView?
    init(view: UIView) { self.view = view }
}
#endif
