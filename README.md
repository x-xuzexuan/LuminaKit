# LuminaKit

Original, open-source, clean-room iOS Liquid Glass UI enhancement kit and standalone motion verification demo (`LuminaMotionDemo`).

## Clean-Room & Safety Commitments
- Written from scratch using Apple public APIs (`UIKit`, `SwiftUI`, `PhotosUI`, Objective-C Runtime).
- Zero reverse engineering, zero third-party plugin code/symbols/assets, zero bundled wallpapers/screenshots/icons.
- Strictly **Zero-Audio** across all notifications, animations, and button interactions (enforced in CI via `scripts/check_zero_audio.sh`).
- Does **not** bypass DRM, licensing, code-signing integrity checks, or risk-control mechanisms.
- M0 and M1 operate completely standalone with **zero host app injection**.

## Milestones
- **M0**: Project skeleton, `xcode-27` CI verification & minimal packaging pipeline (`.ipa` + `.dylib` + `.bundle`), `LuminaCore`, `LKGlassKit`
- **M1**: `LuminaMotionDemo` standalone interactive animation verification app (mandatory device gate before host integration)
- **M2**: Liquid Glass Bottom Dock + Custom Backdrop + Unified Settings
- **M3**: Messages Page (`MessagesCanvas`)
- **M4**: Private Chat Room Redesign (`ChatRoomCanvas`) + Floating DM Notification Banner + Expand/Dismiss Loop
- **M5**: Profile Page (`ProfileCanvas`)
- **M6**: X-Style Home Feed (`XTimelineSkin`)
- **M7**: Anti-Recall (`LocalRecallVault` — independent, compile-time removable, OFF by default)

## Signing & Installation
CI produces unsigned `arm64` artifacts. See [docs/SIDELOAD_SIGNING.md](docs/SIDELOAD_SIGNING.md) for signing and installation steps.
