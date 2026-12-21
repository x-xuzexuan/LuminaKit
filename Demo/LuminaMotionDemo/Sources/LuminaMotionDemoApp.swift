import SwiftUI
import UIKit
import LuminaCore

@main
struct LuminaMotionDemoApp: App {
    var body: some Scene {
        WindowGroup {
            M0HelloView()
        }
    }
}

private struct M0HelloView: View {
    private var resourceBundleLoaded: Bool {
        Bundle.main.url(forResource: "LuminaKitResources", withExtension: "bundle") != nil
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color.blue.opacity(0.35), Color.purple.opacity(0.25), Color.orange.opacity(0.25)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 16) {
                Image(systemName: "sparkles")
                    .font(.system(size: 40, weight: .semibold))
                Text("LuminaMotionDemo")
                    .font(.title2.bold())
                Text("Version: \(LuminaVersion.semanticVersion) (\(LuminaVersion.milestoneTag))")
                    .font(.subheadline.monospaced())
                Text("iOS: \(UIDevice.current.systemVersion)")
                    .font(.subheadline.monospaced())
                Text("Resource Bundle: \(resourceBundleLoaded ? "Loaded" : "Missing")")
                    .font(.subheadline.monospaced())
                Text("Zero-Audio Mode: \(LuminaVersion.zeroAudioEnforced ? "ON" : "OFF")")
                    .font(.subheadline.monospaced())
                Text("M0 Hello Pipeline Verified · Zero Host Hooks")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(24)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .padding(.horizontal, 20)
        }
    }
}
