import Foundation
import CoreGraphics
import LuminaCore
import LKGlassKit

/// Position of a row inside its `UITableView` / `UICollectionView` section so grouped
/// Liquid Glass cards round only their outer caps with crisp inner seams.
public enum LKMessagesCardCornerPosition: Equatable, Sendable {
    case single
    case top
    case middle
    case bottom

    public static func resolve(row: Int, rowCountInSection: Int) -> LKMessagesCardCornerPosition {
        guard rowCountInSection > 1 else { return .single }
        if row <= 0 { return .top }
        if row >= rowCountInSection - 1 { return .bottom }
        return .middle
    }
}

/// Pure-Swift gating policy for M3 `MessagesCanvas`.
/// Strictly activates ONLY on root `.messages` when both master and module switches are enabled.
public enum LKMessagesCanvasPolicy {
    public static func shouldActivate(
        masterEnabled: Bool,
        messagesCanvasEnabled: Bool,
        scope: SceneScope
    ) -> Bool {
        masterEnabled && messagesCanvasEnabled && scope == .messages
    }
}

/// Pure-Swift geometric & semantic filters ensuring M3 transparentization NEVER damages
/// circular/squircle avatars, solid red unread badges, buttons, icons, or media thumbnails.
public enum LKMessagesCellFilter {
    public static let minRowWidthRatio: CGFloat = 0.72
    public static let minRowHeight: CGFloat = 40
    public static let maxRowHeight: CGFloat = 220

    public static let minSubcontainerWidthRatio: CGFloat = 0.70
    public static let minSubcontainerHeightRatio: CGFloat = 0.58

    public static let maxTopHeaderHeight: CGFloat = 132
    public static let maxTopHeaderMinY: CGFloat = 88
    public static let maxBottomBarHeight: CGFloat = 136
    public static let minChromeWidthRatio: CGFloat = 0.78

    /// Filters out small horizontal story cells, slim spacer cells, or giant nested wrappers.
    public static func isStyleableRow(
        frameWidth: CGFloat,
        windowWidth: CGFloat,
        frameHeight: CGFloat
    ) -> Bool {
        guard windowWidth > 0, frameWidth.isFinite, frameHeight.isFinite else { return false }
        return frameWidth >= windowWidth * minRowWidthRatio
            && frameHeight >= minRowHeight
            && frameHeight <= maxRowHeight
    }

    /// Returns `true` strictly for wide structural background wrappers inside a message row.
    public static func isClearableRowSubcontainer(
        frameInCell: CGRect,
        cellBounds: CGRect,
        cornerRadius: CGFloat,
        isImageView: Bool,
        isControlOrButton: Bool,
        isLabel: Bool,
        isScrollView: Bool,
        isTextInput: Bool
    ) -> Bool {
        if isImageView || isControlOrButton || isLabel || isScrollView || isTextInput {
            return false
        }
        guard cellBounds.width > 0, cellBounds.height > 0,
              frameInCell.width > 0, frameInCell.height > 0 else {
            return false
        }
        let minDim = min(frameInCell.width, frameInCell.height)
        let maxDim = max(frameInCell.width, frameInCell.height)
        // Never touch unread dots/pills or avatar-sized squircle/circle containers.
        if maxDim <= 36 { return false }
        if minDim <= 72 && cornerRadius >= minDim * 0.36 { return false }
        return frameInCell.width >= cellBounds.width * minSubcontainerWidthRatio
            && frameInCell.height >= cellBounds.height * minSubcontainerHeightRatio
    }

    /// Returns `true` for opaque full-width top navigation/header chrome containers.
    public static func isClearableTopChrome(
        frameInWindow: CGRect,
        windowBounds: CGRect,
        hasScrollContent: Bool,
        isWindow: Bool
    ) -> Bool {
        guard !isWindow, !hasScrollContent,
              windowBounds.width > 0, windowBounds.height > 0,
              frameInWindow.height > 0, frameInWindow.height <= maxTopHeaderHeight,
              frameInWindow.minY >= -2, frameInWindow.minY <= maxTopHeaderMinY,
              frameInWindow.width >= windowBounds.width * minChromeWidthRatio else {
            return false
        }
        return true
    }

