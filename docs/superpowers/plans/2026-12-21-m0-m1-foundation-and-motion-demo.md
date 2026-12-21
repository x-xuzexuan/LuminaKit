# LuminaKit M0 + M1 Foundation & Motion Demo Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build `d:\Google\LuminaKit` with a verified GitHub Actions `xcode-27` minimal Hello packaging pipeline (`.ipa` + `.dylib` + `.bundle` + real SDK header inspection), then deliver `LuminaCore`, `LKGlassKit`, and the standalone `LuminaMotionDemo` interactive animation verification app with zero Douyin attachment.

**Architecture:** Multi-target SwiftPM package (`LuminaEntryObjC`, `LuminaCore`, `LKGlassKit`, `FloatingDMNotification`, `ChatRoomCanvas`, `LuminaKit` dynamic library) paired with an XcodeGen-driven iOS app (`Demo/LuminaMotionDemo`) that consumes the local SwiftPM package. Pure-Foundation state machines and contrast/suppression policies live in `LuminaCore` so `swift test` validates them fast on macOS CI, while UIKit/SwiftUI Liquid Glass modules compile against the real `iphoneos` SDK on `xcode-27` and output unsigned `LuminaMotionDemo-unsigned.ipa`, `LuminaKit.dylib`, and `LuminaKitResources.bundle`.

**Tech Stack:** Swift 6 / Objective-C, SwiftPM, XcodeGen, Xcode 27 / iOS 27 SDK (`UIKit`, `SwiftUI`, `PhotosUI`), GitHub Actions (`xcode-27`), XCTest.

**Spec:** LuminaKit Design Spec (v5.1 Locked)

## Global Constraints

- **Clean-room**: Never read, inspect, or copy any third-party tweak binary; never bundle reference screenshots, third-party icons, wallpapers, or copyrighted assets; use SF Symbols or original vectors only.
- **Zero-Audio Policy**: Zero audio files in repo; zero references to `AVAudioPlayer`, `AudioServicesPlaySystemSound`, `UNNotificationSound`, or notification audio APIs (enforced by `scripts/check_zero_audio.sh` in CI). Haptics disabled by default.
- **No Douyin Attachment**: Do NOT hook, inject, or attach to Douyin before user validates M1 on device and explicitly unlocks M2.
- **CI Runner Honesty Gate**: Minimal Hello workflow MUST target `runs-on: xcode-27` and print `xcodebuild -version`, `xcrun --sdk iphoneos --show-sdk-version`, `xcrun --sdk iphoneos --show-sdk-build-version`, and `xcodebuild -showsdks -json`. If `xcode-27` runner does not exist or fails to schedule, STOP and report to user — NEVER silently downgrade to an older runner.
- **SDK API Honesty**: All iOS 26/27 Liquid Glass symbols (`UIGlassEffect`, `UIGlassContainerEffect`, `UIButton.Configuration.glass()`, `.prominentGlass()`, `.clearGlass()`, `GlassEffectContainer`, `.glassEffect(...)`) are verified from actual Xcode 27 SDK headers in Task 1 before writing Task 3; any mismatch updates the spec immediately.
- **Native XOR Fallback**: Tier 1 native interactive Liquid Glass MUST bypass Tier 2 `LKGlassPressAnimator` (`bypass = true`) — zero double animation. Under `UIAccessibility.isReduceTransparencyEnabled`, keep Tier 1 when available (adjust density/tint only; never force Tier 2 solely due to Reduce Transparency).
- **Initial Tuning Parameters**: All timing/geometry numbers (`0.55s`, `0.72s`, `0.15s`, `0.20s`, `1.35x`, `27pt`, `autoDismissDuration = 5.0s` in `2.0...10.0s`, `minReadableDwell = 2.2s`, `ttl = 15.0s`, `resumeDelay = 0.25s`) are exposed via `MotionTuningParameters` as M1 initial tuning defaults (not claimed as finalized device measurements).
- **Queue Suspension on Chat Open**: Tapping notification A to expand the floating chat window explicitly **suspends** the queue (`suspendedForFloatingChat`): zero popups while viewing A; incoming other conversations enqueue silently & coalesce in-place; upon exit back to a confirmed Safe Allowlist scene, purge expired TTL items and resume only the head non-expired notification after `0.25s` (discard if exiting to non-allowlist scene).
- **Zone-Based Luminance & Video Polarity**: Main 3 pages compute WCAG relative luminance per UI zone (`topChromeZone`, `middleContentZone`, `bottomDockZone`) with `[0.36, 0.48]` hysteresis only on wallpaper/slider/mode change (body contrast `>= 4.5:1`, large text `>= 3.0:1`); dynamic Home video fixes text polarity statically without frame-by-frame flipping.
- **M1 Performance Telemetry**: `LuminaMotionDemo` includes a toggleable 60/120Hz FPS, hitch/dropped-frame counter, and resident memory (MB) HUD for on-device observation logging.
- **Host Overlay First**: Default mount strategy is `hostOverlay`; `detachedWindow` is an experimental M1 toggle validated on-device for blur/refraction sampling, keyboard/status-bar avoidance, and hitTest pass-through, with automatic fallback if sampling anomalies occur.

