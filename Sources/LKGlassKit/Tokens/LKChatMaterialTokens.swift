import Foundation
import LuminaCore
#if canImport(UIKit)
import UIKit
#endif

public enum LKMessageDirection: String, Codable, Equatable, Sendable {
    case incoming
    case outgoing
}

public struct LKRGBAColor: Equatable, Sendable {
    public let r: Double
    public let g: Double
    public let b: Double
    public let a: Double

    public init(r: Double, g: Double, b: Double, a: Double = 1.0) {
        self.r = min(max(r, 0.0), 1.0)
        self.g = min(max(g, 0.0), 1.0)
        self.b = min(max(b, 0.0), 1.0)
        self.a = min(max(a, 0.0), 1.0)
    }

    public init(hex: UInt32, alpha: Double = 1.0) {
        self.r = Double((hex >> 16) & 0xFF) / 255.0
        self.g = Double((hex >> 8) & 0xFF) / 255.0
        self.b = Double(hex & 0xFF) / 255.0
        self.a = min(max(alpha, 0.0), 1.0)
    }

    public var hexRGB: UInt32 {
        let ri = UInt32((r * 255.0).rounded()) & 0xFF
        let gi = UInt32((g * 255.0).rounded()) & 0xFF
        let bi = UInt32((b * 255.0).rounded()) & 0xFF
        return (ri << 16) | (gi << 8) | bi
    }

    public var rgbColor: RGBColor {
        RGBColor(r: r, g: g, b: b)
    }

    /// Alpha-composites this translucent surface over an opaque backdrop color for WCAG contrast checks.
    public func composited(over backdrop: RGBColor) -> RGBColor {
        RGBColor(
            r: r * a + backdrop.r * (1.0 - a),
            g: g * a + backdrop.g * (1.0 - a),
            b: b * a + backdrop.b * (1.0 - a)
        )
    }

    #if canImport(UIKit)
    public var uiColor: UIColor {
        UIColor(red: r, green: g, blue: b, alpha: a)
    }
    #endif
}

public struct LKChatBubbleMaterial: Equatable, Sendable {
    public let textColor: LKRGBAColor
    public let secondaryTextColor: LKRGBAColor
    public let glassTintColor: LKRGBAColor
    public let borderColor: LKRGBAColor
    public let borderWidth: Double
    public let shadowOpacity: Double
    public let useClearGlassStyle: Bool

    public init(
        textColor: LKRGBAColor,
        secondaryTextColor: LKRGBAColor,
        glassTintColor: LKRGBAColor,
        borderColor: LKRGBAColor,
        borderWidth: Double,
        shadowOpacity: Double,
        useClearGlassStyle: Bool
    ) {
        self.textColor = textColor
        self.secondaryTextColor = secondaryTextColor
        self.glassTintColor = glassTintColor
        self.borderColor = borderColor
        self.borderWidth = borderWidth
        self.shadowOpacity = shadowOpacity
        self.useClearGlassStyle = useClearGlassStyle
    }
}

public struct LKSecondaryPillMaterial: Equatable, Sendable {
    public let textColor: LKRGBAColor
    public let iconColor: LKRGBAColor
    public let glassTintColor: LKRGBAColor
    public let borderColor: LKRGBAColor
    public let borderWidth: Double

    public init(
        textColor: LKRGBAColor,
        iconColor: LKRGBAColor,
        glassTintColor: LKRGBAColor,
        borderColor: LKRGBAColor,
        borderWidth: Double
    ) {
        self.textColor = textColor
        self.iconColor = iconColor
        self.glassTintColor = glassTintColor
        self.borderColor = borderColor
        self.borderWidth = borderWidth
    }
}

/// Strict unified Light/Dark chat bubble material tokens.
/// - Light Mode: BOTH incoming and outgoing use near-black ink (#111315) on milky-white Liquid Glass.
/// - Dark Mode: BOTH incoming and outgoing use crisp near-white ink (#F5F7FA) on smoked charcoal Liquid Glass.
/// Never applies main-page Smart Invert; never renders white ink on milky glass.
public enum LKChatMaterialTokens {
    public static let lightModeUnifiedInkHex: UInt32 = 0x111315
    public static let darkModeUnifiedInkHex: UInt32 = 0xF5F7FA

