import Foundation
import LuminaCore
#if canImport(UIKit)
import UIKit
#endif

/// Procedural fallback canvas presets shared by the Demo backdrop, the live opacity preview,
/// and future M2+ fallback scenes when no custom photo wallpaper is active.
public enum LKBackdropFallbackPalette: Int, CaseIterable, Codable, Equatable, Sendable {
    case darkAurora = 0
    case brightPainterly = 1
    case splitContrast = 2

    public var displayName: String {
        switch self {
        case .darkAurora: return "暗色极光"
        case .brightPainterly: return "亮色油画"
        case .splitContrast: return "明暗分区"
        }
    }

    public var estimatedZones: ZoneLuminanceSnapshot {
        switch self {
        case .darkAurora:
            return ZoneLuminanceSnapshot(topChrome: 0.16, middleContent: 0.19, bottomDock: 0.18)
        case .brightPainterly:
            return ZoneLuminanceSnapshot(topChrome: 0.84, middleContent: 0.80, bottomDock: 0.34)
        case .splitContrast:
            return ZoneLuminanceSnapshot(topChrome: 0.56, middleContent: 0.42, bottomDock: 0.36)
        }
    }
}

/// Cross-platform backdrop render state (photo presence, fallback palette, blur, dimming, and per-zone luminance).
public struct LKBackdropRenderParameters: Equatable, Sendable {
    public var hasCustomImage: Bool
    public var fallbackPalette: LKBackdropFallbackPalette
    public var blurStrength: Double
    public var dimmingStrength: Double
    public var rawZoneLuminance: ZoneLuminanceSnapshot

    public init(
        hasCustomImage: Bool = false,
        fallbackPalette: LKBackdropFallbackPalette = .darkAurora,
        blurStrength: Double = 0.0,
        dimmingStrength: Double = 0.0,
        rawZoneLuminance: ZoneLuminanceSnapshot? = nil
    ) {
        self.hasCustomImage = hasCustomImage
        self.fallbackPalette = fallbackPalette
        self.blurStrength = min(max(blurStrength, 0.0), 1.0)
        self.dimmingStrength = min(max(dimmingStrength, 0.0), 0.70)
        self.rawZoneLuminance = rawZoneLuminance ?? fallbackPalette.estimatedZones
    }

    /// Effective 3-zone relative luminance after applying the black dimming scrim.
    public var effectiveZoneLuminance: ZoneLuminanceSnapshot {
        let factor = max(0.0, 1.0 - dimmingStrength)
        return ZoneLuminanceSnapshot(
            topChrome: rawZoneLuminance.topChrome * factor,
            middleContent: rawZoneLuminance.middleContent * factor,
            bottomDock: rawZoneLuminance.bottomDock * factor
        )
    }
}

/// Pure-Swift adaptive ink polarity helper for glass chrome layered over an arbitrary wallpaper.
/// Computes alpha-composited effective luminance (backdrop + global glass tint) with hysteresis
/// so labels/icons stay readable across every wallpaper brightness x Light/Dark mode x 0%..100% transparency.
public enum LKPreviewAdaptiveInkResolver {
    public static func compositedLuminance(
        backdropLuminance: Double,
        glassTintAlpha: Double,
        isDarkGlassTint: Bool
    ) -> Double {
        let clampedBg = min(max(backdropLuminance, 0.0), 1.0)
        let clampedAlpha = min(max(glassTintAlpha, 0.0), 1.0)
        // Approximate linear luminance of dark smoked tint (~0.10 sRGB -> ~0.01) vs light milky tint (~0.98 sRGB -> ~0.95).
        let tintLum = isDarkGlassTint ? 0.012 : 0.955
        return clampedBg * (1.0 - clampedAlpha) + tintLum * clampedAlpha
    }

    public static func resolveGlassInkPolarity(
        backdropLuminance: Double,
        glassTintAlpha: Double,
        isDarkGlassTint: Bool,
        current: TextPolarity,
        resolver: LuminanceHysteresisResolver = LuminanceHysteresisResolver()
    ) -> TextPolarity {
        let effectiveLum = compositedLuminance(
            backdropLuminance: backdropLuminance,
            glassTintAlpha: glassTintAlpha,
            isDarkGlassTint: isDarkGlassTint
        )
        return resolver.resolve(luminance: effectiveLum, currentPolarity: current)
    }
}

public struct LKProfilePreviewStat: Equatable, Sendable {
    public let value: String
    public let label: String

    public init(value: String, label: String) {
        self.value = value
        self.label = label
    }
}

public struct LKProfilePreviewWorkItem: Equatable, Sendable {
    public let playCountText: String
    public let symbolName: String
    public let accentStartHex: UInt32
    public let accentEndHex: UInt32
    public let isPinned: Bool
    public let isFriendsOnly: Bool