## Review Focus

1. **Same-conversation burst coalescing**: Five rapid messages for conversation A arriving during active collapse/bloom must coalesce into a single latest payload and trigger at most one follow-up re-bloom (never queuing 5 back-to-back animations).
2. **Different-conversation short FIFO queue & TTL**: Conversation B arriving while A has been visible for `< 2.2s` must NOT immediately replace A; B queues behind A, duplicate B messages coalesce in-place without losing FIFO slot, expired queued items (`> 15s` TTL) drop silently, and queue cap (`3`) evicts/drops overflow cleanly.
3. **Fail-closed allowlist suppression & draft/focus safety**: Unknown scenes, unrecognized modals, login/payment/permission scenes, and ambiguous input views must fail-closed (`suppress`) and drop the message with zero delayed stale replay; normal chat/comment typing allows top display with `stealsFocus == false` and zero `resignFirstResponder`.
4. **Button press transaction integrity**: Rapid double/triple taps, `touchDragExit` → `touchUpOutside`, and `touchCancel` must fire 0 actions on drag-out/cancel, at most 1 action per press lifecycle on `touchUpInside`, reuse a single highlight layer, and never activate Tier 2 when Tier 1 native glass is active.
5. **Smart-Invert hysteresis vs Chat Room isolation**: Oscillating luminance values (`0.40 → 0.45 → 0.41`) must NOT flip polarity on the 3 main pages (`darkToLight >= 0.48`, `lightToDark <= 0.36`) and must never re-evaluate on scroll; chat room & floating chat window must strictly ignore Smart Invert and enforce unified Light (`#111315` ink + milky glass) / Dark (`#F5F7FA` ink + smoked glass) for BOTH incoming and outgoing bubbles.

---

### Task 1: M0-A Minimal Hello Skeleton, CI Runner & SDK Probe, and Minimal Packaging Pipeline

**Files:**
- Create: `d:\Google\LuminaKit\Package.swift`
- Create: `d:\Google\LuminaKit\README.md`
- Create: `d:\Google\LuminaKit\LICENSE`
- Create: `d:\Google\LuminaKit\.gitignore`
- Create: `d:\Google\LuminaKit\docs\SIDELOAD_SIGNING.md`
- Create: `d:\Google\LuminaKit\Resources\LuminaKitResources.bundle\Info.plist`
- Create: `d:\Google\LuminaKit\Sources\LuminaEntryObjC\include\LuminaEntryObjC.h`
- Create: `d:\Google\LuminaKit\Sources\LuminaEntryObjC\LuminaConstructor.m`
- Create: `d:\Google\LuminaKit\Sources\LuminaCore\LuminaVersion.swift`
- Create: `d:\Google\LuminaKit\Sources\LuminaKit\LuminaKitBootstrap.swift`
- Create: `d:\Google\LuminaKit\Tests\LuminaCoreTests\SmokeTests.swift`
- Create: `d:\Google\LuminaKit\Demo\LuminaMotionDemo\project.yml`
- Create: `d:\Google\LuminaKit\Demo\LuminaMotionDemo\Info.plist`
- Create: `d:\Google\LuminaKit\Demo\LuminaMotionDemo\Sources\LuminaMotionDemoApp.swift`
- Create: `d:\Google\LuminaKit\scripts\check_zero_audio.sh`
- Create: `d:\Google\LuminaKit\scripts\probe_sdk_headers.sh`
- Create: `d:\Google\LuminaKit\scripts\package_m0.sh`
- Create: `d:\Google\LuminaKit\.github\workflows\m0-ci.yml`

