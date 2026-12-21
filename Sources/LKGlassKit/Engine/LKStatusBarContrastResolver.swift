import Foundation
import LuminaCore
#if canImport(UIKit)
import UIKit
#endif

public enum LKStatusBarPolarity: String, Equatable, Sendable {
    case darkContent
    case lightContent

    #if canImport(UIKit)
    public var uiStatusBarStyle: UIStatusBarStyle {
        switch self {
        case .darkContent:
            return .darkContent
        case .lightContent:
            return .lightContent
        }
    }
    #endif
}

public struct LKStatusBarContrastResolution: Equatable, Sendable {
    public let polarity: LKStatusBarPolarity
    public let needsTopProtectiveScrim: Bool
    public let recommendedScrimAlpha: Double

    public init(
        polarity: LKStatusBarPolarity,
        needsTopProtectiveScrim: Bool,
        recommendedScrimAlpha: Double
    ) {
        self.polarity = polarity
        self.needsTopProtectiveScrim = needsTopProtectiveScrim
        self.recommendedScrimAlpha = recommendedScrimAlpha
    }
}

/// Ensures status bar icons and top navigation chrome remain legible across bright and dark wallpapers.
public enum LKStatusBarContrastResolver {
    public static func resolve(
        appearance: ResolvedInterfaceStyle,
        topLuminance: Double,
        isChatRoom: Bool = true
    ) -> LKStatusBarContrastResolution {
        let clamped = min(max(topLuminance, 0.0), 1.0)
        switch appearance {
        case .light:
            if clamped >= 0.48 {
                return LKStatusBarContrastResolution(
                    polarity: .darkContent,
                    needsTopProtectiveScrim: false,
                    recommendedScrimAlpha: 0.0
                )
            } else {
                return LKStatusBarContrastResolution(
                    polarity: isChatRoom ? .darkContent : .lightContent,
                    needsTopProtectiveScrim: isChatRoom,
                    recommendedScrimAlpha: isChatRoom ? 0.24 : 0.0
                )
            }

        case .dark:
            if clamped >= 0.72 {
                // Bright wallpaper under Dark Mode: add gentle top scrim so white status icons stay legible.
                return LKStatusBarContrastResolution(
                    polarity: .lightContent,
                    needsTopProtectiveScrim: true,
                    recommendedScrimAlpha: 0.34
                )
            } else {
                return LKStatusBarContrastResolution(
                    polarity: .lightContent,
                    needsTopProtectiveScrim: false,
                    recommendedScrimAlpha: 0.0
                )
            }
        }
    }
}