    public init(
        playCountText: String,
        symbolName: String,
        accentStartHex: UInt32,
        accentEndHex: UInt32,
        isPinned: Bool = false,
        isFriendsOnly: Bool = false
    ) {
        self.playCountText = playCountText
        self.symbolName = symbolName
        self.accentStartHex = accentStartHex
        self.accentEndHex = accentEndHex
        self.isPinned = isPinned
        self.isFriendsOnly = isFriendsOnly
    }
}

/// Clean-room data snapshot for the scrollable Personal Profile Liquid Glass preview.
/// In standalone Demo mode, uses original clean-room placeholders; in M2/M5 host mode,
/// can be dynamically populated from the user's real live Douyin profile data at runtime.
public struct LKProfilePreviewSnapshot: Equatable, Sendable {
    public var displayName: String
    public var handleText: String
    public var regionText: String
    public var stats: [LKProfilePreviewStat]
    public var tabs: [String]
    public var selectedTabIndex: Int
    public var works: [LKProfilePreviewWorkItem]
    public var dockFriendsBadge: Int
    public var dockMessagesBadge: Int

    public init(
        displayName: String,
        handleText: String,
        regionText: String,
        stats: [LKProfilePreviewStat],
        tabs: [String],
        selectedTabIndex: Int = 0,
        works: [LKProfilePreviewWorkItem],
        dockFriendsBadge: Int = 2,
        dockMessagesBadge: Int = 12
    ) {
        self.displayName = displayName
        self.handleText = handleText
        self.regionText = regionText
        self.stats = stats
        self.tabs = tabs
        self.selectedTabIndex = selectedTabIndex
        self.works = works
        self.dockFriendsBadge = dockFriendsBadge
        self.dockMessagesBadge = dockMessagesBadge
    }

    public static let cleanRoomDefault = LKProfilePreviewSnapshot(
        displayName: "我的主页",
        handleText: "个人主页实时预览 · 液态玻璃",
        regionText: "杭州 · 西湖",
        stats: [
            LKProfilePreviewStat(value: "128", label: "获赞"),
            LKProfilePreviewStat(value: "24", label: "互关"),
            LKProfilePreviewStat(value: "86", label: "关注"),
            LKProfilePreviewStat(value: "342", label: "粉丝"),
        ],
        tabs: ["作品", "日常", "评价", "推荐", "收藏", "喜欢"],
        selectedTabIndex: 0,
        works: [
            LKProfilePreviewWorkItem(playCountText: "1.8万", symbolName: "sparkles", accentStartHex: 0x223B72, accentEndHex: 0x7A4296, isPinned: true, isFriendsOnly: false),
            LKProfilePreviewWorkItem(playCountText: "6420", symbolName: "sun.max.fill", accentStartHex: 0xD98B38, accentEndHex: 0xF3C969, isPinned: false, isFriendsOnly: true),
            LKProfilePreviewWorkItem(playCountText: "3190", symbolName: "mountain.2.fill", accentStartHex: 0x1B5E6E, accentEndHex: 0x52B4A6, isPinned: false, isFriendsOnly: false),
            LKProfilePreviewWorkItem(playCountText: "985", symbolName: "moon.stars.fill", accentStartHex: 0x161B38, accentEndHex: 0x3D5BA9, isPinned: false, isFriendsOnly: false),
            LKProfilePreviewWorkItem(playCountText: "4.2千", symbolName: "leaf.fill", accentStartHex: 0x2F6B48, accentEndHex: 0x89C97E, isPinned: false, isFriendsOnly: false),
            LKProfilePreviewWorkItem(playCountText: "2.1千", symbolName: "cloud.sun.fill", accentStartHex: 0x4E7AD1, accentEndHex: 0xB8D8F8, isPinned: false, isFriendsOnly: true),
            LKProfilePreviewWorkItem(playCountText: "756", symbolName: "camera.aperture", accentStartHex: 0x8E3B5E, accentEndHex: 0xDF7A8E, isPinned: false, isFriendsOnly: false),
            LKProfilePreviewWorkItem(playCountText: "1.4千", symbolName: "water.waves", accentStartHex: 0x194D7A, accentEndHex: 0x4FA3D1, isPinned: false, isFriendsOnly: false),
            LKProfilePreviewWorkItem(playCountText: "528", symbolName: "flame.fill", accentStartHex: 0x9E4229, accentEndHex: 0xE89B4F, isPinned: false, isFriendsOnly: false),
        ],
        dockFriendsBadge: 2,
        dockMessagesBadge: 12
    )
}

#if canImport(UIKit)
/// Optional live runtime images (user's own avatar & work covers) bound dynamically in M2/M5.
public struct LKProfilePreviewMedia: @unchecked Sendable {
    public var avatarImage: UIImage?
    public var workThumbnails: [Int: UIImage]

    public init(avatarImage: UIImage? = nil, workThumbnails: [Int: UIImage] = [:]) {
        self.avatarImage = avatarImage
        self.workThumbnails = workThumbnails
    }

    public static var empty: LKProfilePreviewMedia {
        LKProfilePreviewMedia()
    }
}
#endif
