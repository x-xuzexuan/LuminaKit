#if canImport(UIKit)
import UIKit
import LuminaCore
import LKGlassKit

/// Persistent sandboxed user photo wallpaper storage shared by `LKBackdropManager` (5 host pages)
/// and `LuminaSettingsViewController` (live scrollable Personal Profile preview).
///
/// - Stored strictly inside the app sandbox (`Application Support/LuminaKit/wallpaper.jpg`) with `isExcludedFromBackup = true`.
/// - All image downsampling & disk I/O run off `@MainActor` via `LKImageDownsampler` (`ImageIO`) to avoid 48MP memory spikes.
@MainActor
public final class LKWallpaperStore {
    public static let shared = LKWallpaperStore()
    public static let didChangeNotification = Notification.Name("com.luminakit.customWallpaperDidChange")

    private let fileURL: URL
    public private(set) var currentImage: UIImage?
    public private(set) var sampledZones: ZoneLuminanceSnapshot?
    private var hasAttemptedInitialLoad = false

    public init(directoryURL: URL? = nil) {
        let baseDir: URL
        if let directoryURL {
            baseDir = directoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            baseDir = appSupport.appendingPathComponent("LuminaKit", isDirectory: true)
        }
        self.fileURL = baseDir.appendingPathComponent("wallpaper.jpg")
    }

    public var hasWallpaper: Bool {
        currentImage != nil
    }

    /// Loads any previously saved wallpaper from sandbox once on launch (off-main-thread decoding).
    public func loadSavedIfNeeded(maxPixelDimension: CGFloat = 2048) async -> UIImage? {
        if hasAttemptedInitialLoad {
            return currentImage
        }
        hasAttemptedInitialLoad = true
        let url = fileURL
        let result: (UIImage, ZoneLuminanceSnapshot)? = await Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: url),
                  let image = LKImageDownsampler.downsample(data: data, maxPixelDimension: maxPixelDimension) else {
                return nil
            }
            let zones = LKImageDownsampler.sampleLuminanceZones(from: image)
            return (image, zones)
        }.value

        if let (img, zones) = result {
            currentImage = img
            sampledZones = zones
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
            return img
        }
        return nil
    }

    /// Imports user-picked photo data from `PHPickerViewController`, downsamples off-main-thread,
    /// persists to sandbox (`isExcludedFromBackup = true`), and broadcasts update.
    @discardableResult
    public func importPhoto(data: Data, maxPixelDimension: CGFloat = 2048) async -> UIImage? {
        let url = fileURL
        let result: (UIImage, ZoneLuminanceSnapshot)? = await Task.detached(priority: .userInitiated) {
            guard let image = LKImageDownsampler.downsample(data: data, maxPixelDimension: maxPixelDimension) else {
                return nil
            }
            let zones = LKImageDownsampler.sampleLuminanceZones(from: image)
            let dir = url.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if let jpeg = image.jpegData(compressionQuality: 0.88) {
                try? jpeg.write(to: url, options: .atomic)
                var mutableURL = url
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try? mutableURL.setResourceValues(values)
            }
            return (image, zones)
        }.value

        guard let (img, zones) = result else { return nil }
        hasAttemptedInitialLoad = true
        currentImage = img
        sampledZones = zones
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        return img
    }

    /// Removes persisted wallpaper and immediately restores host/default backdrop across all pages.
    public func clearWallpaper() {
        currentImage = nil
        sampledZones = nil
        hasAttemptedInitialLoad = true
        let url = fileURL
        Task.detached(priority: .utility) {
            try? FileManager.default.removeItem(at: url)
        }
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }
}
#endif