**Interfaces:**
- Produces:
  - `LuminaVersion.semanticVersion: String` and `LuminaVersion.buildTag: String`
  - `LuminaKitBootstrap.bootstrap()` (`@objc` entry invoked lazily after launch)
  - Minimal CI artifacts: `dist/LuminaKit.dylib` (`@rpath/LuminaKit.dylib`), `dist/LuminaKitResources.bundle`, `dist/LuminaMotionDemo-unsigned.ipa`
  - CI log output: verified `xcode-27` Xcode version, iOS SDK version/build, JSON SDK dump, and exact UIKit/SwiftUI Liquid Glass header symbol dump.

- [ ] **Step 1: Initialize clean git repository and write minimal Hello SwiftPM package, ObjC constructor, resource bundle, and minimal bootable `LuminaMotionDemo` Hello app (`project.yml` + `Info.plist` + SwiftUI `@main` entry).**
- [ ] **Step 2: Write `scripts/check_zero_audio.sh` (fails on any audio file extension or forbidden audio API token), `scripts/probe_sdk_headers.sh` (dumps real `UIGlassEffect`, `UIGlassContainerEffect`, `UIButtonConfiguration`, `GlassEffectContainer` headers from `iphoneos` SDK), and `scripts/package_m0.sh` (packages `LuminaKit.dylib`, `LuminaKitResources.bundle`, and `LuminaMotionDemo-unsigned.ipa` + prints `file`/`otool -L` verification).**
- [ ] **Step 3: Write `.github/workflows/m0-ci.yml` pinned strictly to `runs-on: xcode-27` with steps: zero-audio check, `xcodebuild -version` + `xcrun --sdk iphoneos --show-sdk-version` + `xcodebuild -showsdks -json`, SDK header probe, `swift test` (macOS), `xcodebuild` `LuminaKit` iOS `arm64`, `xcodegen generate` + `xcodebuild` `LuminaMotionDemo` iOS `arm64` (unsigned), `package_m0.sh`, and `actions/upload-artifact@v4`.**
- [ ] **Step 4: Write `docs/SIDELOAD_SIGNING.md` documenting how to sign and install `LuminaMotionDemo-unsigned.ipa` via SideStore / AltStore / Feather / ESign / LCSign / Xcode, plus how M2+ will inject `LuminaKit.dylib` + `LuminaKitResources.bundle`.**
- [ ] **Step 5: Run local zero-audio check & commit minimal Hello baseline; trigger GitHub Actions on `xcode-27` (if `xcode-27` does not exist or push requires user authorization/scope, STOP immediately and report to user without downgrading runner).**
- [ ] **Step 6: Inspect CI logs & artifacts: verify `xcode-27` Xcode/iOS SDK versions, record exact confirmed Liquid Glass API signatures, and confirm all 3 artifacts (`LuminaMotionDemo-unsigned.ipa`, `LuminaKit.dylib`, `LuminaKitResources.bundle`) exist and pass `file` / `otool -L`.**

---

### Task 2: M0-B `LuminaCore` — Config, 5-Scope Router, Fail-Closed Suppression, Short FIFO Queue, Appearance & Hysteresis Engine

**Files:**
- Create: `d:\Google\LuminaKit\Sources\LuminaCore\LuminaConfig.swift`
- Create: `d:\Google\LuminaKit\Sources\LuminaCore\SceneContextRouter.swift`
- Create: `d:\Google\LuminaKit\Sources\LuminaCore\AppearanceManager.swift`
- Create: `d:\Google\LuminaKit\Sources\LuminaCore\LuminanceHysteresisResolver.swift`
- Create: `d:\Google\LuminaKit\Sources\LuminaCore\DMNotificationPolicy.swift`
- Create: `d:\Google\LuminaKit\Sources\LuminaCore\DMNotificationQueue.swift`
- Create: `d:\Google\LuminaKit\Sources\LuminaCore\MotionTuningParameters.swift`
- Create: `d:\Google\LuminaKit\Sources\LuminaCore\RecallBadgeProviding.swift`
- Create: `d:\Google\LuminaKit\Sources\LuminaCore\LuminaBundle.swift`
- Create: `d:\Google\LuminaKit\Sources\LuminaCore\SafeLogger.swift`
- Create: `d:\Google\LuminaKit\Tests\LuminaCoreTests\LuminaCoreTests.swift`

