import Foundation

public enum TextPolarity: String, Codable, Equatable, Sendable {
    case lightInkOnDarkGlass
    case darkInkOnLightGlass
}

public enum UIZone: String, Codable, Equatable, CaseIterable, Sendable {
    case topChrome
    case middleContent
    case bottomDock
}

/// Per-zone WCAG relative luminance [0.0, 1.0], sampled only on backdrop/slider/mode updates.
public struct ZoneLuminanceSnapshot: Equatable, Sendable {
    public var topChrome: Double
    public var middleContent: Double
    public var bottomDock: Double

    public init(topChrome: Double, middleContent: Double, bottomDock: Double) {
        self.topChrome = min(max(topChrome, 0.0), 1.0)
        self.middleContent = min(max(middleContent, 0.0), 1.0)
        self.bottomDock = min(max(bottomDock, 0.0), 1.0)
    }

    public static func uniform(_ luminance: Double) -> ZoneLuminanceSnapshot {
        ZoneLuminanceSnapshot(topChrome: luminance, middleContent: luminance, bottomDock: luminance)
    }
}

public struct ZonePolaritySnapshot: Equatable, Sendable {
    public var topChrome: TextPolarity
    public var middleContent: TextPolarity
    public var bottomDock: TextPolarity

    public init(topChrome: TextPolarity, middleContent: TextPolarity, bottomDock: TextPolarity) {
        self.topChrome = topChrome
        self.middleContent = middleContent
        self.bottomDock = bottomDock
    }

    public static func uniform(_ polarity: TextPolarity) -> ZonePolaritySnapshot {
        ZonePolaritySnapshot(topChrome: polarity, middleContent: polarity, bottomDock: polarity)
    }
}

public struct RGBColor: Equatable, Sendable {
    public let r: Double
    public let g: Double
    public let b: Double

    public init(r: Double, g: Double, b: Double) {
        self.r = min(max(r, 0.0), 1.0)
        self.g = min(max(g, 0.0), 1.0)
        self.b = min(max(b, 0.0), 1.0)
    }

    public init(hex: UInt32) {
        self.r = Double((hex >> 16) & 0xFF) / 255.0
        self.g = Double((hex >> 8) & 0xFF) / 255.0
        self.b = Double(hex & 0xFF) / 255.0
    }

    public var relativeLuminance: Double {
        WCAGContrastChecker.relativeLuminance(r: r, g: g, b: b)
    }
}

public enum WCAGContrastChecker {
    public static let minimumBodyContrastRatio: Double = 4.5
    public static let minimumLargeTextContrastRatio: Double = 3.0

    public static func relativeLuminance(r: Double, g: Double, b: Double) -> Double {
        func linearize(_ channel: Double) -> Double {
            let clamped = min(max(channel, 0.0), 1.0)
            return clamped <= 0.03928
                ? (clamped / 12.92)
                : pow((clamped + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(r) + 0.7152 * linearize(g) + 0.0722 * linearize(b)
    }

    public static func contrastRatio(luminance1: Double, luminance2: Double) -> Double {
        let l1 = max(min(max(luminance1, 0.0), 1.0), min(max(luminance2, 0.0), 1.0))
        let l2 = min(min(max(luminance1, 0.0), 1.0), min(max(luminance2, 0.0), 1.0))
        return (l1 + 0.05) / (l2 + 0.05)
    }

    public static func contrastRatio(_ foreground: RGBColor, _ background: RGBColor) -> Double {
        contrastRatio(luminance1: foreground.relativeLuminance, luminance2: background.relativeLuminance)
    }

    public static func meetsBodyStandard(foreground: RGBColor, background: RGBColor) -> Bool {
        contrastRatio(foreground, background) >= minimumBodyContrastRatio
    }

    public static func meetsLargeTextStandard(foreground: RGBColor, background: RGBColor) -> Bool {
        contrastRatio(foreground, background) >= minimumLargeTextContrastRatio
    }
}

/// Evaluates background luminance per UI zone with a hysteresis band to prevent flicker.
/// Never runs during scroll or frame-by-frame video playback.
public struct LuminanceHysteresisResolver: Sendable {
    public let darkToLightThreshold: Double
    public let lightToDarkThreshold: Double

    public init(
        darkToLightThreshold: Double = 0.48,
        lightToDarkThreshold: Double = 0.36
    ) {
        self.darkToLightThreshold = darkToLightThreshold
        self.lightToDarkThreshold = lightToDarkThreshold
    }

    public func resolve(luminance: Double, currentPolarity: TextPolarity) -> TextPolarity {
        let clamped = min(max(luminance, 0.0), 1.0)
        switch currentPolarity {
        case .lightInkOnDarkGlass:
            return clamped >= darkToLightThreshold ? .darkInkOnLightGlass : .lightInkOnDarkGlass
        case .darkInkOnLightGlass:
            return clamped <= lightToDarkThreshold ? .lightInkOnDarkGlass : .darkInkOnLightGlass
        }
    }

    public func resolveZones(
        snapshot: ZoneLuminanceSnapshot,
        current: ZonePolaritySnapshot,
        scope: SceneScope,
        strategy: MainPageBrightWallpaperStrategy,
        appearanceStyle: ResolvedInterfaceStyle,
        isDynamicVideoPlaying: Bool
    ) -> ZonePolaritySnapshot {
        // Chat room strictly follows Light (black ink / milky glass) vs Dark (white ink / smoked glass).
        if scope == .chatRoom {
            let polarity: TextPolarity = (appearanceStyle == .light)
                ? .darkInkOnLightGlass
                : .lightInkOnDarkGlass
            return .uniform(polarity)
        }

        // Dynamic video on Home feed locks polarity statically to eliminate frame-by-frame flicker.
        if scope == .homeFeed && isDynamicVideoPlaying {
            return .uniform(.lightInkOnDarkGlass)
        }

        switch strategy {
        case .darkVeil:
            return .uniform(.lightInkOnDarkGlass)
        case .smartInvert:
            return ZonePolaritySnapshot(
                topChrome: resolve(luminance: snapshot.topChrome, currentPolarity: current.topChrome),
                middleContent: resolve(luminance: snapshot.middleContent, currentPolarity: current.middleContent),
                bottomDock: resolve(luminance: snapshot.bottomDock, currentPolarity: current.bottomDock)
            )
        }
    }
}
