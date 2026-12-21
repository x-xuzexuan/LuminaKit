import UIKit
import Darwin
import LKGlassKit

/// Toggleable 60/120Hz FPS, dropped-frame/hitch counter, and resident memory (MB) telemetry HUD
/// requested for M1 on-device verification logging.
@MainActor
public final class PerformanceTelemetryHUDView: UIView {
    private let surface = LKGlassSurface(shape: .capsule, style: .regular)
    private let label = UILabel()
    private nonisolated(unsafe) var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0
    private var frameCount: Int = 0
    private var accumDuration: CFTimeInterval = 0
    private var hitchCount: Int = 0
    private var currentFPS: Double = 60.0

    public override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear

        surface.translatesAutoresizingMaskIntoConstraints = false
        addSubview(surface)
        NSLayoutConstraint.activate([
            surface.topAnchor.constraint(equalTo: topAnchor),
            surface.leadingAnchor.constraint(equalTo: leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: trailingAnchor),
            surface.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        label.textColor = .label
        label.text = "FPS -- | Hitch 0 | Mem -- MB"
        surface.contentView.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: surface.contentView.topAnchor, constant: 5),
            label.bottomAnchor.constraint(equalTo: surface.contentView.bottomAnchor, constant: -5),
            label.leadingAnchor.constraint(equalTo: surface.contentView.leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(equalTo: surface.contentView.trailingAnchor, constant: -12),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    deinit {
        displayLink?.invalidate()
    }

    public func setRunning(_ running: Bool) {
        isHidden = !running
        if running {
            startMonitoring()
        } else {
            stopMonitoring()
        }
    }

    public func resetHitchCounter() {
        hitchCount = 0
    }

    private func startMonitoring() {
        guard displayLink == nil else { return }
        lastTimestamp = 0
        frameCount = 0
        accumDuration = 0
        let link = CADisplayLink(target: self, selector: #selector(onTick(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopMonitoring() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func onTick(_ link: CADisplayLink) {
        if lastTimestamp == 0 {
            lastTimestamp = link.timestamp
            return
        }
        let dt = link.timestamp - lastTimestamp
        lastTimestamp = link.timestamp
        frameCount += 1
        accumDuration += dt

        let targetDt = max(0.008, link.targetTimestamp - link.timestamp)
        if dt > max(0.022, targetDt * 1.75) {
            hitchCount += 1
        }

        if accumDuration >= 0.45 {
            currentFPS = Double(frameCount) / accumDuration
            let memMB = Self.residentMemoryMB()
            let maxHz = window?.windowScene?.screen.maximumFramesPerSecond ?? 60
            label.text = String(format: "%.0f/%dHz | Hitch %d | %.1f MB", currentFPS, maxHz, hitchCount, memMB)
            frameCount = 0
            accumDuration = 0
        }
    }

    private static func residentMemoryMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size) / 4
        let result = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return Double(info.phys_footprint) / (1024.0 * 1024.0)
    }
}