**Interfaces:**
- Produces:
  - `LuminaConfig: Codable, Equatable, Sendable` (per-page toggles, 4-page backdrop toggles, appearance mode `.system/.light/.dark`, main-page bright wallpaper strategy `.smartInvert/.darkVeil`, notification settings with zero audio fields, `mountMode: .hostOverlay/.detachedWindow`, `resetToDefaults()`)
  - `SceneScope: String, Codable, Equatable, Sendable` (`.homeFeed`, `.messages`, `.chatRoom`, `.profileSelf`, `.other`)
  - `SceneContextRouter.update(scope:conversationID:)`
  - `LuminanceHysteresisResolver.resolve(luminance:currentPolarity:)` (`darkToLightThreshold = 0.48`, `lightToDarkThreshold = 0.36`)
  - `DMNotificationPolicy.evaluate(context:incomingConversationID:config:) -> DMNotificationDecision` (`.allow(stealsFocus: false)` or `.suppress(reason:)`; strict allowlist + fail-closed)
  - `DMNotificationQueue` (`enqueue(_:now:)`, `handleSameConversationUpdate`, `dequeueNextIfReady(now:)`, `suspendForFloatingChat()`, `resumeAfterFloatingChatExit(now:isSafeAllowlistScene:)`, `autoDismissDuration = 5.0` clamped to `2.0...10.0`, `minReadableDwell = 2.2`, `maxQueuedConversations = 3`, `ttl = 15.0`)
  - `ZoneLuminanceSnapshot` (`topChrome`, `middleContent`, `bottomDock`) + `WCAGContrastChecker.contrastRatio(fg:bg:)` (`>= 4.5:1` body / `>= 3.0:1` large text) + static video polarity lock for `.homeFeed`
  - `MotionTuningParameters` (all M1 initial tuning values clearly typed and mutable for Demo live inspection)

- [ ] **Step 1: Write unit tests in `Tests/LuminaCoreTests/LuminaCoreTests.swift` covering all Review Focus scenarios #1, #2, #3, #5 plus config JSON round-trip & reset.**
  - Assert same-conversation 5x burst coalesces to 1 latest payload.
  - Assert different-conversation B arriving at `t = 0.5s` does NOT replace A until `t >= 2.2s`, coalesces duplicate B in-place, drops items older than `15.0s`, and caps queue at `3`.
  - Assert unknown scene, login/payment/permission, live/camera/alert/secure-input/landscape, and same conversation return `.suppress(...)`; normal chat typing for another conversation returns `.allow(stealsFocus: false)`; ambiguous typing input returns `.suppress(.ambiguousInput)`.
  - Assert luminance sequence `[0.20, 0.40, 0.45, 0.41, 0.50, 0.40, 0.35]` switches polarity only at `0.50` (`>= 0.48`) and `0.35` (`<= 0.36`).
- [ ] **Step 2: Implement the `LuminaCore` Swift files with clean, zero-UIKit Foundation types so macOS `swift test` runs them directly.**
- [ ] **Step 3: Run CI (`swift test` + `xcodebuild` iOS `arm64`) to confirm green tests and clean iOS build, then commit.**

---

### Task 3: M0-C `LKGlassKit` — SDK-Verified Glass Surface, Chat Light/Dark Material Matrix, StatusBar Resolver & Tier 1 XOR Tier 2 Press Interaction

