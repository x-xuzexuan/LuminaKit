# LuminaKit M4-Spike Plan — Private Chat Canvas & Floating DM Notification Bridge

> **Milestone**: M4-Spike (`0.4.0-m4-spike`) — First milestone in user-confirmed order **A** (`M4 → M5 → M6 → M7`).
> **Strict Boundaries**: 100% clean-room (zero inspection/copying of `DYins`), zero private Apple APIs, zero global `UIView`/`CALayer` swizzles (`globalHooks=0`), zero audio (`check_zero_audio.sh` enforced), zero read-receipt mutation, instant zero-restart rollback via `masterEnabled` / module toggles.

## 1. Existing M1 Assets Reused Directly
- `FloatingDMNotification`: `DMNotificationCoordinator`, `DMNotificationMountManager` (`hostOverlay` default + `detachedWindow` fallback), `LKDMNotificationCardView` (dual motion containers + CoreImage defocus crossfade), `LKDMNotificationMorphAnimator`.
- `ChatRoomCanvas`: `LKFloatingChatTransition` (shared-element banner -> floating chat -> pull-down -> Dynamic Island collapse with zero leftover veil), `FloatingChatDismissCoordinator`, `FloatingChatDismissCalculator`.
- `LKGlassKit`: `LKChatMaterialTokens` (unified Light `#111315` on milky glass / Dark `#F5F7FA` on smoked glass, WCAG >= 4.5:1 floor), `LKChatBubbleGlassView`, `LKGlobalGlassThemeController`.
- `LuminaCore`: `DMNotificationPolicy` (strict allowlist + fail-closed suppression), `DMNotificationQueue` (FIFO, same-conv collapse/rebloom, `suspendedForChat`, `pendingResume` with 0.25s delay & TTL).

## 2. Spike Risk Assessment & Safe Clean-Room Strategies

| Risk Area | Constraint | M4-Spike Strategy |
| :--- | :--- | :--- |
| **Live DM Event Source** | Zero private API assumptions; zero read-receipt mutation | **Phase 1 (safe baseline)**: Detect positive unread deltas (`messagesUnreadCount` increasing outside `.chatRoom` after cold-launch baseline settles) and emit a silent summary banner (`"收到一条新私信"`). **Phase 2 (probe)**: Read-only `NSClassFromString` existence probe in diagnostics to confirm Douyin 41.6.0 IM controller class names before any future preview hook. |
| **Overlay Z-Order & Touch Passthrough** | Must never block host controls, status bar, or system alerts | Default `HostWindowOverlayMount` (`PassThroughOverlayView`) mounted strictly above dock and torn down completely on dismiss. Empty-space touches return `nil` from `hitTest`. |
| **Keyboard / Input Safety** | Never distract during Password, OTP, or Search typing | `LKHostInputClassifier` inspects active `UIResponder` via public UIKit (`isSecureTextEntry`, `textContentType`, placeholder/accessibility tokens) and fails closed to `.ambiguous` (suppress) when uncertain. |
| **Chat Room Styling** | Zero global swizzles; protect composer, send buttons, avatars, media | `LKChatRoomCanvasManager` runs strictly on `.chatRoom` using single-scroll KVO + `0.45s` reconcile timer. Clears only structural root/list/chrome/wide-row wrappers; preserves input bars, keyboards, avatars, badges, images, and controls with 100% lossless rollback. |
| **On-Device Motion Loop Verification** | Verify real Douyin overlay before relying on live events | Expose **"预览悬浮私信 → 展开/收起动效"** inside Settings → `私信悬浮弹窗` so the user can test banner pop-in, tap-to-expand morph, pull-down dismiss, and Dynamic Island collapse directly over Douyin video/messages/profile. |

## 3. Go / No-Go Criteria for M4.1 (Full Host DM Preview)
1. Real-device diagnostic report confirms exact Douyin `.chatRoom` top VC class name and `imHints`.
2. `LKChatRoomCanvasManager` keeps `globalHooks=0`, protects input bar/keyboard, and rolls back cleanly on exit or toggle-off.
3. Diagnostic preview banner completes pop-in → expand floating chat → pull-down dismiss → Dynamic Island collapse with zero leftover veil and zero frame freeze.
4. Typing in Search or any `isSecureTextEntry` field suppresses the banner (fail-closed).
5. `scripts/check_zero_audio.sh` passes and all pure-Swift unit tests pass on `xcode-27`.
