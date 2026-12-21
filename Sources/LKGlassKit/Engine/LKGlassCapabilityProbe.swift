import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Strict XOR interaction tier: NEVER run native glass interaction and custom Tier 2 animation simultaneously.
public enum LKGlassInteractionTier: String, Codable, Equatable, Sendable {
    case nativeTier1
    case fallbackTier2
}

public enum LKGlassCapabilityProbe {
    /// Resolves whether to use Tier 1 Native Liquid Glass or Tier 2 Fallback.
    /// Locked rule (#9): When Reduce Transparency is enabled and native glass is available & healthy,
    /// stay on `.nativeTier1` and adjust material tint density — NEVER force Tier 2 solely due to Reduce Transparency.
    public static func resolveTier(
        nativeAvailable: Bool,
        samplingHealthy: Bool,
        forceFallback: Bool,
        reduceTransparency: Bool
    ) -> LKGlassInteractionTier {
        _ = reduceTransparency // Explicitly does NOT trigger Tier 2 downgrade.
        if nativeAvailable && samplingHealthy && !forceFallback {
            return .nativeTier1
        }
        return .fallbackTier2
    }

    public static var isRuntimeNativeGlassSupported: Bool {
        #if canImport(UIKit)
        if #available(iOS 26.0, *) {
            return true
        }
        return false
        #else
        return false
        #endif
    }

    #if canImport(UIKit)
    @MainActor
    public static func currentTier(
        samplingHealthy: Bool = true,
        forceFallback: Bool = false
    ) -> LKGlassInteractionTier {
        resolveTier(
            nativeAvailable: isRuntimeNativeGlassSupported,
            samplingHealthy: samplingHealthy,
            forceFallback: forceFallback,
            reduceTransparency: UIAccessibility.isReduceTransparencyEnabled
        )
    }
    #endif
}