**Files:**
- Create: `d:\Google\LuminaKit\Sources\LKGlassKit\Tokens\LKDesignTokens.swift`
- Create: `d:\Google\LuminaKit\Sources\LKGlassKit\Tokens\LKChatMaterialTokens.swift`
- Create: `d:\Google\LuminaKit\Sources\LKGlassKit\Engine\LKStatusBarContrastResolver.swift`
- Create: `d:\Google\LuminaKit\Sources\LKGlassKit\Engine\LKGlassCapabilityProbe.swift`
- Create: `d:\Google\LuminaKit\Sources\LKGlassKit\Engine\LKGlassSurface.swift`
- Create: `d:\Google\LuminaKit\Sources\LKGlassKit\Interaction\LKGlassPressStateMachine.swift`
- Create: `d:\Google\LuminaKit\Sources\LKGlassKit\Interaction\LKGlassPressAnimator.swift`
- Create: `d:\Google\LuminaKit\Sources\LKGlassKit\Components\LKGlassCircleButton.swift`
- Create: `d:\Google\LuminaKit\Sources\LKGlassKit\Components\LKGlassPillButton.swift`
- Create: `d:\Google\LuminaKit\Sources\LKGlassKit\Components\LKChatBubbleGlassView.swift`
- Create: `d:\Google\LuminaKit\Sources\LKGlassKit\Components\LKSecondaryGlassPill.swift`
- Create: `d:\Google\LuminaKit\Sources\LKGlassKit\Components\LKSolidRedBadge.swift`
- Create: `d:\Google\LuminaKit\Tests\LuminaCoreTests\GlassInteractionAndMaterialTests.swift`

**Interfaces:**
- Consumes: `LuminaCore` (`AppearanceMode`, `MotionTuningParameters`, `LuminanceHysteresisResolver`) + exact Xcode 27 SDK API names verified in Task 1.
- Produces:
  - `LKChatMaterialTokens.bubbleStyle(appearance:direction:backdropLuminance:reduceTransparency:)` (strict unified Light `#111315` ink / Dark `#F5F7FA` ink for BOTH `.incoming` and `.outgoing`)
  - `LKStatusBarContrastResolver.resolve(appearance:topLuminance:) -> LKStatusBarPolarity`
  - `LKGlassCapabilityProbe.resolveTier(nativeAvailable:samplingHealthy:forceFallback:reduceTransparency:) -> LKGlassInteractionTier` (returns `.nativeTier1` even when `reduceTransparency == true` as long as native is available & healthy!)
  - `LKGlassPressStateMachine` (pure Swift testable state machine: `touchDown`, `touchDragExit`, `touchDragEnter`, `touchUpInside`, `touchUpOutside`, `touchCancel` returning exact `PressEffectCommand` with transaction ID lock)
  - UIKit components: `LKGlassSurface`, `LKGlassCircleButton`, `LKGlassPillButton`, `LKChatBubbleGlassView`, `LKSecondaryGlassPill`, `LKSolidRedBadge`

- [ ] **Step 1: Write unit tests in `Tests/LuminaCoreTests/GlassInteractionAndMaterialTests.swift` pinning Review Focus #4 & #5:**
  - Assert Light Mode incoming & outgoing text colors BOTH equal `#111315`; Dark Mode incoming & outgoing text colors BOTH equal `#F5F7FA`.
  - Assert `LKGlassCapabilityProbe.resolveTier(nativeAvailable: true, samplingHealthy: true, forceFallback: false, reduceTransparency: true) == .nativeTier1`.
  - Assert `LKGlassPressStateMachine`: `touchDown` → `.swell`, `touchDragExit` → `.reboundCancel` (0 actions), `touchCancel` → `.reboundCancel` (0 actions), rapid `touchDown`/`touchUpInside` fires exactly 1 action per press, duplicate `touchUpInside` without new `touchDown` fires 0 actions, and Tier 1 mode emits `useTier2Animator == false`.
- [ ] **Step 2: Implement `LKGlassKit` tokens, resolvers, press state machine, Tier 2 fallback animator (1.35x initial swell, single reusable glow layer, zero `0.95x` shrink), and UIKit components using exact verified Task 1 SDK symbols.**
- [ ] **Step 3: Push & verify CI (`swift test` + `xcodebuild` iOS `arm64` + zero-audio guard), update `luminakit_design_spec.md` with any verified SDK symbol adjustments, and commit.**

---