    public static func bubbleStyle(
        appearance: ResolvedInterfaceStyle,
        direction: LKMessageDirection,
        backdropLuminance: Double,
        reduceTransparency: Bool = false,
        globalTransparency: Double = GlobalGlassMaterialSettings.default.transparency
    ) -> LKChatBubbleMaterial {
        let clampedLum = min(max(backdropLuminance, 0.0), 1.0)
        let optics = LKGlobalGlassMaterialCurve.resolve(
            transparency: globalTransparency,
            isDark: appearance == .dark,
            reduceTransparency: reduceTransparency
        )
        switch appearance {
        case .light:
            let ink = LKRGBAColor(hex: lightModeUnifiedInkHex, alpha: 1.0)
            let secondaryInk = LKRGBAColor(hex: 0x3A3F47, alpha: 0.88)
            let isUltraBrightBackdrop = clampedLum >= 0.72
            let rawBase: Double
            if reduceTransparency {
                rawBase = direction == .outgoing ? 0.94 : 0.90
            } else if isUltraBrightBackdrop {
                rawBase = direction == .outgoing ? 0.76 : 0.70
            } else {
                rawBase = direction == .outgoing ? 0.64 : 0.56
            }
            // Enforce WCAG >= 4.5:1 floor for #111315 even at 100% transparency on dark backdrops.
            let minFloor: Double = clampedLum < 0.35 ? 0.56 : 0.44
            let effectiveAlpha = LKGlobalGlassMaterialCurve.modulateChatOpacity(
                baseAlpha: rawBase,
                globalTransparency: globalTransparency,
                minimumFloor: minFloor,
                maximumCeiling: 0.94,
                reduceTransparency: reduceTransparency
            )

            // Subtle neutral vs cool tint difference distinguishes sides without ever changing ink polarity.
            let tint = (direction == .outgoing)
                ? LKRGBAColor(r: 0.95, g: 0.97, b: 1.00, a: effectiveAlpha)
                : LKRGBAColor(r: 1.00, g: 1.00, b: 1.00, a: effectiveAlpha)

            let border = isUltraBrightBackdrop
                ? LKRGBAColor(r: 0.0, g: 0.0, b: 0.0, a: 0.14)
                : LKRGBAColor(r: 1.0, g: 1.0, b: 1.0, a: 0.65)

            return LKChatBubbleMaterial(
                textColor: ink,
                secondaryTextColor: secondaryInk,
                glassTintColor: tint,
                borderColor: border,
                borderWidth: isUltraBrightBackdrop ? 0.75 : LKDesignTokens.hairlineBorderWidth,
                shadowOpacity: isUltraBrightBackdrop ? 0.12 : 0.07,
                useClearGlassStyle: optics.useClearGlassStyle
            )

        case .dark:
            let ink = LKRGBAColor(hex: darkModeUnifiedInkHex, alpha: 1.0)
            let secondaryInk = LKRGBAColor(hex: 0xC9D1DC, alpha: 0.86)
            let rawBase: Double
            if reduceTransparency {
                rawBase = direction == .outgoing ? 0.92 : 0.88
            } else {
                rawBase = direction == .outgoing ? 0.64 : 0.54
            }
            // Enforce WCAG >= 4.5:1 floor for #F5F7FA even at 100% transparency on bright backdrops.
            let minFloor: Double = clampedLum > 0.65 ? (direction == .outgoing ? 0.65 : 0.60) : 0.40
            let effectiveAlpha = LKGlobalGlassMaterialCurve.modulateChatOpacity(
                baseAlpha: rawBase,
                globalTransparency: globalTransparency,
                minimumFloor: minFloor,
                maximumCeiling: 0.92,
                reduceTransparency: reduceTransparency
            )

            let tint = (direction == .outgoing)
                ? LKRGBAColor(r: 0.16, g: 0.18, b: 0.23, a: effectiveAlpha)
                : LKRGBAColor(r: 0.10, g: 0.11, b: 0.14, a: effectiveAlpha)

            let border = LKRGBAColor(r: 1.0, g: 1.0, b: 1.0, a: direction == .outgoing ? 0.22 : 0.16)

            return LKChatBubbleMaterial(
                textColor: ink,
                secondaryTextColor: secondaryInk,
                glassTintColor: tint,
                borderColor: border,
                borderWidth: LKDesignTokens.hairlineBorderWidth,
                shadowOpacity: 0.22,
                useClearGlassStyle: optics.useClearGlassStyle
            )
        }
    }

    public static func secondaryPillStyle(
        appearance: ResolvedInterfaceStyle,
        backdropLuminance: Double,
        reduceTransparency: Bool = false,
        globalTransparency: Double = GlobalGlassMaterialSettings.default.transparency
    ) -> LKSecondaryPillMaterial {
        let isUltraBright = min(max(backdropLuminance, 0.0), 1.0) >= 0.72
        switch appearance {
        case .light:
            let rawBase = reduceTransparency ? 0.86 : (isUltraBright ? 0.64 : 0.48)
            let alpha = LKGlobalGlassMaterialCurve.modulateChatOpacity(
                baseAlpha: rawBase,
                globalTransparency: globalTransparency,
                minimumFloor: 0.36,
                maximumCeiling: 0.88,
                reduceTransparency: reduceTransparency
            )
            return LKSecondaryPillMaterial(
                textColor: LKRGBAColor(hex: 0x1E2228, alpha: 0.92),
                iconColor: LKRGBAColor(hex: 0x2F353F, alpha: 0.86),
                glassTintColor: LKRGBAColor(r: 0.97, g: 0.98, b: 1.0, a: alpha),
                borderColor: isUltraBright
                    ? LKRGBAColor(r: 0.0, g: 0.0, b: 0.0, a: 0.12)
                    : LKRGBAColor(r: 1.0, g: 1.0, b: 1.0, a: 0.55),
                borderWidth: LKDesignTokens.hairlineBorderWidth
            )
        case .dark:
            let rawBase = reduceTransparency ? 0.84 : 0.44
            let alpha = LKGlobalGlassMaterialCurve.modulateChatOpacity(
                baseAlpha: rawBase,
                globalTransparency: globalTransparency,
                minimumFloor: 0.32,
                maximumCeiling: 0.86,
                reduceTransparency: reduceTransparency
            )
            return LKSecondaryPillMaterial(
                textColor: LKRGBAColor(hex: 0xEBEEF5, alpha: 0.92),
                iconColor: LKRGBAColor(hex: 0xCFD7E4, alpha: 0.86),
                glassTintColor: LKRGBAColor(r: 0.12, g: 0.13, b: 0.16, a: alpha),
                borderColor: LKRGBAColor(r: 1.0, g: 1.0, b: 1.0, a: 0.16),
                borderWidth: LKDesignTokens.hairlineBorderWidth
            )
        }
    }
}