    /// Returns `true` for opaque bottom safe-area strips physically masking wallpaper behind the dock.
    public static func isClearableBottomChrome(
        frameInWindow: CGRect,
        windowBounds: CGRect,
        hasScrollContent: Bool,
        isWindow: Bool
    ) -> Bool {
        guard !isWindow, !hasScrollContent,
              windowBounds.width > 0, windowBounds.height > 0,
              frameInWindow.height > 0, frameInWindow.height <= maxBottomBarHeight,
              frameInWindow.width >= windowBounds.width * minChromeWidthRatio,
              frameInWindow.maxY >= windowBounds.maxY - 6 else {
            return false
        }
        return true
    }
}

/// Cross-platform resolved colors & metrics for M3 grouped Liquid Glass message cards.
public struct LKMessagesSurfaceStyle: Equatable, Sendable {
    public let fillWhite: Double
    public let fillAlpha: Double
    public let borderWhite: Double
    public let borderAlpha: Double
    public let borderWidth: Double
    public let separatorWhite: Double
    public let separatorAlpha: Double
    public let cornerRadius: Double
    public let horizontalInset: Double
    public let useDarkInkSurface: Bool

    public static func resolve(
        settings: MessagesCanvasSettings,
        globalTransparency: Double,
        isDark: Bool,
        middlePolarity: TextPolarity,
        hasWallpaper: Bool,
        reduceTransparency: Bool = false
    ) -> LKMessagesSurfaceStyle {
        let clamped = settings.clamped()
        let optics = LKGlobalGlassMaterialCurve.resolve(
            transparency: globalTransparency,
            isDark: isDark,
            reduceTransparency: reduceTransparency
        )
        let density = optics.tintDensity
        let prefersDarkCard = isDark || (hasWallpaper && middlePolarity == .lightInkOnDarkGlass)

        let fillWhite: Double = prefersDarkCard ? 0.11 : 0.99
        let fillAlpha: Double
        if reduceTransparency {
            fillAlpha = 0.88
        } else if hasWallpaper {
            // Smooth monotonic glass density over custom photo wallpaper:
            // default 90% transparency (density 0.10) stays airy yet crisp (~0.24 dark / ~0.34 light).
            let base = prefersDarkCard ? 0.20 : 0.30
            let span = prefersDarkCard ? 0.56 : 0.54
            fillAlpha = min(max(base + pow(density, 1.15) * span, 0.18), 0.86)
        } else {
            // Without wallpaper, render subtle elevated grouped cards against the host list background.
            let base = prefersDarkCard ? 0.10 : 0.84
            let span = prefersDarkCard ? 0.44 : 0.14
            fillAlpha = min(max(base + pow(density, 1.10) * span, 0.08), 0.96)
        }

        let borderWhite: Double = prefersDarkCard ? 1.0 : 0.0
        let borderAlpha: Double
        if !clamped.showHairlineBorder {
            borderAlpha = 0.0
        } else if prefersDarkCard {
            borderAlpha = hasWallpaper ? 0.14 : 0.10
        } else {
            borderAlpha = hasWallpaper ? 0.10 : 0.06
        }

        let separatorWhite: Double = prefersDarkCard ? 1.0 : 0.0
        let separatorAlpha: Double = prefersDarkCard ? 0.09 : 0.07

        return LKMessagesSurfaceStyle(
            fillWhite: fillWhite,
            fillAlpha: fillAlpha,
            borderWhite: borderWhite,
            borderAlpha: borderAlpha,
            borderWidth: clamped.showHairlineBorder ? LKDesignTokens.hairlineBorderWidth : 0.0,
            separatorWhite: separatorWhite,
            separatorAlpha: separatorAlpha,
            cornerRadius: clamped.cornerRadius,
            horizontalInset: clamped.horizontalInset,
            useDarkInkSurface: prefersDarkCard
        )
    }
}
