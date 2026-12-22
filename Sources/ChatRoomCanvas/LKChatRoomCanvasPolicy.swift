import Foundation
import CoreGraphics
import LuminaCore
import LKGlassKit

/// Pure-Swift gating policy for M4 `ChatRoomCanvas`.
/// Strictly activates ONLY inside `.chatRoom` (never `.messages` or root tabs).
public enum LKChatRoomCanvasPolicy {
    public static func shouldActivate(
        masterEnabled: Bool,
        chatRoomCanvasEnabled: Bool,
        scope: SceneScope
    ) -> Bool {
        masterEnabled && chatRoomCanvasEnabled && scope == .chatRoom
    }
}

/// Pure-Swift filters protecting chat composers, send buttons, avatars, media thumbnails,
/// stickers, and keyboards from being cleared or restyled during transparentization.
public enum LKChatRoomElementFilter {
    public static let maxTopHeaderHeight: CGFloat = 136
    public static let maxTopHeaderMinY: CGFloat = 88
    public static let minChromeWidthRatio: CGFloat = 0.78

    /// Never clears anything sitting in a bottom composer band containing text inputs.
    public static func isClearableTopChrome(
        frameInWindow: CGRect,
        windowBounds: CGRect,
        hasScrollContent: Bool,
        containsTextInput: Bool,
        isWindow: Bool
    ) -> Bool {
        guard !isWindow, !hasScrollContent, !containsTextInput,
              windowBounds.width > 0, windowBounds.height > 0,
              frameInWindow.height > 0, frameInWindow.height <= maxTopHeaderHeight,
              frameInWindow.minY >= -2, frameInWindow.minY <= maxTopHeaderMinY,
              frameInWindow.width >= windowBounds.width * minChromeWidthRatio else {
            return false
        }
        return true
    }

    /// Returns `true` strictly for wide, non-interactive structural wrappers inside a chat cell
    /// (preserving avatars, bubbles smaller than row width, images, stickers, labels, and buttons).
    public static func isClearableCellWrapper(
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
        if minDim <= 64 && cornerRadius >= minDim * 0.35 {
            return false
        }
        // Only clear full-row background wrappers, never narrow message bubbles!
        return frameInCell.width >= cellBounds.width * 0.88
            && frameInCell.height >= cellBounds.height * 0.72
    }
}

/// Pure-Swift input classification for fail-closed foreground DM notification suppression.
public enum LKHostInputClassifier {
    private static let searchTokens = ["搜索", "search", "查找", "搜一搜"]
    private static let sensitiveTokens = ["密码", "验证码", "口令", "password", "passcode", "otp", "pin", "code", "cvv", "银行卡"]
    private static let commentTokens = ["评论", "说点什么", "comment", "reply", "发条友善"]

    public static func classify(
        isEditingText: Bool,
        isSecureTextEntry: Bool,
        contentTypeToken: String?,
        placeholder: String?,
        accessibilityLabel: String?,
        scope: SceneScope
    ) -> ActiveInputClassification {
        guard isEditingText else { return .none }
        if isSecureTextEntry { return .secureTextEntry }

        let loweredType = (contentTypeToken ?? "").lowercased()
        if loweredType.contains("password") || loweredType.contains("onetimecode") || loweredType.contains("creditcard") {
            return .passwordOrOTP
        }

        let combined = "\(placeholder ?? "") \(accessibilityLabel ?? "")".lowercased()
        if sensitiveTokens.contains(where: { combined.contains($0) }) {
            return .passwordOrOTP
        }
        if searchTokens.contains(where: { combined.contains($0) }) {
            return .searchField
        }
        if scope == .chatRoom {
            return .normalChatComposer
        }
        if commentTokens.contains(where: { combined.contains($0) }) {
            return .normalCommentComposer
        }
        return .ambiguous
    }
}

/// Pure-Swift unread badge delta detector that waits for a settled cold-launch baseline
/// before ever emitting a silent DM pulse (zero duplicate/spurious launch banners).
public struct LKDMUnreadDeltaDetector: Equatable, Sendable {
    public private(set) var hasSettledBaseline: Bool = false
    public private(set) var lastObservedCount: Int = 0

    public init() {}

    /// Feeds the latest observed unread count. Returns the positive delta (> 0) only after
    /// the initial baseline has been recorded and the count strictly increases.
    public mutating func observe(count: Int) -> Int? {
        let clamped = max(0, count)
        guard hasSettledBaseline else {
            hasSettledBaseline = true
            lastObservedCount = clamped
            return nil
        }
        let delta = clamped - lastObservedCount
        lastObservedCount = clamped
        return delta > 0 ? delta : nil
    }

    public mutating func reset() {
        hasSettledBaseline = false
        lastObservedCount = 0
    }
}
