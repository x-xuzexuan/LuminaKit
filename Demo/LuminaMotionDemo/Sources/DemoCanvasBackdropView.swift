import UIKit
import LuminaCore

public enum DemoBackdropPreset: Int, CaseIterable {
    case darkAurora = 0
    case brightPainterly = 1
    case splitContrast = 2

    public var displayName: String {
        switch self {
        case .darkAurora: return "暗色极光"
        case .brightPainterly: return "亮色油画"
        case .splitContrast: return "明暗分区"
        }
    }

    public var estimatedZones: ZoneLuminanceSnapshot {
        switch self {
        case .darkAurora:
            return ZoneLuminanceSnapshot(topChrome: 0.16, middleContent: 0.19, bottomDock: 0.18)
        case .brightPainterly:
            return ZoneLuminanceSnapshot(topChrome: 0.84, middleContent: 0.80, bottomDock: 0.34)
        case .splitContrast:
            return ZoneLuminanceSnapshot(topChrome: 0.56, middleContent: 0.42, bottomDock: 0.36)
        }
    }
}

/// Backdrop view supporting both 100% procedural colorful canvases AND user-picked photo wallpapers
/// (`PHPickerViewController`) with real-time blur, darkening, and per-zone WCAG relative luminance sampling.
@MainActor
public final class DemoCanvasBackdropView: UIView {
    private let baseGradient = CAGradientLayer()
    private let orbLayers: [CAGradientLayer] = (0..<4).map { _ in CAGradientLayer() }
    private let photoImageView = UIImageView()
    private let blurEffectView = UIVisualEffectView(effect: UIBlurEffect(style: .regular))
    private let dimmingOverlayView = UIView()

    private var preset: DemoBackdropPreset = .darkAurora
    private var rawPhotoZones: ZoneLuminanceSnapshot?
    private var blurStrength: Double = 0.0
    private var dimmingStrength: Double = 0.0

    public private(set) var hasCustomPhotoWallpaper: Bool = false

    public var effectiveZones: ZoneLuminanceSnapshot {
        let base = rawPhotoZones ?? preset.estimatedZones
        // Applying black dimming scrim scales linear luminance by (1 - alpha).
        let factor = max(0.0, 1.0 - dimmingStrength)
        return ZoneLuminanceSnapshot(
            topChrome: base.topChrome * factor,
            middleContent: base.middleContent * factor,
            bottomDock: base.bottomDock * factor
        )
    }

    public override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false

        layer.addSublayer(baseGradient)
        for orb in orbLayers {
            orb.type = .radial
            orb.startPoint = CGPoint(x: 0.5, y: 0.5)
            orb.endPoint = CGPoint(x: 1.0, y: 1.0)
            layer.addSublayer(orb)
        }

        photoImageView.translatesAutoresizingMaskIntoConstraints = false
        photoImageView.contentMode = .scaleAspectFill
        photoImageView.clipsToBounds = true
        photoImageView.isHidden = true
        addSubview(photoImageView)

        blurEffectView.translatesAutoresizingMaskIntoConstraints = false
        blurEffectView.alpha = 0.0
        blurEffectView.isUserInteractionEnabled = false
        addSubview(blurEffectView)

        dimmingOverlayView.translatesAutoresizingMaskIntoConstraints = false
        dimmingOverlayView.backgroundColor = UIColor.black.withAlphaComponent(0.0)
        dimmingOverlayView.isUserInteractionEnabled = false
        addSubview(dimmingOverlayView)

