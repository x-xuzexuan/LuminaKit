import Foundation
import XCTest
@testable import LuminaCore

final class LuminaCoreTests: XCTestCase {

    // MARK: - 1. Config Serialization, Clamping & Reset

    func testConfigJSONRoundTripClampingAndReset() throws {
        var config = LuminaConfig.default
        config.dmNotification.autoDismissSeconds = 25.0 // out of range
        config.backdrop.blurRadius = -4.0
        config.appearanceMode = .light
        config.mainPageBrightWallpaperStrategy = .darkVeil
        config.dmNotification.showMessagePreview = false

        let clamped = config.clamped()
        XCTAssertEqual(clamped.dmNotification.autoDismissSeconds, 10.0)
        XCTAssertEqual(clamped.backdrop.blurRadius, 0.0)
        XCTAssertFalse(clamped.recallVaultEnabled)
        XCTAssertFalse(clamped.dmNotification.hapticsEnabled)

        let data = try JSONEncoder().encode(clamped)
        let decoded = try JSONDecoder().decode(LuminaConfig.self, from: data)
        XCTAssertEqual(decoded, clamped)

        var mutable = decoded
        mutable.resetToDefaults()
        XCTAssertEqual(mutable, LuminaConfig.default)
        XCTAssertEqual(mutable.dmNotification.autoDismissSeconds, 5.0)
        XCTAssertEqual(mutable.dmNotification.mountMode, .hostOverlay)
    }

    func testConfigStorePersistenceAndReset() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LuminaCoreTests-\(UUID().uuidString)", isDirectory: true)
        let fileURL = tempDir.appendingPathComponent("config.json")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = LuminaConfigStore(storageURL: fileURL)
        store.update { cfg in
            cfg.dmNotification.autoDismissSeconds = 1.0 // clamps to 2.0
            cfg.appearanceMode = .dark
        }
        XCTAssertEqual(store.config.dmNotification.autoDismissSeconds, 2.0)

        let reloaded = LuminaConfigStore(storageURL: fileURL)
        XCTAssertEqual(reloaded.config.dmNotification.autoDismissSeconds, 2.0)
        XCTAssertEqual(reloaded.config.appearanceMode, .dark)

