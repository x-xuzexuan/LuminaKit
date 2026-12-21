import Foundation
import LuminaCore
import LuminaEntryObjC
import os

@MainActor
@objc(LKBootstrap)
public final class LuminaKitBootstrap: NSObject {
    private static let logger = Logger(subsystem: "com.luminakit", category: "Bootstrap")
    private static var hasBootstrapped = false

    @objc public static func bootstrap() {
        guard !hasBootstrapped else { return }
        hasBootstrapped = true
        logger.info(
            "LuminaKit \(LuminaVersion.semanticVersion, privacy: .public) [\(LuminaVersion.milestoneTag, privacy: .public)] ready (entryLoaded=\(LuminaKitEntryDidLoad(), privacy: .public), hostHooks=disabled)"
        )
    }
}
