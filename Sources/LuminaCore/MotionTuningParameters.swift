import Foundation

/// M1 Initial Tuning Parameters.
/// NOTE: All timing and geometry defaults below are M1 initial tuning values to be calibrated
/// side-by-side on device against reference motion feel; they are NOT claimed as finalized measurements.
public struct MotionTuningParameters: Codable, Equatable, Sendable {
    // MARK: - Notification Morph Timings (seconds, M1 initial tuning defaults)
    public var popInDuration: TimeInterval
    /// Underdamped spring damping ratio on banner arrival (0.50 bouncy ... 0.90 crisp; M1 default 0.68).
    public var popInSpringDamping: Double
    public var sameConversationCollapseDuration: TimeInterval
    public var sameConversationRebloomDuration: TimeInterval
    public var dismissDuration: TimeInterval
    /// Default auto-dismiss duration: 5.0s (clamped to 2.0...10.0s, live-tunable in Demo).
    public var autoDismissDuration: TimeInterval
    /// Minimum readable dwell before switching to a queued different conversation (M1 initial default: 2.2s).
    public var minReadableDwell: TimeInterval
    /// Expiration TTL for queued notifications while waiting or suspended (M1 initial default: 15.0s).
    public var queueTTL: TimeInterval
    public var maxQueuedConversations: Int
    /// Delay after exiting floating chat to a safe allowlist scene before resuming head item (M1 initial default: 0.25s).
    public var chatExitResumeDelay: TimeInterval

    // MARK: - Notification Geometry (points, M1 initial tuning defaults)
    public var bannerHorizontalInset: Double
    public var bannerTopGapBelowSafeArea: Double
    public var bannerCornerRadius: Double
    public var bannerMinHeight: Double
    public var bannerMaxHeight: Double
    public var avatarFinalSize: Double
    public var avatarCornerRadius: Double

    // MARK: - Floating Chat Window & Pull-Down Dismiss Thresholds (M1 initial tuning defaults)
    public var floatingChatCornerRadius: Double
    public var pullDownCommitProgress: Double
    public var pullDownCommitVelocity: Double
    public var pullDownMinScale: Double

    // MARK: - Button Press Tier 2 Fallback Timings & Geometry (M1 initial tuning defaults)
    public var pressSwellScaleCircle: Double
    public var pressSwellScalePill: Double
    public var pressDownDuration: TimeInterval
    public var pressReleaseDuration: TimeInterval
    public var pressReleaseDamping: Double

    public static let m1InitialDefaults = MotionTuningParameters(
        popInDuration: 0.62,
        popInSpringDamping: 0.60,
        sameConversationCollapseDuration: 0.12,
        sameConversationRebloomDuration: 0.60,
        dismissDuration: 0.14,
        autoDismissDuration: 5.0,
        minReadableDwell: 2.2,
        queueTTL: 15.0,
        maxQueuedConversations: 3,
        chatExitResumeDelay: 0.25,
        bannerHorizontalInset: 10.0,
        bannerTopGapBelowSafeArea: 2.0,
        bannerCornerRadius: 27.0,
        bannerMinHeight: 76.0,
        bannerMaxHeight: 86.0,
        avatarFinalSize: 46.0,
        avatarCornerRadius: 12.0,
        floatingChatCornerRadius: 32.0,
        pullDownCommitProgress: 0.28,
        pullDownCommitVelocity: 600.0,
        pullDownMinScale: 0.82,
        pressSwellScaleCircle: 1.35,
        pressSwellScalePill: 1.12,
        pressDownDuration: 0.13,
        pressReleaseDuration: 0.25,
        pressReleaseDamping: 0.72
    )

