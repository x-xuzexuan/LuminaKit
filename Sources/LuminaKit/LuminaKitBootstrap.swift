import Foundation
import LuminaCore
import LuminaEntryObjC
import os
#if canImport(UIKit)
import HostBridge
#endif

@MainActor
@objc(LKBootstrap)
public final class LuminaKitBootstrap: NSObject {
    private static let logger = Logger(subsystem: "com.luminakit", category: "Bootstrap")
    private static var hasBootstrapped = false

    @objc public static func bootstrap() {
        guard !hasBootstrapped else { return }
        hasBootstrapped = true

        #if canImport(UIKit)
        let hostEligible = LKHostLifecycleObserver.isSafeToActivateInCurrentProcess
        if hostEligible {
            LKHostCoordinator.shared.start()
        }
        logger.info(
            "LuminaKit \(LuminaVersion.semanticVersion, privacy: .public) [\(LuminaVersion.milestoneTag, privacy: .public)] ready (entryLoaded=\(LuminaKitEntryDidLoad(), privacy: .public), hostActive=\(hostEligible, privacy: .public))"
        )
        #else
        logger.info(
            "LuminaKit \(LuminaVersion.semanticVersion, privacy: .public) [\(LuminaVersion.milestoneTag, privacy: .public)] ready (non-UIKit host)"
        )
        #endif
    }
}
