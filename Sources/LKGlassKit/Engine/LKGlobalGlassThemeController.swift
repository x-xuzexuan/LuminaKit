import Foundation
import LuminaCore
#if canImport(UIKit)
import UIKit
#endif

/// Resolved optical parameters derived from the global Liquid Glass transparency setting (`0%...100%`).
/// Cross-platform pure Swift so unit tests verify the full curve on macOS & iOS.
public struct LKResolvedGlassOptics: Equatable, Sendable {
    public let transparency: Double
    public let tintDensity: Double
    public let useClearGlassStyle: Bool
    /// Tier 1 `UIGlassEffect.tintColor` alpha (`0.0` means `tintColor = nil` for pure crystal refraction).
    public let tier1TintAlpha: Double
    /// Tier 2 fallback overlay tint alpha when native `UIGlassEffect` is unavailable.
    public let tier2TintAlpha: Double
    /// Subtle background tint alpha applied to native `UIButton.Configuration` glass buttons.
    public let buttonTintAlpha: Double

    public init(
        transparency: Double,
        tintDensity: Double,
        useClearGlassStyle: Bool,
        tier1TintAlpha: Double,
        tier2TintAlpha: Double,
        buttonTintAlpha: Double
    ) {
        self.transparency = transparency
        self.tintDensity = tintDensity
        self.useClearGlassStyle = useClearGlassStyle
        self.tier1TintAlpha = tier1TintAlpha
        self.tier2TintAlpha = tier2TintAlpha
        self.buttonTintAlpha = buttonTintAlpha
    }
}

/// Maps the single global transparency value (`1.0` = 100% pure clear refraction, `0.0` = 0% clear / 100% tinted)
/// smoothly across iOS 27's native `.clear` and `.regular` Liquid Glass styles without muddy mid-zone washout.
public enum LKGlobalGlassMaterialCurve {
    /// Threshold of `tintDensity` where native substrate transitions from `.clear` -> `.regular`.
    public static let regularStyleThreshold: Double = 0.45

    public static func resolve(
        transparency: Double,
        isDark: Bool,
        reduceTransparency: Bool = false
    ) -> LKResolvedGlassOptics {
        let clampedTrans = min(max(transparency, 0.0), 1.0)
        let density = min(max(1.0 - clampedTrans, 0.0), 1.0)
        let useClear = density < regularStyleThreshold

        let tier1Alpha: Double
        let tier2Alpha: Double
        let buttonAlpha: Double

        if reduceTransparency {
            tier1Alpha = isDark ? 0.82 : 0.86
            tier2Alpha = isDark ? 0.84 : 0.88
            buttonAlpha = isDark ? 0.84 : 0.88
        } else if useClear {
            // Pure crystal zone (56%...100% transparency): keep `.clear` glass with zero or ultra-subtle tint.
            let subU = density / regularStyleThreshold // 0...1
            tier1Alpha = density <= 0.03 ? 0.0 : (isDark ? 0.16 : 0.14) * subU
            tier2Alpha = (isDark ? 0.10 : 0.12) + 0.18 * subU
            buttonAlpha = density <= 0.05 ? 0.0 : (isDark ? 0.14 : 0.12) * subU
        } else {
            // Rich tinted zone (0%...55% transparency): native `.regular` substrate + progressive contrast tint.
            let subU = (density - regularStyleThreshold) / (1.0 - regularStyleThreshold) // 0...1
            tier1Alpha = (isDark ? 0.06 : 0.05) + (isDark ? 0.52 : 0.50) * subU
            tier2Alpha = (isDark ? 0.30 : 0.32) + (isDark ? 0.44 : 0.42) * subU
            buttonAlpha = (isDark ? 0.05 : 0.04) + (isDark ? 0.40 : 0.38) * subU
        }

        return LKResolvedGlassOptics(
            transparency: clampedTrans,
            tintDensity: density,
            useClearGlassStyle: useClear,
            tier1TintAlpha: tier1Alpha,
            tier2TintAlpha: tier2Alpha,
            buttonTintAlpha: buttonAlpha
        )
    }

    /// Computes a legibility-safe opacity scale for chat bubbles and secondary pills:
    /// responds clearly to global transparency (`0%...100%`) while preserving WCAG body-text contrast (`>= 4.5:1`).
    public static func modulateChatOpacity(
        baseAlpha: Double,
        globalTransparency: Double,
        minimumFloor: Double,
        maximumCeiling: Double = 0.92,
        reduceTransparency: Bool = false
    ) -> Double {
        if reduceTransparency {
            return max(baseAlpha, 0.88)
        }
        let density = min(max(1.0 - globalTransparency, 0.0), 1.0)
        // Reference neutral point at default 90% transparency (density = 0.10) shifts smoothly down/up.
        let delta = (density - 0.10) * 0.34
        let modulated = baseAlpha + delta
        return min(max(modulated, minimumFloor), maximumCeiling)
    }
}

