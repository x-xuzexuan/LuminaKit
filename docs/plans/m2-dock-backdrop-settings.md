# LuminaKit M2 Implementation Plan — Safe HostBridge, Floating Liquid Glass Dock, 5-Page Custom Backdrop & Unified Settings

> **Milestone**: M2 (`0.2.0-m2`) — First host-integration milestone, unlocked after real-device sign-off of M1.7 (`LuminaMotionDemo` on iOS 27.1).
> **Strict Boundaries**: 100% clean-room (zero inspection/copying of `DYins` or third-party assets), zero integrity/DRM/signing bypass, zero audio (`check_zero_audio.sh` enforced), zero-restart rollback via `LuminaConfig.masterEnabled`.

## 1. Module Dependency Graph (Strictly Acyclic)

```
LuminaEntryObjC ──► LuminaKit (LuminaKitBootstrap + LKHostCoordinator)
                         ├── LuminaCore (Config, 6-Scope Router, LuminanceHysteresis, SafeLogger)
                         ├── LKGlassKit (Persistent .clear LKGlassSurface, LKBaseGlassButton, LKGlobalGlassThemeController,
                         │               LKBackdropCanvasView, LKProfileGlassPreviewView, LKLiquidGlassOpacityControlView)
                         ├── HostBridge (LKHostSceneClassifier, LKHostTabBarAdapter, LKHostLifecycleObserver)
                         ├── CustomBackdrop (LKWallpaperStore, LKBackdropManager)
                         ├── LiquidGlassDock (LKLiquidGlassDockView, LKDockTabItem)
                         ├── LuminaSettingsUI (LuminaSettingsViewController)
                         ├── FloatingDMNotification (M1 validated, wired to host in M4 after M4-Spike)
                         └── ChatRoomCanvas (M1 validated, wired to host in M4 after M4-Spike)
```

## 2. Fail-Closed Safety & Rollback Rules
1. **Zero Demo/Test Interference**: `LKHostLifecycleObserver` never installs UIKit swizzles when `Bundle.main.bundleIdentifier == "com.luminakit.motiondemo"` or during `XCTest`.
2. **Sensitive Scene Exclusion First**: Login, verification, captcha, payment/checkout/IAP, live broadcast, camera/shooting/recording, scanner, system alerts, `PHPickerViewController`, `SFSafariViewController`, and `LuminaSettingsViewController` always classify to `.other` (pure passthrough).
3. **Host TabBar Fail-Safe**: `LiquidGlassDock` only hides the host bottom tab bar if `LKHostTabBarAdapter` confidently identifies >= 3 of the 4 core root tabs (`首页 / 朋友 / 消息 / 我`). If unrecognized, the host tab bar stays untouched and visible while the compact floating `功能` pill still lets the user inspect diagnostics and configure settings.
4. **Non-Destructive Backdrop Rollback**: `LKBackdropManager` inserts `LKBackdropCanvasView` (`isUserInteractionEnabled = false`) at z-index 0 only when the user has selected a photo wallpaper and the active scope's toggle is enabled; original background colors of cleared host containers are saved weakly and restored cleanly on toggle-off, scope exit, or master switch off.
5. **Global Liquid Glass Consistency**: All M2 glass controls consume `LKGlobalGlassThemeController.shared` (persistent `.clear` `UIGlassEffect` substrate, monotonic `pow(density, 1.30)` curve, zero finger-up flash) synchronized with `LuminaConfig.glassMaterial`.
