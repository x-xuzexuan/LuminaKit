import Foundation
import CoreGraphics
import LuminaCore
import LKGlassKit

/// Operating mode for M5 `ProfileCanvas`, strictly isolating Self Profile from Others' Profile.
public enum LKProfileCanvasMode: String, Equatable, Sendable {
    /// Disabled or outside profile scopes — manager must remain completely detached.
    case inactive
    /// Root `.profileSelf`: full transparentization + optional Liquid Glass header card & tab strip styling.
    case selfFull
    /// Pushed/modal `.profileOther`: strictly wallpaper reveal + gentle adaptive translucent tinting only;
    /// NEVER wraps header into cards, NEVER touches action buttons (`关注`/`私信`) or media grids.
    case otherGlassOnly
}

/// Pure-Swift gating policy for M5 `ProfileCanvas`.
public enum LKProfileCanvasPolicy {
    public static func resolveMode(
        masterEnabled: Bool,
        profileCanvasEnabled: Bool,
        otherProfileGlassEnabled: Bool,
        scope: SceneScope,
        hasWallpaper: Bool = true
    ) -> LKProfileCanvasMode {
        guard masterEnabled, profileCanvasEnabled, hasWallpaper else {
            return .inactive
        }
        switch scope {
        case .profileSelf:
            return .selfFull
        case .profileOther:
            return otherProfileGlassEnabled ? .otherGlassOnly : .inactive
        case .homeFeed, .messages, .chatRoom, .other:
            return .inactive
        }
    }
}

/// Pure-Swift geometric & semantic filters ensuring M5 transparentization NEVER damages
/// profile avatars, action buttons (`关注`/`私信`/`编辑资料`), badges, or video/photo media grids.
public enum LKProfileElementFilter {
    public static let maxTopHeaderHeight: CGFloat = 136
    public static let maxTopHeaderMinY: CGFloat = 88
    public static let maxBottomBarHeight: CGFloat = 136
    public static let minChromeWidthRatio: CGFloat = 0.78
    public static let minTabStripHeight: CGFloat = 34
    public static let maxTabStripHeight: CGFloat = 64
    public static let minSelfHeaderCardHeight: CGFloat = 104
    public static let maxSelfHeaderCardHeight: CGFloat = 440

    private static let protectedButtonTokens: [String] = [
        "关注",
        "已关注",
        "互相关注",
        "回关",
        "私信",
        "发私信",
        "编辑资料",
        "编辑主页",
        "添加朋友",
        "follow",
        "following",
        "message",
        "edit profile",
    ]

    /// Returns `true` for primary profile action buttons that MUST remain visually untouched and clickable.
    public static func isProtectedActionLabel(_ rawLabel: String?) -> Bool {
        guard let rawLabel else { return false }
        let normalized = rawLabel
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !normalized.isEmpty, normalized.count <= 16 else { return false }
        return protectedButtonTokens.contains { normalized == $0 || normalized.contains($0) }
    }

    /// Identifies 2-column / 3-column video/photo grid cells inside profile work/favorite tabs
    /// so thumbnails, play-count overlays, and pin badges are NEVER cleared or dimmed.
    public static func isMediaGridCell(
        frameWidth: CGFloat,
        frameHeight: CGFloat,
        windowWidth: CGFloat
    ) -> Bool {
        guard windowWidth > 0, frameWidth > 0, frameHeight > 0,
              frameWidth.isFinite, frameHeight.isFinite else {
            return false
        }
        // Standard 2- or 3-column thumbnail tile width is <= ~52% of screen width.
        if frameWidth <= windowWidth * 0.52 {
            return true
        }
        // Also guard square/portrait media cards narrower than full width.
        let ratio = frameHeight / frameWidth
        return frameWidth < windowWidth * 0.72 && ratio >= 0.85
    }

