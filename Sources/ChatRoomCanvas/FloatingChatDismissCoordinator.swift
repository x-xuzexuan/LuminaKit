#if canImport(UIKit)
import UIKit
import LuminaCore

/// Interactive pull-down dismissal gesture controller for the floating Liquid Glass chat window.
/// Tracks scale 1.0 -> 0.82 continuously, fades backdrop veil inversely, resigns keyboard on drag start,
/// and commits or springs back based on distance/velocity thresholds. Strictly zero audio.
@MainActor
public final class FloatingChatDismissCoordinator: NSObject {
    private weak var panelView: UIView?
    private weak var attachedView: UIView?
    private var panGesture: UIPanGestureRecognizer?
    private let settledFrame: CGRect
    private let tuning: MotionTuningParameters
    private let onProgressChanged: (Double) -> Void
    private let onCommitDismiss: () -> Void

    public init(
        panelView: UIView,
        settledFrame: CGRect,
        tuning: MotionTuningParameters = .m1InitialDefaults,
        onProgressChanged: @escaping (Double) -> Void,
        onCommitDismiss: @escaping () -> Void
    ) {
        self.panelView = panelView
        self.settledFrame = settledFrame
        self.tuning = tuning.clamped()
        self.onProgressChanged = onProgressChanged
        self.onCommitDismiss = onCommitDismiss
        super.init()
    }

    public func attach(to dragHandleView: UIView) {
        detach()
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        dragHandleView.addGestureRecognizer(pan)
        self.attachedView = dragHandleView
        self.panGesture = pan
    }

    public func detach() {
        if let pan = panGesture, let view = attachedView {
            view.removeGestureRecognizer(pan)
        }
        panGesture = nil
        attachedView = nil
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        guard let panel = panelView else { return }
        let translation = gesture.translation(in: panel.superview)
        let velocity = gesture.velocity(in: panel.superview)

        switch gesture.state {
        case .began:
            panel.endEditing(true)

        case .changed:
            let downward = max(0.0, Double(translation.y))
            let progress = FloatingChatDismissCalculator.progress(translationY: downward)
            let scale = CGFloat(FloatingChatDismissCalculator.interpolatedScale(progress: progress, tuning: tuning))
            let dy: CGFloat = translation.y >= 0 ? translation.y * 0.65 : translation.y * 0.16
            panel.transform = CGAffineTransform(translationX: 0, y: dy).scaledBy(x: scale, y: scale)
            onProgressChanged(progress)

        case .ended, .cancelled:
            let downward = max(0.0, Double(translation.y))
            let progress = FloatingChatDismissCalculator.progress(translationY: downward)
            if FloatingChatDismissCalculator.shouldCommitDismiss(
                progress: progress,
                velocityY: Double(velocity.y),
                tuning: tuning
            ) {
                onCommitDismiss()
            } else {
                UIView.animate(
                    withDuration: 0.34,
                    delay: 0,
                    usingSpringWithDamping: 0.80,
                    initialSpringVelocity: 0.4,
                    options: [.allowUserInteraction, .beginFromCurrentState]
                ) {
                    panel.transform = .identity
                    panel.frame = self.settledFrame
                    self.onProgressChanged(0.0)
                }
            }

        default:
            break
        }
    }
}
#endif