    public init(
        popInDuration: TimeInterval = 0.62,
        popInSpringDamping: Double = 0.60,
        sameConversationCollapseDuration: TimeInterval = 0.12,
        sameConversationRebloomDuration: TimeInterval = 0.60,
        dismissDuration: TimeInterval = 0.14,
        autoDismissDuration: TimeInterval = 5.0,
        minReadableDwell: TimeInterval = 2.2,
        queueTTL: TimeInterval = 15.0,
        maxQueuedConversations: Int = 3,
        chatExitResumeDelay: TimeInterval = 0.25,
        bannerHorizontalInset: Double = 10.0,
        bannerTopGapBelowSafeArea: Double = 2.0,
        bannerCornerRadius: Double = 27.0,
        bannerMinHeight: Double = 76.0,
        bannerMaxHeight: Double = 86.0,
        avatarFinalSize: Double = 46.0,
        avatarCornerRadius: Double = 12.0,
        floatingChatCornerRadius: Double = 32.0,
        pullDownCommitProgress: Double = 0.28,
        pullDownCommitVelocity: Double = 600.0,
        pullDownMinScale: Double = 0.82,
        pressSwellScaleCircle: Double = 1.35,
        pressSwellScalePill: Double = 1.12,
        pressDownDuration: TimeInterval = 0.13,
        pressReleaseDuration: TimeInterval = 0.25,
        pressReleaseDamping: Double = 0.72
    ) {
        self.popInDuration = popInDuration
        self.popInSpringDamping = popInSpringDamping
        self.sameConversationCollapseDuration = sameConversationCollapseDuration
        self.sameConversationRebloomDuration = sameConversationRebloomDuration
        self.dismissDuration = dismissDuration
        self.autoDismissDuration = autoDismissDuration
        self.minReadableDwell = minReadableDwell
        self.queueTTL = queueTTL
        self.maxQueuedConversations = maxQueuedConversations
        self.chatExitResumeDelay = chatExitResumeDelay
        self.bannerHorizontalInset = bannerHorizontalInset
        self.bannerTopGapBelowSafeArea = bannerTopGapBelowSafeArea
        self.bannerCornerRadius = bannerCornerRadius
        self.bannerMinHeight = bannerMinHeight
        self.bannerMaxHeight = bannerMaxHeight
        self.avatarFinalSize = avatarFinalSize
        self.avatarCornerRadius = avatarCornerRadius
        self.floatingChatCornerRadius = floatingChatCornerRadius
        self.pullDownCommitProgress = pullDownCommitProgress
        self.pullDownCommitVelocity = pullDownCommitVelocity
        self.pullDownMinScale = pullDownMinScale
        self.pressSwellScaleCircle = pressSwellScaleCircle
        self.pressSwellScalePill = pressSwellScalePill
        self.pressDownDuration = pressDownDuration
        self.pressReleaseDuration = pressReleaseDuration
        self.pressReleaseDamping = pressReleaseDamping
    }

    /// Decoupled dual-spring profile matching iOS 27 native notification cadence:
    /// - Fast vertical drop & height stretch (`verticalPopInDuration`, `verticalPopInBounce`) overshoots first.
    /// - Slightly slower horizontal unfurl (`horizontalPopInDuration`, `horizontalPopInBounce`) blooms wide with gentle settle.
    public var verticalPopInDuration: TimeInterval {
        max(0.20, clamped().popInDuration * 0.80)
    }

    public var horizontalPopInDuration: TimeInterval {
        max(0.24, clamped().popInDuration * 1.06)
    }

    public var verticalPopInBounce: Double {
        min(max(1.0 - clamped().popInSpringDamping, 0.05), 0.50)
    }

    public var horizontalPopInBounce: Double {
        min(max(verticalPopInBounce * 0.75, 0.03), 0.38)
    }

    public func clamped() -> MotionTuningParameters {
        var copy = self
        copy.popInDuration = min(max(popInDuration, 0.20), 1.20)
        copy.popInSpringDamping = min(max(popInSpringDamping, 0.50), 0.92)
        copy.sameConversationCollapseDuration = min(max(sameConversationCollapseDuration, 0.08), 0.40)
        copy.sameConversationRebloomDuration = min(max(sameConversationRebloomDuration, 0.20), 1.20)
        copy.dismissDuration = min(max(dismissDuration, 0.10), 0.50)
        copy.autoDismissDuration = min(
            max(autoDismissDuration, DMNotificationSettings.minAutoDismissSeconds),
            DMNotificationSettings.maxAutoDismissSeconds
        )
        copy.minReadableDwell = min(max(minReadableDwell, 0.5), 8.0)
        copy.queueTTL = min(max(queueTTL, 3.0), 60.0)
        copy.maxQueuedConversations = min(max(maxQueuedConversations, 1), 10)
        copy.chatExitResumeDelay = min(max(chatExitResumeDelay, 0.05), 1.5)
        copy.bannerTopGapBelowSafeArea = min(max(bannerTopGapBelowSafeArea, 0.0), 20.0)
        copy.bannerCornerRadius = min(max(bannerCornerRadius, 14.0), 36.0)
        copy.pressSwellScaleCircle = min(max(pressSwellScaleCircle, 1.05), 1.60)
        copy.pressSwellScalePill = min(max(pressSwellScalePill, 1.03), 1.30)
        copy.pullDownCommitProgress = min(max(pullDownCommitProgress, 0.12), 0.60)
        copy.pullDownCommitVelocity = min(max(pullDownCommitVelocity, 200.0), 1800.0)
        copy.pullDownMinScale = min(max(pullDownMinScale, 0.65), 0.95)
        return copy
    }
}
