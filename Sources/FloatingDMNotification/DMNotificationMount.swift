public enum FloatingDMNotificationModule {
    public static let moduleName = "FloatingDMNotification"
}

#if canImport(UIKit)
import UIKit
import LuminaCore

/// Container view whose empty background passes 100% of touches straight through to the host UI.
@MainActor
public final class PassThroughOverlayView: UIView {
    public override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        if hit === self {
            return nil
        }
        return hit
    }
}

/// Experimental detached overlay UIWindow that passes all empty-area touches through to the host window.
@MainActor
public final class PassThroughOverlayWindow: UIWindow {
    public override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        if hit === self || hit === rootViewController?.view {
            return nil
        }
        return hit
    }
}

@MainActor
public protocol DMNotificationMount: AnyObject {
    var mountMode: NotificationMountMode { get }
    var containerView: UIView { get }
    var safeAreaTopInset: CGFloat { get }
    var isAttached: Bool { get }
    func attach(to hostWindow: UIWindow)
    func detachAndCleanup()
}

/// Default mount: attaches a pass-through top overlay directly inside the host UIWindow.
/// Guarantees reliable live backdrop sampling for UIGlassEffect without covering status bar or system alerts.
@MainActor
public final class HostWindowOverlayMount: DMNotificationMount {
    public let mountMode: NotificationMountMode = .hostOverlay
    public let overlayView: PassThroughOverlayView
    private weak var hostWindow: UIWindow?

    public var containerView: UIView { overlayView }
    public var isAttached: Bool { overlayView.superview != nil }

    public var safeAreaTopInset: CGFloat {
        hostWindow?.safeAreaInsets.top ?? overlayView.safeAreaInsets.top
    }

    public init() {
        self.overlayView = PassThroughOverlayView(frame: .zero)
        self.overlayView.backgroundColor = .clear
        self.overlayView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        self.overlayView.isUserInteractionEnabled = true
    }

    public func attach(to hostWindow: UIWindow) {
        self.hostWindow = hostWindow
        overlayView.frame = hostWindow.bounds
        if overlayView.superview !== hostWindow {
            overlayView.removeFromSuperview()
            hostWindow.addSubview(overlayView)
        }
        hostWindow.bringSubviewToFront(overlayView)
        overlayView.isHidden = false
        overlayView.isUserInteractionEnabled = true
    }

    public func detachAndCleanup() {
        for subview in overlayView.subviews {
            subview.removeFromSuperview()
        }
        overlayView.isHidden = true
        overlayView.isUserInteractionEnabled = false
        overlayView.removeFromSuperview()
    }
}

/// Experimental independent UIWindow mount evaluated during M1 on-device testing.
/// Stays strictly below system status bar & Dynamic Island (`windowLevel = .statusBar - 1`).
@MainActor
public final class DetachedWindowMount: DMNotificationMount {
    public let mountMode: NotificationMountMode = .detachedWindow
    private var overlayWindow: PassThroughOverlayWindow?
    private let overlayView: PassThroughOverlayView
    private weak var hostWindow: UIWindow?

    public var containerView: UIView { overlayView }
    public var isAttached: Bool { overlayWindow != nil && overlayWindow?.isHidden == false }

    public var safeAreaTopInset: CGFloat {
        hostWindow?.safeAreaInsets.top ?? overlayWindow?.safeAreaInsets.top ?? 54.0
    }

    public init() {
        self.overlayView = PassThroughOverlayView(frame: .zero)
        self.overlayView.backgroundColor = .clear
        self.overlayView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    }

    public func attach(to hostWindow: UIWindow) {
        self.hostWindow = hostWindow
        guard let scene = hostWindow.windowScene else { return }

        let window: PassThroughOverlayWindow
        if let existing = overlayWindow {
            window = existing
        } else {
            window = PassThroughOverlayWindow(windowScene: scene)
            let rootVC = UIViewController()
            rootVC.view = PassThroughOverlayView(frame: hostWindow.bounds)
            rootVC.view.backgroundColor = .clear
            window.rootViewController = rootVC
            window.backgroundColor = .clear
            window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.statusBar.rawValue - 1.0)
            self.overlayWindow = window
        }

        window.frame = hostWindow.bounds
        if let rootView = window.rootViewController?.view {
            overlayView.frame = rootView.bounds
            if overlayView.superview !== rootView {
                overlayView.removeFromSuperview()
                rootView.addSubview(overlayView)
            }
        }
        window.isHidden = false
        overlayView.isHidden = false
        overlayView.isUserInteractionEnabled = true
    }

    public func detachAndCleanup() {
        for subview in overlayView.subviews {
            subview.removeFromSuperview()
        }
        overlayView.isHidden = true
        overlayView.isUserInteractionEnabled = false
        overlayView.removeFromSuperview()
        overlayWindow?.isHidden = true
        overlayWindow?.rootViewController = nil
        overlayWindow = nil
    }
}

/// Manages active notification mount with automatic fallback from DetachedWindowMount -> HostWindowOverlayMount
/// whenever sampling anomaly is flagged or windowScene is unavailable.
@MainActor
public final class DMNotificationMountManager {
    public private(set) var requestedMode: NotificationMountMode
    public private(set) var samplingHealthy: Bool = true
    public private(set) var didAutoFallbackToHostOverlay: Bool = false

    private let hostMount = HostWindowOverlayMount()
    private let detachedMount = DetachedWindowMount()

    public init(requestedMode: NotificationMountMode = .hostOverlay) {
        self.requestedMode = requestedMode
    }

    public var activeMount: DMNotificationMount {
        if requestedMode == .detachedWindow && samplingHealthy {
            return detachedMount
        }
        return hostMount
    }

    public var effectiveMode: NotificationMountMode {
        activeMount.mountMode
    }

    public func configure(requestedMode: NotificationMountMode, samplingHealthy: Bool) {
        let previousMount = activeMount
        self.requestedMode = requestedMode
        self.samplingHealthy = samplingHealthy
        self.didAutoFallbackToHostOverlay = (requestedMode == .detachedWindow && !samplingHealthy)
        let nextMount = activeMount
        if previousMount !== nextMount {
            previousMount.detachAndCleanup()
        }
    }

    public func attachActiveMount(to hostWindow: UIWindow) -> DMNotificationMount {
        if requestedMode == .detachedWindow && samplingHealthy && hostWindow.windowScene != nil {
            hostMount.detachAndCleanup()
            detachedMount.attach(to: hostWindow)
            didAutoFallbackToHostOverlay = false
            return detachedMount
        } else {
            detachedMount.detachAndCleanup()
            hostMount.attach(to: hostWindow)
            didAutoFallbackToHostOverlay = (requestedMode == .detachedWindow)
            return hostMount
        }
    }

    public func detachAll() {
        hostMount.detachAndCleanup()
        detachedMount.detachAndCleanup()
    }
}
#endif
