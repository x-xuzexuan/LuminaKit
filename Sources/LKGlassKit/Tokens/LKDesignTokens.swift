import Foundation
#if canImport(UIKit)
import UIKit
#endif

public enum LKDesignTokens {
    // MARK: - Radii (points)
    public static let dockCornerRadius: Double = 30.0
    public static let groupCardCornerRadius: Double = 24.0
    /// M1 initial tuning default; overrideable via MotionTuningParameters.
    public static let bannerCornerRadius: Double = 27.0
    public static let floatingChatCornerRadius: Double = 32.0
    public static let chatBubbleCornerRadius: Double = 18.0
    public static let secondaryPillCornerRadius: Double = 14.0
    public static let mediaThumbnailCornerRadius: Double = 14.0
    public static let avatarSquircleCornerRadius: Double = 12.0

    // MARK: - Control Dimensions (points)
    public static let circleButtonSmall: Double = 36.0
    public static let circleButtonStandard: Double = 40.0
    public static let circleButtonLarge: Double = 44.0
    public static let dockSearchCircle: Double = 54.0
    public static let dockBarHeight: Double = 62.0

    // MARK: - Stroke & Specular Metrics
    public static let hairlineBorderWidth: Double = 0.5
    public static let prominentBorderWidth: Double = 0.75

    // MARK: - Solid Unread Badge (NEVER glass)
    public static let solidRedBadgeHex: UInt32 = 0xFF3B30

    #if canImport(UIKit)
    public static var solidRedBadgeUIColor: UIColor {
        UIColor(red: 1.0, green: 59.0 / 255.0, blue: 48.0 / 255.0, alpha: 1.0)
    }
    #endif
}