        for v in [photoImageView, blurEffectView, dimmingOverlayView] {
            NSLayoutConstraint.activate([
                v.topAnchor.constraint(equalTo: topAnchor),
                v.leadingAnchor.constraint(equalTo: leadingAnchor),
                v.trailingAnchor.constraint(equalTo: trailingAnchor),
                v.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }

        apply(preset: .darkAurora)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    public func setCustomPhotoWallpaper(_ image: UIImage?) {
        if let image {
            photoImageView.image = image
            photoImageView.isHidden = false
            hasCustomPhotoWallpaper = true
            rawPhotoZones = Self.sampleZones(from: image)
        } else {
            photoImageView.image = nil
            photoImageView.isHidden = true
            hasCustomPhotoWallpaper = false
            rawPhotoZones = nil
        }
    }

    public func updateBackdropAdjustments(blurStrength: Double, dimmingStrength: Double) {
        self.blurStrength = min(max(blurStrength, 0.0), 1.0)
        self.dimmingStrength = min(max(dimmingStrength, 0.0), 0.70)
        blurEffectView.alpha = CGFloat(self.blurStrength)
        dimmingOverlayView.backgroundColor = UIColor.black.withAlphaComponent(CGFloat(self.dimmingStrength))
    }

    public func apply(preset: DemoBackdropPreset) {
        self.preset = preset
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.35)
        switch preset {
        case .darkAurora:
            baseGradient.colors = [
                UIColor(red: 0.06, green: 0.08, blue: 0.15, alpha: 1).cgColor,
                UIColor(red: 0.11, green: 0.09, blue: 0.22, alpha: 1).cgColor,
                UIColor(red: 0.07, green: 0.15, blue: 0.20, alpha: 1).cgColor,
            ]
            baseGradient.startPoint = CGPoint(x: 0.1, y: 0.0)
            baseGradient.endPoint = CGPoint(x: 0.9, y: 1.0)
            configureOrb(0, color: UIColor(red: 0.25, green: 0.52, blue: 0.96, alpha: 0.65))
            configureOrb(1, color: UIColor(red: 0.88, green: 0.34, blue: 0.64, alpha: 0.55))
            configureOrb(2, color: UIColor(red: 0.16, green: 0.78, blue: 0.68, alpha: 0.50))
            configureOrb(3, color: UIColor(red: 0.96, green: 0.62, blue: 0.28, alpha: 0.42))

        case .brightPainterly:
            baseGradient.colors = [
                UIColor(red: 0.99, green: 0.92, blue: 0.52, alpha: 1).cgColor,
                UIColor(red: 0.98, green: 0.86, blue: 0.44, alpha: 1).cgColor,
                UIColor(red: 0.62, green: 0.82, blue: 0.96, alpha: 1).cgColor,
                UIColor(red: 0.24, green: 0.56, blue: 0.88, alpha: 1).cgColor,
            ]
            baseGradient.startPoint = CGPoint(x: 0.2, y: 0.0)
            baseGradient.endPoint = CGPoint(x: 0.8, y: 1.0)
            configureOrb(0, color: UIColor(red: 1.00, green: 0.96, blue: 0.72, alpha: 0.85))
            configureOrb(1, color: UIColor(red: 0.98, green: 0.76, blue: 0.26, alpha: 0.65))
            configureOrb(2, color: UIColor(red: 0.38, green: 0.72, blue: 0.98, alpha: 0.68))
            configureOrb(3, color: UIColor(red: 0.14, green: 0.44, blue: 0.84, alpha: 0.60))

        case .splitContrast:
            baseGradient.colors = [
                UIColor(red: 0.10, green: 0.12, blue: 0.22, alpha: 1).cgColor,
                UIColor(red: 0.42, green: 0.58, blue: 0.78, alpha: 1).cgColor,
                UIColor(red: 0.96, green: 0.86, blue: 0.68, alpha: 1).cgColor,
            ]
            baseGradient.startPoint = CGPoint(x: 0.0, y: 0.2)
            baseGradient.endPoint = CGPoint(x: 1.0, y: 0.8)
            configureOrb(0, color: UIColor(red: 0.98, green: 0.78, blue: 0.48, alpha: 0.72))
            configureOrb(1, color: UIColor(red: 0.18, green: 0.22, blue: 0.44, alpha: 0.68))
            configureOrb(2, color: UIColor(red: 0.86, green: 0.48, blue: 0.62, alpha: 0.52))
            configureOrb(3, color: UIColor(red: 0.26, green: 0.74, blue: 0.80, alpha: 0.55))
        }
        CATransaction.commit()
    }

    private func configureOrb(_ index: Int, color: UIColor) {
        orbLayers[index].colors = [color.cgColor, color.withAlphaComponent(0.0).cgColor]
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        baseGradient.frame = bounds
        let w = bounds.width
        let h = bounds.height
        let frames: [CGRect] = [
            CGRect(x: -w * 0.15, y: h * 0.02, width: w * 0.85, height: w * 0.85),
            CGRect(x: w * 0.35, y: h * 0.14, width: w * 0.80, height: w * 0.80),
            CGRect(x: -w * 0.10, y: h * 0.52, width: w * 0.85, height: w * 0.85),
            CGRect(x: w * 0.32, y: h * 0.66, width: w * 0.82, height: w * 0.82),
        ]
        for (idx, frame) in frames.enumerated() {
            orbLayers[idx].frame = frame
        }
        CATransaction.commit()
    }

    /// Downsamples the chosen wallpaper into an 18x36 RGBA8 grid to compute real per-zone WCAG luminance
    /// (topChromeZone, middleContentZone, bottomDockZone) in <1ms on background/change only.
    private static func sampleZones(from image: UIImage) -> ZoneLuminanceSnapshot {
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

        // CoreGraphics bitmap row 0 is top when drawn via CGContext with default UIImage orientation top-down
        let topZone = averageLuminance(rowRange: 0..<10)
        let midZone = averageLuminance(rowRange: 10..<26)
        let botZone = averageLuminance(rowRange: 26..<36)
        return ZoneLuminanceSnapshot(topChrome: topZone, middleContent: midZone, bottomDock: botZone)
    }
}
