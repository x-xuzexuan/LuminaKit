import UIKit
import LKGlassKit

/// Async, memory-safe local wallpaper storage for LuminaMotionDemo.
/// Downsamples photos off the main thread via `ImageIO` (`LKImageDownsampler`) so 12MP–48MP photos
/// never freeze the UI or bloat host RAM, and marks persisted files `isExcludedFromBackup = true`.
public enum DemoWallpaperStorage {
    private static func storageURL() -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("LuminaDemo", isDirectory: true)
            .appendingPathComponent("demo_wallpaper.jpg")
    }

    /// Downsamples raw picked image data off the main thread and persists a compact JPEG copy.
    public static func importAndPersist(
        data: Data,
        maxPixelDimension: CGFloat = 2048
    ) async -> UIImage? {
        await Task.detached(priority: .userInitiated) {
            guard let image = LKImageDownsampler.downsample(data: data, maxPixelDimension: maxPixelDimension) else {
                return nil
            }
            if let url = storageURL(),
               let jpeg = image.jpegData(compressionQuality: 0.86) {
                try? FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try? jpeg.write(to: url, options: .atomic)
                var resourceURL = url
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try? resourceURL.setResourceValues(values)
            }
            return image
        }.value
    }

    /// Loads any previously persisted demo wallpaper off the main thread.
    public static func loadSaved(maxPixelDimension: CGFloat = 2048) async -> UIImage? {
        await Task.detached(priority: .utility) {
            guard let url = storageURL(),
                  let data = try? Data(contentsOf: url) else {
                return nil
            }
            return LKImageDownsampler.downsample(data: data, maxPixelDimension: maxPixelDimension)
        }.value
    }

    public static func clearSaved() {
        guard let url = storageURL() else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
