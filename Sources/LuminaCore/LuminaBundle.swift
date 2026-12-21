import Foundation

private final class LuminaBundleAnchor {}

/// Safe resource bundle locator for `LuminaKitResources.bundle`.
/// Never force-unwraps and degrades cleanly if the resource bundle is absent.
public enum LuminaBundle {
    public static let bundleName = "LuminaKitResources"
    public static let bundleExtension = "bundle"

    public static func locateResourceBundle(
        mainBundle: Bundle = .main,
        extraSearchDirectories: [URL] = []
    ) -> Bundle? {
        if let mainURL = mainBundle.url(forResource: bundleName, withExtension: bundleExtension),
           let bundle = Bundle(url: mainURL) {
            return bundle
        }

        let anchorBundle = Bundle(for: LuminaBundleAnchor.self)
        if let anchorURL = anchorBundle.url(forResource: bundleName, withExtension: bundleExtension),
           let bundle = Bundle(url: anchorURL) {
            return bundle
        }

        let siblingURL = anchorBundle.bundleURL
            .deletingLastPathComponent()
            .appendingPathComponent("\(bundleName).\(bundleExtension)")
        if let bundle = Bundle(url: siblingURL) {
            return bundle
        }

        for dir in extraSearchDirectories {
            let candidate = dir.appendingPathComponent("\(bundleName).\(bundleExtension)")
            if let bundle = Bundle(url: candidate) {
                return bundle
            }
        }

        return nil
    }
}
