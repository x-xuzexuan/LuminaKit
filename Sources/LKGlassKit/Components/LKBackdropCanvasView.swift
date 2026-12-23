#if canImport(UIKit)
import UIKit
import CoreImage
import LuminaCore

/// Shared non-intercepting backdrop canvas supporting both user-selected photo wallpapers
/// and procedural colorful fallback palettes with real-time darkening, 3-zone luminance,
/// and **static pre-blurred** wallpaper rendering (no live full-screen `UIBlurEffect` layer
/// stacked beneath iOS 27 `UIGlassEffect` surfaces — eliminates render-server flicker).
@MainActor
public final class LKBackdropCanvasView: UIView {
    private let baseGradient = CAGradientLayer()
    private let orbLayers: [CAGradientLayer] = (0..<4).map { _ in CAGradientLayer() }
    private let photoImageView = UIImageView()
    private let dimmingOverlayView = UIView()
    private static let blurContext = CIContext(options: [.useSoftwareRenderer: false])

    public private(set) var currentPhotoImage: UIImage?
    public private(set) var fallbackPalette: LKBackdropFallbackPalette = .darkAurora
    public private(set) var blurStrength: Double = 0.0
    public private(set) var dimmingStrength: Double = 0.0
    private var rawPhotoZones: ZoneLuminanceSnapshot?
    private weak var cachedSourceImage: UIImage?
    private var cachedBlurBucket: Int = -1
    private var cachedBlurredImage: UIImage?

    public var hasCustomPhotoWallpaper: Bool {
        currentPhotoImage != nil
    }

    public var renderParameters: LKBackdropRenderParameters {
        LKBackdropRenderParameters(
            hasCustomImage: hasCustomPhotoWallpaper,
            fallbackPalette: fallbackPalette,
            blurStrength: blurStrength,
            dimmingStrength: dimmingStrength,
            rawZoneLuminance: rawPhotoZones ?? fallbackPalette.estimatedZones
        )
    }

    public var effectiveZones: ZoneLuminanceSnapshot {
        renderParameters.effectiveZoneLuminance
    }

    public override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true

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

        dimmingOverlayView.translatesAutoresizingMaskIntoConstraints = false
        dimmingOverlayView.backgroundColor = UIColor.black.withAlphaComponent(0.0)
        dimmingOverlayView.isUserInteractionEnabled = false
        addSubview(dimmingOverlayView)

        for v in [photoImageView, dimmingOverlayView] {
            NSLayoutConstraint.activate([
                v.topAnchor.constraint(equalTo: topAnchor),
                v.leadingAnchor.constraint(equalTo: leadingAnchor),
                v.trailingAnchor.constraint(equalTo: trailingAnchor),
                v.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }

        apply(palette: .darkAurora, animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    public func setCustomPhotoWallpaper(_ image: UIImage?, precomputedZones: ZoneLuminanceSnapshot? = nil) {
        if currentPhotoImage === image {
            if let precomputedZones {
                rawPhotoZones = precomputedZones
            }
            return
        }
        currentPhotoImage = image
        cachedSourceImage = nil
        cachedBlurBucket = -1
        cachedBlurredImage = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let image {
            applyResolvedPhotoImage(for: blurStrength)
            if photoImageView.isHidden {
                photoImageView.isHidden = false
            }
            rawPhotoZones = precomputedZones ?? LKImageDownsampler.sampleLuminanceZones(from: image)
        } else {
            photoImageView.image = nil
            if !photoImageView.isHidden {
                photoImageView.isHidden = true
            }
            rawPhotoZones = nil
        }
        CATransaction.commit()
    }

    public func updateAdjustments(blurStrength: Double, dimmingStrength: Double) {
        let clampedBlur = min(max(blurStrength, 0.0), 1.0)
        let clampedDim = min(max(dimmingStrength, 0.0), 0.70)
        let blurChanged = abs(self.blurStrength - clampedBlur) > 0.001
        let dimChanged = abs(self.dimmingStrength - clampedDim) > 0.001
        guard blurChanged || dimChanged else { return }
        self.blurStrength = clampedBlur
        self.dimmingStrength = clampedDim
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if blurChanged {
            applyResolvedPhotoImage(for: clampedBlur)
        }
        if dimChanged {
            dimmingOverlayView.backgroundColor = UIColor.black.withAlphaComponent(CGFloat(clampedDim))
        }
        CATransaction.commit()
    }

    private func applyResolvedPhotoImage(for strength: Double) {
        guard let source = currentPhotoImage else {
            photoImageView.image = nil
            return
        }
        let bucket = Int((min(max(strength, 0.0), 1.0) * 20.0).rounded())
        guard bucket > 0 else {
            photoImageView.image = source
            return
        }
        if cachedSourceImage === source, cachedBlurBucket == bucket, let cached = cachedBlurredImage {
            photoImageView.image = cached
            return
        }
        let blurred = Self.makeBlurredImage(from: source, normalizedStrength: Double(bucket) / 20.0) ?? source
        cachedSourceImage = source
        cachedBlurBucket = bucket
        cachedBlurredImage = blurred
        photoImageView.image = blurred
    }

    private static func makeBlurredImage(from image: UIImage, normalizedStrength: Double) -> UIImage? {
        guard let cg = image.cgImage,
              let filter = CIFilter(name: "CIGaussianBlur") else {
            return nil
        }
        let ciInput = CIImage(cgImage: cg)
        let extent = ciInput.extent
        let radius = max(1.0, min(normalizedStrength, 1.0) * 28.0)
        filter.setValue(ciInput.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(radius, forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage?.cropped(to: extent),
              let outCG = blurContext.createCGImage(output, from: extent) else {
            return nil
        }
        return UIImage(cgImage: outCG, scale: image.scale, orientation: image.imageOrientation)
    }

    /// Synchronizes all backdrop properties in one call (used by live preview cards to mirror the active wallpaper).
    public func applySnapshot(image: UIImage?, parameters: LKBackdropRenderParameters) {
        if fallbackPalette != parameters.fallbackPalette {
            apply(palette: parameters.fallbackPalette, animated: false)
        }
        if currentPhotoImage !== image {
            setCustomPhotoWallpaper(image, precomputedZones: parameters.hasCustomImage ? parameters.rawZoneLuminance : nil)
        } else if image != nil {
            rawPhotoZones = parameters.rawZoneLuminance
        }
        updateAdjustments(blurStrength: parameters.blurStrength, dimmingStrength: parameters.dimmingStrength)
    }

    public func apply(palette: LKBackdropFallbackPalette, animated: Bool = true) {
        fallbackPalette = palette
        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(0.32)
        } else {
            CATransaction.setDisableActions(true)
        }

        switch palette {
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
}
#endif