### Task 4: M1-A `FloatingDMNotification` — Host Overlay & Experimental `UIWindow` Mounts, 3-State Fluid Morph Animator & Queue Coordinator

**Files:**
- Create: `d:\Google\LuminaKit\Sources\FloatingDMNotification\DMNotificationMount.swift`
- Create: `d:\Google\LuminaKit\Sources\FloatingDMNotification\LKDMNotificationCardView.swift`
- Create: `d:\Google\LuminaKit\Sources\FloatingDMNotification\LKDMNotificationMorphAnimator.swift`
- Create: `d:\Google\LuminaKit\Sources\FloatingDMNotification\DMNotificationCoordinator.swift`

**Interfaces:**
- Consumes: `LuminaCore` (`DMNotificationQueue`, `DMNotificationPolicy`, `MotionTuningParameters`, `LuminaConfig`), `LKGlassKit` (`LKGlassSurface`, `LKDesignTokens`).
- Produces:
  - `DMNotificationMount` protocol + `HostWindowOverlayMount` (default, pass-through `hitTest` outside card, zero leftover veil) + `DetachedWindowMount` (experimental toggle + automatic fallback to `HostWindowOverlayMount` if sampling anomaly flagged)
  - `LKDMNotificationCardView` (dynamic-island-below `W-20` × `72..82pt` `r=27pt` glass banner, `46pt` squircle avatar with optional subtle brand-neutral icon, sender name, `"现在"`/time, 2-line summary or privacy placeholder, adaptive light/dark contrast)
  - `LKDMNotificationMorphAnimator` (interruptible 3-state timelines: Pop-In `0.55s` quadratic Bézier icon sprout + bidirectional glass expansion; Same-Conv Collapse `0.15s` → Re-Bloom `0.54s`; Reverse Dismiss `0.20s` + swipe-up interactive pan with velocity handoff; Reduce Motion simplified variant)
  - `DMNotificationCoordinator` (manages active single card, FIFO queue, minimum readable dwell timer, auto-dismiss timer, tap-to-expand callback; **zero audio**)

- [ ] **Step 1: Implement `DMNotificationMount.swift` (`HostWindowOverlayMount` + `DetachedWindowMount` with pass-through `PassThroughContainerView` where `hitTest` returns `nil` outside interactive subviews).**
- [ ] **Step 2: Implement `LKDMNotificationCardView.swift` and `LKDMNotificationMorphAnimator.swift` with interruptible `UIViewPropertyAnimator` / `CADisplayLink` arc interpolation and exact teardown cleanup.**
- [ ] **Step 3: Implement `DMNotificationCoordinator.swift` wiring `DMNotificationQueue`, `DMNotificationPolicy`, minimum readable dwell, swipe-up dismiss, and tap-to-expand hook.**
- [ ] **Step 4: Compile on CI (`xcode-27`) and verify zero warnings/errors & zero-audio guard; commit.**

---

### Task 5: M1-B Floating Liquid Glass Chat Window, Shared-Element Transition & Interactive Pull-Down Dismiss (`ChatRoomCanvas` Sandbox Slice)

**Files:**
- Create: `d:\Google\LuminaKit\Sources\ChatRoomCanvas\LKFloatingChatTransition.swift`
- Create: `d:\Google\LuminaKit\Sources\ChatRoomCanvas\FloatingChatDismissCoordinator.swift`
- Create: `d:\Google\LuminaKit\Sources\ChatRoomCanvas\MockFloatingChatViewController.swift`

**Interfaces:**
- Consumes: `LKGlassKit` (`LKChatBubbleGlassView`, `LKSecondaryGlassPill`, `LKGlassCircleButton`, `LKGlassPillButton`, `LKChatMaterialTokens`, `LKStatusBarContrastResolver`), `FloatingDMNotification` (`LKDMNotificationCardView`, `DMNotificationMount`).
- Produces:
  - `LKFloatingChatTransition` (interruptible shared-element morph from banner frame/radius/avatar/title to `32pt`-radius floating glass chat panel + synchronized dim/blur backdrop veil)
  - `FloatingChatDismissCoordinator` (header grabber pull-down gesture tracking scale `1.0 → 0.82`, inverse dim fade, keyboard resign, velocity/progress threshold `> 0.28` or `> 600pt/s` → morph back to banner → Dynamic Island collapse → complete veil teardown & host focus restoration)
  - `MockFloatingChatViewController` (demonstrates unified Light/Dark bubbles for BOTH sides, consecutive avatar merging, `<= 72%` max bubble width, secondary glass quote & timestamp pills, safe-area top nav with non-empty title, real `UITextView` floating glass input bar with keyboard avoidance and zero bleed-through)

