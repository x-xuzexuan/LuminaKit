#if canImport(UIKit)
import UIKit
import ImageIO
import LuminaCore

/// Memory-safe wallpaper decoder & per-zone WCAG luminance sampler shared by LuminaMotionDemo
/// and M2+ `CustomBackdrop` (5-page user photo wallpapers).
/// Uses `ImageIO` thumbnail decoding (`CGImageSourceCreateThumbnailAtIndex`) so 12MP–48MP photos
/// never inflate into 50–180 MB uncompressed bitmaps in host memory.
public enum LKImageDownsampler {
    /// Decodes image data directly to at most `maxPixelDimension` on the longest edge, respecting EXIF orientation.
    public static func downsample(data: Data, maxPixelDimension: CGFloat = 2048) -> UIImage? {
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            return UIImage(data: data)
        }
        let downsampleOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(256, Int(maxPixelDimension.rounded())),
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, downsampleOptions as CFDictionary) else {
            return UIImage(data: data)
        }
        return UIImage(cgImage: cgImage)
    }

    /// Downsamples an image into an 18x36 RGBA8 grid to compute real per-zone WCAG relative luminance
    /// (`topChromeZone`, `middleContentZone`, `bottomDockZone`) in <1ms on wallpaper change only.
    public static func sampleLuminanceZones(from image: UIImage) -> ZoneLuminanceSnapshot {
        guard let cgImage = image.cgImage else {
            return ZoneLuminanceSnapshot.uniform(0.45)
        }
        let width = 18
        let height = 36
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        guard let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return ZoneLuminanceSnapshot.uniform(0.45)
        }

        ctx.interpolationQuality = .low
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        func averageLuminance(rowRange: Range<Int>) -> Double {
            var sum = 0.0
            var count = 0
            for y in rowRange {
                for x in 0..<width {
                    let offset = (y * width + x) * 4
                    let r = Double(pixels[offset]) / 255.0
                    let g = Double(pixels[offset + 1]) / 255.0
                    let b = Double(pixels[offset + 2]) / 255.0
                    sum += WCAGContrastChecker.relativeLuminance(r: r, g: g, b: b)
                    count += 1
                }
            }
            return count > 0 ? sum / Double(count) : 0.45
        }

        return ZoneLuminanceSnapshot(
            topChrome: averageLuminance(rowRange: 0..<10),
            middleContent: averageLuminance(rowRange: 10..<26),
            bottomDock: averageLuminance(rowRange: 26..<36)
        )
    }
}
#endif