    /// Returns `true` strictly for wide, non-interactive structural background wrappers.
    /// Enforces stricter full-width guards when `mode == .otherGlassOnly`.
    public static func isClearableContainer(
        frameInWindow: CGRect,
        windowBounds: CGRect,
        cornerRadius: CGFloat,
        isImageView: Bool,
        isControlOrButton: Bool,
        isLabel: Bool,
        isScrollView: Bool,
        isTextInput: Bool,
        containsProtectedAction: Bool,
        mode: LKProfileCanvasMode
    ) -> Bool {
        guard mode != .inactive else { return false }
        if isImageView || isControlOrButton || isLabel || isScrollView || isTextInput {
            return false
        }
        guard windowBounds.width > 0, windowBounds.height > 0,
              frameInWindow.width > 0, frameInWindow.height > 0 else {
            return false
        }

        let minDim = min(frameInWindow.width, frameInWindow.height)
        let maxDim = max(frameInWindow.width, frameInWindow.height)

        // Never touch badges, pills, or circular/squircle avatar containers.
        if maxDim <= 40 { return false }
        if minDim <= 120 && cornerRadius >= minDim * 0.35 { return false }

        // In Others' Profile (`.otherGlassOnly`), NEVER clear containers holding action buttons
        // directly and only clear wide structural backdrop slabs.
        if mode == .otherGlassOnly {
            if containsProtectedAction { return false }
            return frameInWindow.width >= windowBounds.width * 0.88
                && frameInWindow.height >= windowBounds.height * 0.12
        }

        // In Self Profile (`.selfFull`), allow wide structural wrappers while keeping inner badges safe.
        return frameInWindow.width >= windowBounds.width * 0.78
            && frameInWindow.height >= 36
    }

    /// Returns `true` for opaque top navigation/header bar chrome containers.
    public static func isClearableTopChrome(
        frameInWindow: CGRect,
        windowBounds: CGRect,
        hasScrollContent: Bool,
        containsProtectedAction: Bool,
        isWindow: Bool
    ) -> Bool {
        guard !isWindow, !hasScrollContent, !containsProtectedAction,
              windowBounds.width > 0, windowBounds.height > 0,
              frameInWindow.height > 0, frameInWindow.height <= maxTopHeaderHeight,
              frameInWindow.minY >= -2, frameInWindow.minY <= maxTopHeaderMinY,
              frameInWindow.width >= windowBounds.width * minChromeWidthRatio else {
            return false
        }
        return true
    }

    /// Returns `true` for opaque bottom safe-area strips masking wallpaper behind the dock (`.selfFull` only).
    public static func isClearableBottomChrome(
        frameInWindow: CGRect,
        windowBounds: CGRect,
        hasScrollContent: Bool,
        isWindow: Bool,
        mode: LKProfileCanvasMode
    ) -> Bool {
        guard mode == .selfFull,
              !isWindow, !hasScrollContent,
              windowBounds.width > 0, windowBounds.height > 0,
              frameInWindow.height > 0, frameInWindow.height <= maxBottomBarHeight,
              frameInWindow.width >= windowBounds.width * minChromeWidthRatio,
              frameInWindow.maxY >= windowBounds.maxY - 6 else {
            return false
        }
        return true
    }

    /// Identifies the horizontal tab segment strip (`作品 / 喜欢 / 收藏`) on Self Profile.
    public static func isClearableTabStrip(
        frameInWindow: CGRect,
        windowBounds: CGRect,
        hasScrollContent: Bool,
        mode: LKProfileCanvasMode
    ) -> Bool {
        guard mode == .selfFull,
              !hasScrollContent,
              windowBounds.width > 0,
              frameInWindow.width >= windowBounds.width * 0.80,
              frameInWindow.height >= minTabStripHeight,
              frameInWindow.height <= maxTabStripHeight,
              frameInWindow.minY >= 120,
              frameInWindow.maxY <= windowBounds.height * 0.78 else {
            return false
        }
        return true
    }

