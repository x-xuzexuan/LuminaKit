import Foundation
import LuminaCore

/// Pure-Foundation pull-down dismiss geometry & title fallback rules (100% unit-testable).
public enum FloatingChatDismissCalculator {
    public static func progress(translationY: Double, travelDistance: Double = 260.0) -> Double {
        guard travelDistance > 0 else { return 0 }
        return min(max(translationY / travelDistance, 0.0), 1.0)
    }

    public static func shouldCommitDismiss(
        progress: Double,
        velocityY: Double,
        tuning: MotionTuningParameters = .m1InitialDefaults
    ) -> Bool {
        let clamped = tuning.clamped()
        return progress > clamped.pullDownCommitProgress || velocityY > clamped.pullDownCommitVelocity
    }

    public static func interpolatedScale(
        progress: Double,
        tuning: MotionTuningParameters = .m1InitialDefaults
    ) -> Double {
        let p = min(max(progress, 0.0), 1.0)
        let minScale = tuning.clamped().pullDownMinScale
        return 1.0 - (1.0 - minScale) * p
    }

    public static func interpolatedVeilAlpha(progress: Double) -> Double {
        let p = min(max(progress, 0.0), 1.0)
        return max(0.0, 1.0 - p * 0.92)
    }

    /// 4-level non-empty peer title fallback so the navigation title capsule is NEVER blank.
    public static func resolvedPeerTitle(
        remark: String?,
        nickname: String?,
        groupName: String?,
        fallback: String = "聊天"
    ) -> String {
        for candidate in [remark, nickname, groupName] {
            if let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
               !trimmed.isEmpty {
                return trimmed
            }
        }
        return fallback
    }
}