#if canImport(UIKit)
/// Single source of truth for global Liquid Glass transparency across every LuminaKit module.
///
/// Two-phase zero-stall update pipeline (locked 120Hz while dragging sliders):
/// - **Interactive Preview (`didPreviewChangeNotification`)**: emitted during continuous slider drags with
///   ZERO `UserDefaults` I/O and ZERO `UIGlassEffect` / `UIButton.Configuration` re-instantiation churn.
///   Surfaces update a single lightweight GPU tint layer (`~0.01ms`) and numeric readouts update immediately.
/// - **Commit (`didChangeNotification`)**: emitted once on finger-up or preset tap, persisting ONCE to
///   `UserDefaults` and upgrading all glass surfaces & buttons to native `UIGlassEffect.tintColor`.
@MainActor
public final class LKGlobalGlassThemeController {
    public static let shared = LKGlobalGlassThemeController()
    /// Fired on committed changes (finger release, preset tap, reset). Heavy native glass/button commits listen here.
    public static let didChangeNotification = Notification.Name("com.luminakit.globalGlassMaterialDidChange")
    /// Fired during active continuous slider drags for zero-stall GPU tint & numeric readout updates.
    public static let didPreviewChangeNotification = Notification.Name("com.luminakit.globalGlassMaterialDidPreviewChange")

    private static let persistenceKey = "com.luminakit.globalGlassTransparency"

    public private(set) var settings: GlobalGlassMaterialSettings
    public private(set) var isInteracting: Bool = false
    private var hasUncommittedChanges: Bool = false

    private init() {
        if UserDefaults.standard.object(forKey: Self.persistenceKey) != nil {
            let stored = UserDefaults.standard.double(forKey: Self.persistenceKey)
            self.settings = GlobalGlassMaterialSettings(transparency: stored).clamped()
        } else {
            self.settings = .default
        }
    }

    public var transparency: Double { settings.transparency }
    public var tintDensity: Double { settings.tintDensity }
    public var transparencyPercent: Int { settings.transparencyPercent }
    public var tintDensityPercent: Int { settings.tintDensityPercent }

    /// Updates global transparency (`0.0` = max tinted contrast ... `1.0` = pure crystal transparency).
    /// Pass `isInteracting: true` during continuous slider drags, followed by `commitInteractiveAdjustment()` on touch-up.
    @discardableResult
    public func setTransparency(_ value: Double, isInteracting: Bool = false) -> GlobalGlassMaterialSettings {
        let next = GlobalGlassMaterialSettings(transparency: value).clamped()
        let percentChanged = (next.transparencyPercent != settings.transparencyPercent)

        if isInteracting {
            self.isInteracting = true
            guard percentChanged else { return settings }
            settings = next
            hasUncommittedChanges = true
            NotificationCenter.default.post(name: Self.didPreviewChangeNotification, object: self)
            return next
        }

        let wasInteracting = self.isInteracting
        self.isInteracting = false
        guard percentChanged || wasInteracting || hasUncommittedChanges else {
            return settings
        }
        settings = next
        hasUncommittedChanges = false
        UserDefaults.standard.set(next.transparency, forKey: Self.persistenceKey)
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        return next
    }

    /// Convenience setter matching Apple's left-clear (`0.0`) -> right-tinted (`1.0`) slider direction.
    @discardableResult
    public func setTintDensity(_ density: Double, isInteracting: Bool = false) -> GlobalGlassMaterialSettings {
        setTransparency(1.0 - min(max(density, 0.0), 1.0), isInteracting: isInteracting)
    }

    /// Finishes an active slider drag: persists once and commits true native `UIGlassEffect` / button configs globally.
    public func commitInteractiveAdjustment() {
        guard isInteracting || hasUncommittedChanges else { return }
        isInteracting = false
        hasUncommittedChanges = false
        UserDefaults.standard.set(settings.transparency, forKey: Self.persistenceKey)
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }

    @discardableResult
    public func resetToDefault() -> GlobalGlassMaterialSettings {
        setTransparency(GlobalGlassMaterialSettings.default.transparency, isInteracting: false)
    }

    public func resolvedOptics(
        isDark: Bool,
        reduceTransparency: Bool = UIAccessibility.isReduceTransparencyEnabled
    ) -> LKResolvedGlassOptics {
        LKGlobalGlassMaterialCurve.resolve(
            transparency: settings.transparency,
            isDark: isDark,
            reduceTransparency: reduceTransparency
        )
    }

    public func resolvedAdaptiveTintColor(
        isDark: Bool,
        reduceTransparency: Bool = UIAccessibility.isReduceTransparencyEnabled
    ) -> UIColor? {
        let optics = resolvedOptics(isDark: isDark, reduceTransparency: reduceTransparency)
        guard optics.tier1TintAlpha > 0.004 else { return nil }
        return isDark
            ? UIColor(white: 0.10, alpha: optics.tier1TintAlpha)
            : UIColor(white: 0.98, alpha: optics.tier1TintAlpha)
    }
}
#endif
