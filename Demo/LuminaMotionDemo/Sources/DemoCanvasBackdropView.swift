import UIKit
import LuminaCore
import LKGlassKit

public typealias DemoBackdropPreset = LKBackdropFallbackPalette

/// Thin Demo adapter around the shared `LKBackdropCanvasView` so the main Demo backdrop
/// and the live scrollable Personal Profile preview render 100% identically with zero duplicate layer code.
@MainActor
public final class DemoCanvasBackdropView: UIView {
    private let canvasView = LKBackdropCanvasView()

    public var currentPhotoImage: UIImage? {
        canvasView.currentPhotoImage
    }

    public var hasCustomPhotoWallpaper: Bool {
        canvasView.hasCustomPhotoWallpaper
    }

    public var renderParameters: LKBackdropRenderParameters {
        canvasView.renderParameters
    }

    public var effectiveZones: ZoneLuminanceSnapshot {
        canvasView.effectiveZones
    }

    public override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        canvasView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(canvasView)
        NSLayoutConstraint.activate([
            canvasView.topAnchor.constraint(equalTo: topAnchor),
            canvasView.leadingAnchor.constraint(equalTo: leadingAnchor),
            canvasView.trailingAnchor.constraint(equalTo: trailingAnchor),
            canvasView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    public func setCustomPhotoWallpaper(_ image: UIImage?) {
        canvasView.setCustomPhotoWallpaper(image)
    }

    public func updateBackdropAdjustments(blurStrength: Double, dimmingStrength: Double) {
        canvasView.updateAdjustments(blurStrength: blurStrength, dimmingStrength: dimmingStrength)
    }

    public func apply(preset: DemoBackdropPreset) {
        canvasView.apply(palette: preset, animated: true)
    }
}
