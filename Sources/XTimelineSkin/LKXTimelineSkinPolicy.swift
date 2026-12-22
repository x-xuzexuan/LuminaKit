import Foundation
import CoreGraphics
import LuminaCore
import LKGlassKit

/// Pure-Swift gating policy for M6 `XTimelineSkin`.
/// Strictly activates ONLY on non-excluded `.homeFeed` screens when both master and module switches are enabled.
public enum LKXTimelineSkinPolicy {
    public static func shouldActivate(
        masterEnabled: Bool,
        xHomeFeedEnabled: Bool,
        scope: SceneScope,
        isExcludedClass: Bool = false
    ) -> Bool {
        masterEnabled && xHomeFeedEnabled && scope == .homeFeed && !isExcludedClass
    }
}

/// Pure-Swift geometric & semantic filters ensuring M6 X-style feed chrome NEVER damages
/// live rooms, comment sheets, search previews, engagement buttons, avatars, or video playback layers.
public enum LKXTimelineElementFilter {
    public static let minRailWidth: CGFloat = 42
    public static let maxRailWidth: CGFloat = 96
    public static let minRailHeight: CGFloat = 160
    public static let maxRailHeight: CGFloat = 520
    public static let minRailMinXRatio: CGFloat = 0.72

    public static let maxBottomSlabHeight: CGFloat = 132
    public static let minSlabWidthRatio: CGFloat = 0.78

    private static let excludedClassTokens: [String] = [
        "liveroom",
        "livebroadcast",
        "liveaudience",
        "comment",
        "search",
        "mini",
        "floatwindow",
        "imagebrowser",
        "photobrowser",
        "puremode",
        "camera",
        "videorecord",
        "videoedit",
        "login",
        "pay",
        "checkout",
    ]

    private static let protectedEngagementTokens: [String] = [
        "赞",
        "点赞",
        "评论",
        "收藏",
        "转发",
        "分享",
        "关注",
        "已关注",
        "like",
        "comment",
        "bookmark",
        "favorite",
        "share",
        "follow",
    ]

    /// Returns `true` when the active controller class represents a live room, comment sheet,
    /// search surface, or other screen where X-style home chrome must immediately step aside.
    public static func isExcludedClass(_ className: String) -> Bool {
        let lowered = className.lowercased()
        return excludedClassTokens.contains { lowered.contains($0) }
    }

    /// Returns `true` for primary feed engagement actions that MUST remain clickable and intact.
    public static func isProtectedEngagementLabel(_ rawLabel: String?) -> Bool {
        guard let rawLabel else { return false }
        let normalized = rawLabel
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !normalized.isEmpty, normalized.count <= 16 else { return false }
        return protectedEngagementTokens.contains { normalized == $0 || normalized.contains($0) }
    }

    /// Identifies the trailing vertical action rail container (`赞 / 评论 / 收藏 / 分享`).
    public static func isRightActionRailCandidate(
        frameInWindow: CGRect,
        windowBounds: CGRect,
        hasScrollContent: Bool
    ) -> Bool {
        guard !hasScrollContent,
              windowBounds.width > 0, windowBounds.height > 0,
              frameInWindow.width >= minRailWidth, frameInWindow.width <= maxRailWidth,
              frameInWindow.height >= minRailHeight, frameInWindow.height <= maxRailHeight,
              frameInWindow.minX >= windowBounds.width * minRailMinXRatio,
              frameInWindow.maxX <= windowBounds.maxX + 4,
              frameInWindow.minY >= windowBounds.height * 0.20,
              frameInWindow.maxY <= windowBounds.height * 0.94 else {
            return false
        }
        return true
    }