        reloaded.resetToDefaults()
        XCTAssertEqual(reloaded.config, LuminaConfig.default)
    }

    // MARK: - 2. 5-Scope Router & Appearance Manager

    func testSixScopeRouterIsolation() {
        XCTAssertEqual(SceneScope.allCases, [.homeFeed, .messages, .chatRoom, .profileSelf, .profileOther, .other])
        let router = SceneContextRouter()
        XCTAssertEqual(router.currentScope, .other)
        XCTAssertFalse(router.isViewingConversation("conv-A"))

        router.update(scope: .chatRoom, conversationID: "conv-A")
        XCTAssertTrue(router.isViewingConversation("conv-A"))
        XCTAssertFalse(router.isViewingConversation("conv-B"))

        // Non-chat scopes clear activeConversationID automatically.
        router.update(scope: .homeFeed, conversationID: "conv-A")
        XCTAssertNil(router.currentState.activeConversationID)
        XCTAssertFalse(router.isViewingConversation("conv-A"))
    }

    func testAppearanceManagerResolution() {
        let manager = AppearanceManager(mode: .system, systemStyle: .dark)
        XCTAssertEqual(manager.resolvedStyle, .dark)

        manager.updateSystemStyle(.light)
        XCTAssertEqual(manager.resolvedStyle, .light)

        manager.updateMode(.dark)
        XCTAssertEqual(manager.resolvedStyle, .dark)

        manager.updateMode(.light)
        XCTAssertEqual(manager.resolvedStyle, .light)
    }

    // MARK: - 3. Review Focus #1: Same-Conversation Burst & Different-Conversation FIFO Queue

    func testSameConversationBurstCoalescesToLatest() {
        let queue = DMNotificationQueue()
        let first = DMNotificationPayload(
            id: "m1", conversationID: "conv-A", senderName: "Alex",
            messagePreview: "Hi 1", receivedAt: 10.0
        )
        XCTAssertEqual(queue.enqueue(first, now: 10.0), .presentNow(first))

        var latest = first
        for i in 2...6 {
            let next = DMNotificationPayload(
                id: "m\(i)", conversationID: "conv-A", senderName: "Alex",
                messagePreview: "Hi \(i)", receivedAt: 10.0 + Double(i) * 0.1
            )
            latest = next
            XCTAssertEqual(
                queue.enqueue(next, now: next.receivedAt),
                .collapseAndRebloomSameConversation(next)
            )
        }

        XCTAssertTrue(queue.pendingQueue.isEmpty)
        if case .showing(let active, _) = queue.state {
            XCTAssertEqual(active, latest)
        } else {
            XCTFail("Expected .showing state with latest coalesced payload")
        }
    }

    func testDifferentConversationFIFOQueueDwellCoalescingTTLCap() {
        let queue = DMNotificationQueue()
        let a1 = DMNotificationPayload(
            id: "a1", conversationID: "conv-A", senderName: "A",
            messagePreview: "Msg A", receivedAt: 0.0
        )
        XCTAssertEqual(queue.enqueue(a1, now: 0.0), .presentNow(a1))

        // B arrives at t=0.5s: must NOT immediately preempt A.
        let b1 = DMNotificationPayload(
            id: "b1", conversationID: "conv-B", senderName: "B",
            messagePreview: "Msg B1", receivedAt: 0.5
        )
        XCTAssertEqual(queue.enqueue(b1, now: 0.5), .enqueuedSilently(queueCount: 1))
        XCTAssertEqual(queue.tick(now: 2.1), .noop)

        // Duplicate B2 coalesces in-place preserving slot 0.
        let b2 = DMNotificationPayload(
            id: "b2", conversationID: "conv-B", senderName: "B",
            messagePreview: "Msg B2", receivedAt: 1.0
        )
        XCTAssertEqual(queue.enqueue(b2, now: 1.0), .enqueuedSilently(queueCount: 1))
        XCTAssertEqual(queue.pendingQueue.first, b2)

        // Add C, D, E -> cap is 3, so oldest (B2) drops when E arrives.
        let c1 = DMNotificationPayload(id: "c1", conversationID: "conv-C", senderName: "C", messagePreview: "C", receivedAt: 1.1)
        let d1 = DMNotificationPayload(id: "d1", conversationID: "conv-D", senderName: "D", messagePreview: "D", receivedAt: 1.2)
        let e1 = DMNotificationPayload(id: "e1", conversationID: "conv-E", senderName: "E", messagePreview: "E", receivedAt: 1.3)
        _ = queue.enqueue(c1, now: 1.1)
        _ = queue.enqueue(d1, now: 1.2)
        XCTAssertEqual(queue.enqueue(e1, now: 1.3), .enqueuedSilently(queueCount: 3))
        XCTAssertEqual(queue.pendingQueue.map(\.conversationID), ["conv-C", "conv-D", "conv-E"])

        // At t=2.2s (minReadableDwell reached), transitions from A to C.
        XCTAssertEqual(queue.tick(now: 2.2), .transitionToNext(c1))
        XCTAssertEqual(queue.pendingQueue.map(\.conversationID), ["conv-D", "conv-E"])

        // Advance past TTL (> 15s since D & E received at 1.2/1.3): expired items purged and C auto-dismisses.
        XCTAssertEqual(queue.tick(now: 17.5), .dismissCurrent)
        XCTAssertEqual(queue.state, .idle)
        XCTAssertTrue(queue.pendingQueue.isEmpty)
    }

    func testAutoDismissDefault5Seconds() {
        let queue = DMNotificationQueue()
        let msg = DMNotificationPayload(
            id: "m1", conversationID: "conv-A", senderName: "A",
            messagePreview: "Hello", receivedAt: 100.0
        )
        _ = queue.enqueue(msg, now: 100.0)
        XCTAssertEqual(queue.tick(now: 104.9), .noop)
        XCTAssertEqual(queue.tick(now: 105.0), .dismissCurrent)
        XCTAssertEqual(queue.state, .idle)
    }

    // MARK: - 4. v5.1 Queue Suspension State Machine on Floating Chat Open/Close

    func testQueueSuspendsOnFloatingChatAndResumesOnlyNonExpiredHeadOnSafeScene() {
        let queue = DMNotificationQueue()
        let a1 = DMNotificationPayload(id: "a1", conversationID: "conv-A", senderName: "A", messagePreview: "A", receivedAt: 0.0)
        _ = queue.enqueue(a1, now: 0.0)

        // User taps A -> floating chat opens -> queue suspended.
        queue.suspendForFloatingChat(conversationID: "conv-A")
        XCTAssertEqual(queue.state, .suspendedForChat(activeConversationID: "conv-A"))

        // Same conversation A while viewing A -> noop.
        let a2 = DMNotificationPayload(id: "a2", conversationID: "conv-A", senderName: "A", messagePreview: "A2", receivedAt: 1.0)
        XCTAssertEqual(queue.enqueue(a2, now: 1.0), .noop)

        // B arrives early (t=1.0, will expire at t=17.0); C arrives fresh (t=14.0, valid at t=17.0).
        let b1 = DMNotificationPayload(id: "b1", conversationID: "conv-B", senderName: "B", messagePreview: "Old B", receivedAt: 1.0)
        let c1 = DMNotificationPayload(id: "c1", conversationID: "conv-C", senderName: "C", messagePreview: "Fresh C", receivedAt: 14.0)
        XCTAssertEqual(queue.enqueue(b1, now: 1.0), .enqueuedSilently(queueCount: 1))
        XCTAssertEqual(queue.enqueue(c1, now: 14.0), .enqueuedSilently(queueCount: 2))

        // Tick while suspended does nothing (no popup over floating chat!).
        XCTAssertEqual(queue.tick(now: 15.0), .noop)

        // User exits floating chat at t=17.0 back to safe allowlist scene:
        // B (age 16s > 15s TTL) is purged; C (age 3s) is scheduled after 0.25s delay.
        XCTAssertEqual(
            queue.resumeAfterFloatingChatExit(now: 17.0, isSafeAllowlistScene: true),
            .scheduleResumeHead(c1, delay: 0.25)
        )
        XCTAssertEqual(queue.tick(now: 17.20), .noop)
        XCTAssertEqual(queue.tick(now: 17.25), .presentNow(c1))
    }

    func testQueueDiscardsPendingOnUnsafeSceneExit() {
        let queue = DMNotificationQueue()
        let a1 = DMNotificationPayload(id: "a1", conversationID: "conv-A", senderName: "A", messagePreview: "A", receivedAt: 0.0)
        _ = queue.enqueue(a1, now: 0.0)
        queue.suspendForFloatingChat(conversationID: "conv-A")

        let b1 = DMNotificationPayload(id: "b1", conversationID: "conv-B", senderName: "B", messagePreview: "B", receivedAt: 1.0)
        _ = queue.enqueue(b1, now: 1.0)

        // Exit lands on unknown/unsafe scene -> discard queued items silently (never replay stale/unsafe).
        XCTAssertEqual(
            queue.resumeAfterFloatingChatExit(now: 2.0, isSafeAllowlistScene: false),
            .noop
        )
        XCTAssertEqual(queue.state, .idle)
        XCTAssertTrue(queue.pendingQueue.isEmpty)
    }

    // MARK: - 5. Review Focus #2: Foreground Allowlist + Fail-Closed Suppression Policy

    func testAllowlistAndFailClosedSuppressionPolicy() {
        let settings = DMNotificationSettings.default

        // Unknown scene fails closed.
        XCTAssertEqual(
            DMNotificationPolicy.evaluate(
                context: DMNotificationContext(safeScene: .unknown),
                incomingConversationID: "conv-B",
                config: settings
            ),
            .suppress(reason: .unknownSceneFailClosed)
        )

        // Hard security overlays always suppress.
        for overlay in [
            HardSuppressedOverlay.loginOrAuth,
            .verificationOrOTP,
            .faceVerification,
            .paymentOrCheckout,
            .orderConfirmation,
            .inAppPurchase,
            .systemPermissionPrompt,
        ] {
            let ctx = DMNotificationContext(safeScene: .homeFeedPortrait, activeHardOverlays: [overlay])
            XCTAssertEqual(
                DMNotificationPolicy.evaluate(context: ctx, incomingConversationID: "conv-B", config: settings),
                .suppress(reason: .hardSecurityOverlay)
            )
        }

        // Default suppressed states: live, camera, alert, landscape video.
        XCTAssertEqual(
            DMNotificationPolicy.evaluate(
                context: DMNotificationContext(safeScene: .homeFeedPortrait, activeDefaultSuppressedStates: [.liveStreaming]),
                incomingConversationID: "conv-B",
                config: settings
            ),
            .suppress(reason: .liveOrCameraActive)
        )
        XCTAssertEqual(
            DMNotificationPolicy.evaluate(
                context: DMNotificationContext(safeScene: .homeFeedPortrait, activeDefaultSuppressedStates: [.landscapeFullscreenVideo]),
                incomingConversationID: "conv-B",
                config: settings
            ),
            .suppress(reason: .landscapeFullscreenVideo)
        )
        XCTAssertEqual(
            DMNotificationPolicy.evaluate(
                context: DMNotificationContext(safeScene: .homeFeedPortrait, hasUnrecognizedModalPresented: true),
                incomingConversationID: "conv-B",
                config: settings
            ),
            .suppress(reason: .unrecognizedModalFailClosed)
        )

        // Same conversation in normal chat room suppresses.
        XCTAssertEqual(
            DMNotificationPolicy.evaluate(
                context: DMNotificationContext(
                    safeScene: .normalChatRoom,
                    activeConversationID: "conv-A",
                    inputClassification: .normalChatComposer
                ),
                incomingConversationID: "conv-A",
                config: settings
            ),
            .suppress(reason: .sameConversationActive)
        )

        // Normal chat typing for ANOTHER conversation allows non-focus banner!
        XCTAssertEqual(
            DMNotificationPolicy.evaluate(
                context: DMNotificationContext(
                    safeScene: .normalChatRoom,
                    activeConversationID: "conv-A",
                    inputClassification: .normalChatComposer
                ),
                incomingConversationID: "conv-B",
                config: settings
            ),
            .allow(stealsFocus: false)
        )

        // Sensitive / search / ambiguous input fails closed.
        XCTAssertEqual(
            DMNotificationPolicy.evaluate(
                context: DMNotificationContext(safeScene: .messagesList, inputClassification: .searchField),
                incomingConversationID: "conv-B",
                config: settings
            ),
            .suppress(reason: .sensitiveOrSearchInput)
        )
        XCTAssertEqual(
            DMNotificationPolicy.evaluate(
                context: DMNotificationContext(safeScene: .messagesList, inputClassification: .ambiguous),
                incomingConversationID: "conv-B",
                config: settings
            ),
            .suppress(reason: .ambiguousInputFailClosed)
        )
    }

    // MARK: - 6. Review Focus #3 & v5.1: Zone Luminance Hysteresis, WCAG Contrast & Dynamic Video Lock

    func testLuminanceHysteresisSequence() {
        let resolver = LuminanceHysteresisResolver()
        let sequence = [0.20, 0.40, 0.45, 0.41, 0.50, 0.40, 0.35]
        var polarity: TextPolarity = .lightInkOnDarkGlass
        var outputs: [TextPolarity] = []

        for lum in sequence {
            polarity = resolver.resolve(luminance: lum, currentPolarity: polarity)
            outputs.append(polarity)
        }

        XCTAssertEqual(outputs, [
            .lightInkOnDarkGlass, // 0.20
            .lightInkOnDarkGlass, // 0.40 (< 0.48)
            .lightInkOnDarkGlass, // 0.45 (< 0.48)
            .lightInkOnDarkGlass, // 0.41 (< 0.48)
            .darkInkOnLightGlass, // 0.50 (>= 0.48 -> switches!)
            .darkInkOnLightGlass, // 0.40 (> 0.36 -> stays!)
            .lightInkOnDarkGlass, // 0.35 (<= 0.36 -> switches back!)
        ])
    }

    func testPerZoneLuminanceAndDynamicVideoPolarityLock() {
        let resolver = LuminanceHysteresisResolver()
        let mixedZones = ZoneLuminanceSnapshot(topChrome: 0.80, middleContent: 0.20, bottomDock: 0.72)

        // Profile page evaluates each zone independently (bright top/bottom -> dark ink, dark middle -> light ink).
        let profileResult = resolver.resolveZones(
            snapshot: mixedZones,
            current: .uniform(.lightInkOnDarkGlass),
            scope: .profileSelf,
            strategy: .smartInvert,
            appearanceStyle: .dark,
            isDynamicVideoPlaying: false
        )
        XCTAssertEqual(profileResult.topChrome, .darkInkOnLightGlass)
        XCTAssertEqual(profileResult.middleContent, .lightInkOnDarkGlass)
        XCTAssertEqual(profileResult.bottomDock, .darkInkOnLightGlass)

        // Home feed with dynamic playing video locks polarity statically (zero frame-by-frame flip).
        let homeVideoResult = resolver.resolveZones(
            snapshot: mixedZones,
            current: profileResult,
            scope: .homeFeed,
            strategy: .smartInvert,
            appearanceStyle: .light,
            isDynamicVideoPlaying: true
        )
        XCTAssertEqual(homeVideoResult, .uniform(.lightInkOnDarkGlass))

        // Chat room ignores Smart Invert and strictly follows Light/Dark mode.
        let chatLight = resolver.resolveZones(
            snapshot: .uniform(0.10),
            current: .uniform(.lightInkOnDarkGlass),
            scope: .chatRoom,
            strategy: .smartInvert,
            appearanceStyle: .light,
            isDynamicVideoPlaying: false
        )
        XCTAssertEqual(chatLight, .uniform(.darkInkOnLightGlass))
    }

    func testWCAGContrastChecks() {
        let lightInk = RGBColor(hex: 0xF5F7FA)
        let darkInk = RGBColor(hex: 0x111315)
        let milkyGlassSurface = RGBColor(r: 0.90, g: 0.91, b: 0.93)
        let smokedGlassSurface = RGBColor(r: 0.14, g: 0.15, b: 0.17)

        XCTAssertTrue(WCAGContrastChecker.meetsBodyStandard(foreground: darkInk, background: milkyGlassSurface))
        XCTAssertTrue(WCAGContrastChecker.meetsBodyStandard(foreground: lightInk, background: smokedGlassSurface))
        // White text on milky glass MUST fail body contrast (the bug from Image 4).
        XCTAssertFalse(WCAGContrastChecker.meetsBodyStandard(foreground: lightInk, background: milkyGlassSurface))
    }

    func testDecoupledDualSpringProfileDefaultsAndClamping() {
        let defaults = MotionTuningParameters.m1InitialDefaults
        XCTAssertEqual(defaults.bannerTopGapBelowSafeArea, 2.0, accuracy: 0.001)
        // Native iOS 27 cadence: vertical drop/stretch spring is faster & bouncier than horizontal unfurl spring.
        XCTAssertLessThan(defaults.verticalPopInDuration, defaults.horizontalPopInDuration)
        XCTAssertGreaterThan(defaults.verticalPopInBounce, defaults.horizontalPopInBounce)
        XCTAssertEqual(defaults.verticalPopInBounce, 0.40, accuracy: 0.001)
        XCTAssertEqual(defaults.horizontalPopInBounce, 0.30, accuracy: 0.001)

        var extreme = defaults
        extreme.popInSpringDamping = 0.10 // clamps to 0.50 -> verticalBounce 0.50
        extreme.bannerTopGapBelowSafeArea = -10.0 // clamps to 0.0
        let clamped = extreme.clamped()
        XCTAssertEqual(clamped.popInSpringDamping, 0.50, accuracy: 0.001)
        XCTAssertEqual(clamped.verticalPopInBounce, 0.50, accuracy: 0.001)
        XCTAssertEqual(clamped.bannerTopGapBelowSafeArea, 0.0, accuracy: 0.001)
    }

    func testGlobalGlassMaterialSettingsQuantizationAndRoundTrip() throws {
        var config = LuminaConfig.default
        XCTAssertEqual(config.glassMaterial.transparencyPercent, 90)
        XCTAssertEqual(config.glassMaterial.tintDensityPercent, 10)
        XCTAssertEqual(config.glassMaterial.tierDescription, "极清透明")

        config.glassMaterial.transparency = 1.42
        XCTAssertEqual(config.clamped().glassMaterial.transparencyPercent, 100)
        config.glassMaterial.transparency = -0.3
        XCTAssertEqual(config.clamped().glassMaterial.transparencyPercent, 0)
        config.glassMaterial.transparency = 0.726
        let q = config.clamped().glassMaterial
        XCTAssertEqual(q.transparencyPercent, 73)
        XCTAssertEqual(q.tintDensityPercent, 27)
        XCTAssertEqual(q.tierDescription, "柔润通透")

        let data = try JSONEncoder().encode(config.clamped())
        let decoded = try JSONDecoder().decode(LuminaConfig.self, from: data)
        XCTAssertEqual(decoded.glassMaterial, q)
    }
}
