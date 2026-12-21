import SwiftUI
import UIKit

@main
struct LuminaMotionDemoApp: App {
    var body: some Scene {
        WindowGroup {
            MotionDemoWorkbenchContainer()
                .ignoresSafeArea()
        }
    }
}

private struct MotionDemoWorkbenchContainer: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> MotionDemoRootViewController {
        MotionDemoRootViewController()
    }

    func updateUIViewController(_ uiViewController: MotionDemoRootViewController, context: Context) {}
}