- [ ] **Step 1: Implement `MockFloatingChatViewController.swift` with local mock conversation bubbles (zero screenshot/real user copy), Light/Dark unified polarity verification, and real keyboard-avoiding glass input bar.**
- [ ] **Step 2: Implement `LKFloatingChatTransition.swift` and `FloatingChatDismissCoordinator.swift` with complete teardown guarantees (`veil.removeFromSuperview()`, `isUserInteractionEnabled = false`, restore prior host state).**
- [ ] **Step 3: Add unit tests for dismiss decision threshold (`progress` / `velocity`) and verify CI iOS build; commit.**

---

### Task 6: M1-C Complete `LuminaMotionDemo` Standalone App & Final M0+M1 Verification Gate

**Files:**
- Modify: `d:\Google\LuminaKit\Demo\LuminaMotionDemo\Sources\LuminaMotionDemoApp.swift`
- Create: `d:\Google\LuminaKit\Demo\LuminaMotionDemo\Sources\DemoCanvasBackdropView.swift`
- Create: `d:\Google\LuminaKit\Demo\LuminaMotionDemo\Sources\MotionDemoRootViewController.swift`
- Create: `d:\Google\LuminaKit\Demo\LuminaMotionDemo\Sources\MotionTuningDrawerViewController.swift`

**Interfaces:**
- Consumes: `LuminaCore`, `LKGlassKit`, `FloatingDMNotification`, `ChatRoomCanvas`.
- Produces: Complete standalone installable `LuminaMotionDemo-unsigned.ipa` exercising every item in Spec §5 M1 checklist:
  1. Trigger notification pop-in (`触发通知弹出`)
  2. Trigger same-conversation refresh (`触发同会话刷新`)
  3. Simulate different-conversation arrival (`模拟不同会话到达` — tests FIFO queue + `2.2s` min dwell + coalescing)
  4. Trigger dismiss (`触发收起`)
  5. Tap settled card → shared-element expand to mock floating glass chat window → interactive pull-down dismiss
  6. Button press playground: Tier 1 Native Glass (`UIButton.Configuration.glass()` / `UIGlassEffect.isInteractive`) vs Tier 2 Fallback toggle across circular back/search/menu/plus and pill buttons, with rapid-tap counter & drag-out cancel verification
  7. Environment switches: Bright/Dark colorful procedural demo wallpaper (no bundled screenshots!), System/Light/Dark appearance, Host Overlay vs Detached `UIWindow` mount + sampling-anomaly fallback simulator, Reduce Motion toggle, Reduce Transparency toggle, Mid-flight interrupt stress button, Live timing/geometry tuning drawer (`autoDismiss` 2–10s default 5.0s, `minDwell` 2.2s, `ttl` 15.0s), toggleable **60/120Hz FPS / hitch / memory HUD**, and **100% silence**.

- [ ] **Step 1: Implement `DemoCanvasBackdropView.swift` (pure CoreGraphics/CAGradientLayer procedural bright & dark colorful abstract canvases so real Liquid Glass optical refraction is immediately visible without bundling any third-party wallpaper).**
- [ ] **Step 2: Implement `MotionDemoRootViewController.swift` and `MotionTuningDrawerViewController.swift` exposing all M1 verification triggers, counters, mount toggles, and live parameter display.**
- [ ] **Step 3: Run full CI workflow on `xcode-27`: verify zero-audio check, `swift test` (100% pass), `LuminaKit.dylib`, `LuminaKitResources.bundle`, and `LuminaMotionDemo-unsigned.ipa` build & packaging.**
- [ ] **Step 4: Sync verified SDK API findings into `luminakit_design_spec.md` and present downloadable CI artifacts + signing instructions to user; STOP before M2 until user confirms M1 on-device feel.**