    /// Identifies the main profile info header container eligible for the optional Liquid Glass card.
    /// Strictly restricted to `.selfFull` — NEVER applied on `.profileOther`.
    public static func isGlassCardHeaderCandidate(
        frameInWindow: CGRect,
        windowBounds: CGRect,
        hasScrollContent: Bool,
        mode: LKProfileCanvasMode
    ) -> Bool {
        guard mode == .selfFull,
              !hasScrollContent,
              windowBounds.width > 0, windowBounds.height > 0,
              frameInWindow.width >= windowBounds.width * 0.82,
              frameInWindow.height >= minSelfHeaderCardHeight,
              frameInWindow.height <= maxSelfHeaderCardHeight,
              frameInWindow.minY >= -16,
              frameInWindow.minY <= windowBounds.height * 0.30 else {
            return false
        }
        return true
    }
}

/// Cross-platform resolved colors & metrics for M5 `ProfileCanvas` glass surfaces.
public struct LKProfileSurfaceStyle: Equatable, Sendable {
    public let fillWhite: Double
    public let fillAlpha: Double
    public let borderWhite: Double
    public let borderAlpha: Double
    public let borderWidth: Double
    public let cornerRadius: Double
    public let horizontalInset: Double
    public let useDarkInkSurface: Bool
    public let mode: LKProfileCanvasMode

    public static func resolve(
        settings: ProfileCanvasSettings,
        mode: LKProfileCanvasMode,
        globalTransparency: Double,
        isDark: Bool,
        middlePolarity: TextPolarity,
        hasWallpaper: Bool,
        reduceTransparency: Bool = false
    ) -> LKProfileSurfaceStyle {
        let clamped = settings.clamped()
        let optics = LKGlobalGlassMaterialCurve.resolve(
            transparency: globalTransparency,
            isDark: isDark,
            reduceTransparency: reduceTransparency
        )
        let density = optics.tintDensity
        let prefersDarkCard = isDark || (hasWallpaper && middlePolarity == .lightInkOnDarkGlass)

        let fillWhite: Double = prefersDarkCard ? 0.10 : 0.99
        let fillAlpha: Double
        if mode == .inactive {
            fillAlpha = 0.0
        } else if reduceTransparency {
            fillAlpha = mode == .otherGlassOnly ? 0.72 : 0.86
        } else if mode == .otherGlassOnly {
            // Gentler adaptive veil on Others' Profile: preserves author cover mood without heavy cards.
            let base = prefersDarkCard ? 0.14 : 0.22
            let span = prefersDarkCard ? 0.36 : 0.38
            fillAlpha = min(max(base + pow(density, 1.15) * span, 0.12), 0.62)
        } else if hasWallpaper {
            // Self Profile over custom wallpaper: airy Liquid Glass card scaling smoothly with global slider.
            let base = prefersDarkCard ? 0.18 : 0.28
            let span = prefersDarkCard ? 0.54 : 0.52
            fillAlpha = min(max(base + pow(density, 1.15) * span, 0.16), 0.84)
        } else {
            let base = prefersDarkCard ? 0.08 : 0.80
            let span = prefersDarkCard ? 0.42 : 0.16
            fillAlpha = min(max(base + pow(density, 1.10) * span, 0.06), 0.94)
        }

        let borderWhite: Double = prefersDarkCard ? 1.0 : 0.0
        let borderAlpha: Double
        if !clamped.showHairlineBorder || mode == .inactive || mode == .otherGlassOnly {
            borderAlpha = 0.0
        } else if prefersDarkCard {
            borderAlpha = hasWallpaper ? 0.14 : 0.10
        } else {
            borderAlpha = hasWallpaper ? 0.10 : 0.06
        }

        return LKProfileSurfaceStyle(
            fillWhite: fillWhite,
            fillAlpha: fillAlpha,
            borderWhite: borderWhite,
            borderAlpha: borderAlpha,
            borderWidth: (clamped.showHairlineBorder && mode == .selfFull) ? LKDesignTokens.hairlineBorderWidth : 0.0,
            cornerRadius: clamped.headerCornerRadius,
            horizontalInset: clamped.headerHorizontalInset,
            useDarkInkSurface: prefersDarkCard,
            mode: mode
        )
    }
}