    /// Identifies opaque bottom safe-area slabs masking expanded feed video beneath the floating dock.
    public static func isClearableBottomSlab(
        frameInWindow: CGRect,
        windowBounds: CGRect,
        hasScrollContent: Bool,
        isWindow: Bool
    ) -> Bool {
        guard !isWindow, !hasScrollContent,
              windowBounds.width > 0, windowBounds.height > 0,
              frameInWindow.height > 0, frameInWindow.height <= maxBottomSlabHeight,
              frameInWindow.width >= windowBounds.width * minSlabWidthRatio,
              frameInWindow.maxY >= windowBounds.maxY - 6 else {
            return false
        }
        return true
    }
}

/// Cross-platform resolved metrics for M6 `XTimelineSkin` scrims and trailing action-rail capsule.
public struct LKXTimelineSurfaceStyle: Equatable, Sendable {
    public let bottomScrimEnabled: Bool
    public let bottomScrimHeight: Double
    public let bottomScrimAlpha: Double

    public let topScrimEnabled: Bool
    public let topScrimAlpha: Double

    public let railStyle: XActionRailStyle
    public let railFillWhite: Double
    public let railFillAlpha: Double
    public let railBorderWhite: Double
    public let railBorderAlpha: Double
    public let railBorderWidth: Double

    public static func resolve(
        settings: XTimelineSkinSettings,
        globalTransparency: Double,
        brightStrategy: MainPageBrightWallpaperStrategy,
        isDark: Bool,
        reduceTransparency: Bool = false
    ) -> LKXTimelineSurfaceStyle {
        let clamped = settings.clamped()
        let optics = LKGlobalGlassMaterialCurve.resolve(
            transparency: globalTransparency,
            isDark: isDark,
            reduceTransparency: reduceTransparency
        )
        let density = optics.tintDensity

        // Boost scrim gently under `darkVeil` bright-wallpaper strategy for reliable white caption contrast.
        let veilBoost: Double = (brightStrategy == .darkVeil) ? 0.12 : 0.0
        let bottomAlpha = clamped.bottomScrimEnabled
            ? min(max(clamped.bottomScrimOpacity + veilBoost, 0.0), 0.72)
            : 0.0
        let topAlpha = clamped.topScrimEnabled
            ? min(max(clamped.topScrimOpacity + veilBoost * 0.5, 0.0), 0.56)
            : 0.0

        let railFillWhite: Double = 0.08
        let railFillAlpha: Double
        let railBorderWhite: Double = 1.0
        let railBorderAlpha: Double
        let railBorderWidth: Double

        switch clamped.actionRailStyle {
        case .native:
            railFillAlpha = 0.0
            railBorderAlpha = 0.0
            railBorderWidth = 0.0
        case .minimalGlassRail:
            if reduceTransparency {
                railFillAlpha = 0.62
            } else {
                railFillAlpha = min(max(0.14 + pow(density, 1.15) * 0.42, 0.12), 0.62)
            }
            railBorderAlpha = clamped.showHairlineRailBorder ? 0.16 : 0.0
            railBorderWidth = clamped.showHairlineRailBorder ? LKDesignTokens.hairlineBorderWidth : 0.0
        case .compactDarkScrim:
            railFillAlpha = reduceTransparency ? 0.68 : min(max(0.28 + density * 0.34, 0.24), 0.66)
            railBorderAlpha = clamped.showHairlineRailBorder ? 0.10 : 0.0
            railBorderWidth = clamped.showHairlineRailBorder ? LKDesignTokens.hairlineBorderWidth : 0.0
        }

        return LKXTimelineSurfaceStyle(
            bottomScrimEnabled: clamped.bottomScrimEnabled && bottomAlpha > 0.005,
            bottomScrimHeight: clamped.bottomScrimHeight,
            bottomScrimAlpha: bottomAlpha,
            topScrimEnabled: clamped.topScrimEnabled && topAlpha > 0.005,
            topScrimAlpha: topAlpha,
            railStyle: clamped.actionRailStyle,
            railFillWhite: railFillWhite,
            railFillAlpha: railFillAlpha,
            railBorderWhite: railBorderWhite,
            railBorderAlpha: railBorderAlpha,
            railBorderWidth: railBorderWidth
        )
    }
}
