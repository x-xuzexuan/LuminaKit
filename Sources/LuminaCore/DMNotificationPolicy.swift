import Foundation

public enum ForegroundSafeScene: String, Codable, Equatable, Sendable {
    case homeFeedPortrait
    case messagesList
    case profileSelf
    case normalChatRoom
    case normalCommentSheet
    case unknown
}

public enum ActiveInputClassification: String, Codable, Equatable, Sendable {
    case none
    case normalChatComposer
    case normalCommentComposer
    case passwordOrOTP
    case searchField
    case secureTextEntry
    case ambiguous
}

public enum HardSuppressedOverlay: String, Codable, Equatable, Hashable, Sendable {
    case loginOrAuth
    case verificationOrOTP
    case faceVerification
    case paymentOrCheckout
    case orderConfirmation
    case inAppPurchase
    case systemPermissionPrompt
}

public enum DefaultSuppressedState: String, Codable, Equatable, Hashable, Sendable {
    case liveStreaming
    case cameraOrRecordingOrEditing
    case systemAlertOrActionOrShareSheet
    case landscapeFullscreenVideo
}

public struct DMNotificationContext: Equatable, Sendable {
    public var isAppForeground: Bool
    public var safeScene: ForegroundSafeScene
    public var activeConversationID: String?
    public var isFloatingChatWindowOpen: Bool
    public var inputClassification: ActiveInputClassification
    public var activeHardOverlays: Set<HardSuppressedOverlay>
    public var activeDefaultSuppressedStates: Set<DefaultSuppressedState>
    public var hasUnrecognizedModalPresented: Bool

    public init(
        isAppForeground: Bool = true,
        safeScene: ForegroundSafeScene = .unknown,
        activeConversationID: String? = nil,
        isFloatingChatWindowOpen: Bool = false,
        inputClassification: ActiveInputClassification = .none,
        activeHardOverlays: Set<HardSuppressedOverlay> = [],
        activeDefaultSuppressedStates: Set<DefaultSuppressedState> = [],
        hasUnrecognizedModalPresented: Bool = false
    ) {
        self.isAppForeground = isAppForeground
        self.safeScene = safeScene
        self.activeConversationID = activeConversationID
        self.isFloatingChatWindowOpen = isFloatingChatWindowOpen
        self.inputClassification = inputClassification
        self.activeHardOverlays = activeHardOverlays
        self.activeDefaultSuppressedStates = activeDefaultSuppressedStates
        self.hasUnrecognizedModalPresented = hasUnrecognizedModalPresented
    }
}

public enum DMSuppressionReason: String, Codable, Equatable, Sendable {
    case featureDisabled
    case appNotForeground
    case floatingChatWindowOpen
    case sameConversationActive
    case hardSecurityOverlay
    case unrecognizedModalFailClosed
    case unknownSceneFailClosed
    case sensitiveOrSearchInput
    case ambiguousInputFailClosed
    case normalTypingDisabledByUser
    case liveOrCameraActive
    case systemSheetOrAlert
    case landscapeFullscreenVideo
}

public enum DMNotificationDecision: Equatable, Sendable {
    case allow(stealsFocus: Bool)
    case suppress(reason: DMSuppressionReason)
}

/// Strict allowlist + fail-closed foreground suppression evaluator.
public enum DMNotificationPolicy {
    public static func evaluate(
        context: DMNotificationContext,
        incomingConversationID: String,
        config: DMNotificationSettings
    ) -> DMNotificationDecision {
        guard config.enabled else {
            return .suppress(reason: .featureDisabled)
        }
        guard context.isAppForeground else {
            return .suppress(reason: .appNotForeground)
        }
        if context.isFloatingChatWindowOpen {
            return .suppress(reason: .floatingChatWindowOpen)
        }
        if !context.activeHardOverlays.isEmpty {
            return .suppress(reason: .hardSecurityOverlay)
        }
        if context.hasUnrecognizedModalPresented {
            return .suppress(reason: .unrecognizedModalFailClosed)
        }
        if context.activeDefaultSuppressedStates.contains(.systemAlertOrActionOrShareSheet) {
            return .suppress(reason: .systemSheetOrAlert)
        }
        if config.suppressDuringLiveAndCamera && (
            context.activeDefaultSuppressedStates.contains(.liveStreaming) ||
            context.activeDefaultSuppressedStates.contains(.cameraOrRecordingOrEditing)
        ) {
            return .suppress(reason: .liveOrCameraActive)
        }
        if config.suppressDuringLandscapeVideo &&
            context.activeDefaultSuppressedStates.contains(.landscapeFullscreenVideo) {
            return .suppress(reason: .landscapeFullscreenVideo)
        }

        // Strict allowlist gate: unknown scenes fail closed.
        switch context.safeScene {
        case .unknown:
            return .suppress(reason: .unknownSceneFailClosed)
        case .homeFeedPortrait, .messagesList, .profileSelf, .normalChatRoom, .normalCommentSheet:
            break
        }

        // Never pop duplicate notification for the conversation currently open.
        if context.safeScene == .normalChatRoom,
           let activeID = context.activeConversationID,
           activeID == incomingConversationID {
            return .suppress(reason: .sameConversationActive)
        }

        // Input classification: allow non-focus banner only for verified normal chat/comment composers.
        switch context.inputClassification {
        case .none:
            return .allow(stealsFocus: false)
        case .normalChatComposer, .normalCommentComposer:
            guard config.allowNonFocusBannerWhileNormalTyping else {
                return .suppress(reason: .normalTypingDisabledByUser)
            }
            return .allow(stealsFocus: false)
        case .passwordOrOTP, .searchField, .secureTextEntry:
            return .suppress(reason: .sensitiveOrSearchInput)
        case .ambiguous:
            return .suppress(reason: .ambiguousInputFailClosed)
        }
    }

    /// Checks whether the current foreground context is a confirmed safe allowlist scene
    /// eligible to resume a suspended head notification after closing the floating chat window.
    public static func isSafeAllowlistScene(
        _ context: DMNotificationContext,
        config: DMNotificationSettings
    ) -> Bool {
        let probe = evaluate(
            context: context,
            incomingConversationID: "__lumina_allowlist_probe__",
            config: config
        )
        if case .allow = probe {
            return true
        }
        return false
    }
}
