import XCTest
@testable import LuminaCore
@testable import LKGlassKit

final class GlassInteractionAndMaterialTests: XCTestCase {

    // MARK: - Review Focus #4: Strict Unified Light/Dark Chat Bubble Polarity

    func testLightModeBothSidesUseNearBlackInkAndPassWCAGOnBrightWallpaper() {
        let brightYellowBackdrop = RGBColor(r: 0.96, g: 0.89, b: 0.42)
        let incoming = LKChatMaterialTokens.bubbleStyle(
            appearance: .light,
            direction: .incoming,
            backdropLuminance: brightYellowBackdrop.relativeLuminance,
            reduceTransparency: false
        )
        let outgoing = LKChatMaterialTokens.bubbleStyle(
            appearance: .light,
            direction: .outgoing,
            backdropLuminance: brightYellowBackdrop.relativeLuminance,
            reduceTransparency: false
        )

        // Both sides MUST use #111315 (never white text on milky white glass!).
        XCTAssertEqual(incoming.textColor.hexRGB, 0x111315)
        XCTAssertEqual(outgoing.textColor.hexRGB, 0x111315)

        // Both bubbles must achieve WCAG body contrast >= 4.5:1 even over bright yellow wallpaper.
        let incomingEffectiveBg = incoming.glassTintColor.composited(over: brightYellowBackdrop)
        let outgoingEffectiveBg = outgoing.glassTintColor.composited(over: brightYellowBackdrop)
        XCTAssertTrue(WCAGContrastChecker.meetsBodyStandard(foreground: incoming.textColor.rgbColor, background: incomingEffectiveBg))
        XCTAssertTrue(WCAGContrastChecker.meetsBodyStandard(foreground: outgoing.textColor.rgbColor, background: outgoingEffectiveBg))
    }

    func testDarkModeBothSidesUseCrispWhiteInkAndPassWCAG() {
        let darkBackdrop = RGBColor(r: 0.10, g: 0.12, b: 0.18)
        let incoming = LKChatMaterialTokens.bubbleStyle(
            appearance: .dark,
            direction: .incoming,
            backdropLuminance: darkBackdrop.relativeLuminance,
            reduceTransparency: false
        )
        let outgoing = LKChatMaterialTokens.bubbleStyle(
            appearance: .dark,
            direction: .outgoing,
            backdropLuminance: darkBackdrop.relativeLuminance,
            reduceTransparency: false
        )

        // Both sides MUST use #F5F7FA on dark smoked glass.
        XCTAssertEqual(incoming.textColor.hexRGB, 0xF5F7FA)
        XCTAssertEqual(outgoing.textColor.hexRGB, 0xF5F7FA)

        let incomingEffectiveBg = incoming.glassTintColor.composited(over: darkBackdrop)
        let outgoingEffectiveBg = outgoing.glassTintColor.composited(over: darkBackdrop)
        XCTAssertTrue(WCAGContrastChecker.meetsBodyStandard(foreground: incoming.textColor.rgbColor, background: incomingEffectiveBg))
        XCTAssertTrue(WCAGContrastChecker.meetsBodyStandard(foreground: outgoing.textColor.rgbColor, background: outgoingEffectiveBg))
    }

    // MARK: - Review Focus #5: Tier 1 Native XOR Tier 2 Fallback & Reduce Transparency Rule

    func testReduceTransparencyKeepsTier1WhenNativeIsHealthy() {
        XCTAssertEqual(
            LKGlassCapabilityProbe.resolveTier(
                nativeAvailable: true,
                samplingHealthy: true,
                forceFallback: false,
                reduceTransparency: true
            ),
            .nativeTier1
        )
    }

    func testSamplingAnomalyOrForceFallbackSwitchesToTier2() {
        XCTAssertEqual(
            LKGlassCapabilityProbe.resolveTier(
                nativeAvailable: true,
                samplingHealthy: false,
                forceFallback: false,
                reduceTransparency: false
            ),
            .fallbackTier2
        )
        XCTAssertEqual(
            LKGlassCapabilityProbe.resolveTier(
                nativeAvailable: true,
                samplingHealthy: true,
                forceFallback: true,
                reduceTransparency: false
            ),
            .fallbackTier2
        )
    }

    func testPressStateMachineTier2SwellDragOutCancelAndSingleFireLock() {
        let sm = LKGlassPressStateMachine(tier: .fallbackTier2)

        // 1. TouchDown immediately swells outward without firing action.
        let down1 = sm.handle(.touchDown)
        XCTAssertEqual(down1.visualEffect, .swell)
        XCTAssertFalse(down1.shouldFireAction)
        XCTAssertTrue(down1.useTier2Animator)

        // 2. DragExit rebounds cleanly and fires 0 actions.
        let dragExit = sm.handle(.touchDragExit)
        XCTAssertEqual(dragExit.visualEffect, .reboundCancel)
        XCTAssertFalse(dragExit.shouldFireAction)

        // 3. TouchUpOutside after dragExit fires 0 actions.
        let upOutside = sm.handle(.touchUpOutside)
        XCTAssertFalse(upOutside.shouldFireAction)
        XCTAssertEqual(sm.phase, .idle)

        // 4. TouchDown -> TouchCancel rebounds with 0 actions.
        _ = sm.handle(.touchDown)
        let cancel = sm.handle(.touchCancel)
        XCTAssertEqual(cancel.visualEffect, .reboundCancel)
        XCTAssertFalse(cancel.shouldFireAction)

        // 5. Valid press: TouchDown -> TouchUpInside fires exactly 1 action; duplicate TouchUpInside fires 0.
        let down2 = sm.handle(.touchDown)
        let up2 = sm.handle(.touchUpInside)
        XCTAssertEqual(up2.visualEffect, .reboundCommit)
        XCTAssertTrue(up2.shouldFireAction)
        XCTAssertEqual(up2.transactionID, down2.transactionID)

        let strayDuplicate = sm.handle(.touchUpInside)
        XCTAssertFalse(strayDuplicate.shouldFireAction)
        XCTAssertEqual(strayDuplicate.visualEffect, .none)

        // 6. Rapid 5x tap sequence fires exactly 5 actions (1 per press).
        var firedCount = 0
        for _ in 0..<5 {
            _ = sm.handle(.touchDown)
            if sm.handle(.touchUpInside).shouldFireAction {
                firedCount += 1
            }
        }
        XCTAssertEqual(firedCount, 5)
    }

    func testPressStateMachineTier1StrictlyBypassesTier2Animator() {
        let sm = LKGlassPressStateMachine(tier: .nativeTier1)

        let down = sm.handle(.touchDown)
        XCTAssertFalse(down.useTier2Animator)
        XCTAssertEqual(down.visualEffect, .none)
        XCTAssertFalse(down.shouldFireAction)

        let up = sm.handle(.touchUpInside)
        XCTAssertFalse(up.useTier2Animator)
        XCTAssertEqual(up.visualEffect, .none)
        XCTAssertTrue(up.shouldFireAction)
    }

    func testStatusBarContrastResolver() {
        let lightBright = LKStatusBarContrastResolver.resolve(appearance: .light, topLuminance: 0.85)
        XCTAssertEqual(lightBright.polarity, .darkContent)
        XCTAssertFalse(lightBright.needsTopProtectiveScrim)

        let darkBright = LKStatusBarContrastResolver.resolve(appearance: .dark, topLuminance: 0.85)
        XCTAssertEqual(darkBright.polarity, .lightContent)
        XCTAssertTrue(darkBright.needsTopProtectiveScrim)

        let darkNormal = LKStatusBarContrastResolver.resolve(appearance: .dark, topLuminance: 0.20)
        XCTAssertEqual(darkNormal.polarity, .lightContent)
        XCTAssertFalse(darkNormal.needsTopProtectiveScrim)
    }

    func testGlobalGlassMaterialCurveAndChatWCAGAcrossFullRange() {
        // 100% transparency -> pure `.clear` glass with zero Tier 1 tint washout.
        let crystal = LKGlobalGlassMaterialCurve.resolve(transparency: 1.0, isDark: false)
        XCTAssertTrue(crystal.useClearGlassStyle)
        XCTAssertEqual(crystal.tier1TintAlpha, 0.0, accuracy: 0.0001)
        XCTAssertEqual(crystal.buttonTintAlpha, 0.0, accuracy: 0.0001)

        // Strict C0 continuity & zero substrate cliff across EVERY 1% step from 100% down to 0% (including 55% -> 54%).
        for isDark in [false, true] {
            var previous = LKGlobalGlassMaterialCurve.resolve(transparency: 1.0, isDark: isDark)
            for pct in stride(from: 99, through: 0, by: -1) {
                let current = LKGlobalGlassMaterialCurve.resolve(transparency: Double(pct) / 100.0, isDark: isDark)
                XCTAssertTrue(current.useClearGlassStyle, "Substrate must stay continuous at \(pct)%")
                XCTAssertGreaterThanOrEqual(current.tier1TintAlpha, previous.tier1TintAlpha)
                XCTAssertLessThanOrEqual(
                    current.tier1TintAlpha - previous.tier1TintAlpha,
                    0.015,
                    "Discontinuity detected at \(pct + 1)% -> \(pct)%"
                )
                XCTAssertGreaterThanOrEqual(current.tier2TintAlpha, previous.tier2TintAlpha)
                XCTAssertLessThanOrEqual(current.tier2TintAlpha - previous.tier2TintAlpha, 0.015)
                XCTAssertGreaterThanOrEqual(current.buttonTintAlpha, previous.buttonTintAlpha)
                XCTAssertLessThanOrEqual(current.buttonTintAlpha - previous.buttonTintAlpha, 0.015)
                previous = current
            }
            XCTAssertGreaterThan(previous.tier1TintAlpha, 0.65)
            XCTAssertGreaterThan(previous.buttonTintAlpha, 0.45)
        }

        // Chat bubbles MUST remain WCAG >= 4.5:1 across BOTH 100% clear AND 0% tinted extremes (including 55%/54%)!
        let brightBackdrop = RGBColor(r: 0.96, g: 0.89, b: 0.42)
        let darkBackdrop = RGBColor(r: 0.10, g: 0.12, b: 0.18)
        for globalTrans in [1.0, 0.90, 0.55, 0.54, 0.50, 0.0] {
            for backdrop in [brightBackdrop, darkBackdrop] {
                for dir in [LKMessageDirection.incoming, .outgoing] {
                    let lightBubble = LKChatMaterialTokens.bubbleStyle(
                        appearance: .light,
                        direction: dir,
                        backdropLuminance: backdrop.relativeLuminance,
                        globalTransparency: globalTrans
                    )
                    XCTAssertEqual(lightBubble.textColor.hexRGB, 0x111315)
                    let lightBg = lightBubble.glassTintColor.composited(over: backdrop)
                    XCTAssertTrue(
                        WCAGContrastChecker.meetsBodyStandard(foreground: lightBubble.textColor.rgbColor, background: lightBg),
                        "Light chat bubble failed WCAG at trans=\(globalTrans) lum=\(backdrop.relativeLuminance)"
                    )

                    let darkBubble = LKChatMaterialTokens.bubbleStyle(
                        appearance: .dark,
                        direction: dir,
                        backdropLuminance: backdrop.relativeLuminance,
                        globalTransparency: globalTrans
                    )
                    XCTAssertEqual(darkBubble.textColor.hexRGB, 0xF5F7FA)
                    let darkBg = darkBubble.glassTintColor.composited(over: backdrop)
                    XCTAssertTrue(
                        WCAGContrastChecker.meetsBodyStandard(foreground: darkBubble.textColor.rgbColor, background: darkBg),
                        "Dark chat bubble failed WCAG at trans=\(globalTrans) lum=\(backdrop.relativeLuminance)"
                    )
                }
            }
        }
    }

    func testProfilePreviewBackdropAndAdaptiveInkResolver() {
        // Dimming scales effective 3-zone luminance proportionally.
        let brightParams = LKBackdropRenderParameters(
            hasCustomImage: false,
            fallbackPalette: .brightPainterly,
            blurStrength: 0.35,
            dimmingStrength: 0.50
        )
        XCTAssertEqual(brightParams.effectiveZoneLuminance.topChrome, 0.42, accuracy: 0.001)
        XCTAssertEqual(brightParams.effectiveZoneLuminance.middleContent, 0.40, accuracy: 0.001)

        // Bright wallpaper + pure transparent glass (alpha 0) -> dark ink for crisp legibility.
        let clearOnBright = LKPreviewAdaptiveInkResolver.resolveGlassInkPolarity(
            backdropLuminance: 0.85,
            glassTintAlpha: 0.0,
            isDarkGlassTint: true,
            current: .lightInkOnDarkGlass
        )
        XCTAssertEqual(clearOnBright, .darkInkOnLightGlass)

        // Bright wallpaper + heavy Dark Mode tinted glass (0% transparency, alpha 0.74) -> switches back to white ink!
        let heavyDarkOnBright = LKPreviewAdaptiveInkResolver.resolveGlassInkPolarity(
            backdropLuminance: 0.85,
            glassTintAlpha: 0.74,
            isDarkGlassTint: true,
            current: .darkInkOnLightGlass
        )
        XCTAssertEqual(heavyDarkOnBright, .lightInkOnDarkGlass)

        // Dark wallpaper + heavy Light Mode tinted glass (0% transparency, alpha 0.72) -> switches to dark ink!
        let heavyLightOnDark = LKPreviewAdaptiveInkResolver.resolveGlassInkPolarity(
            backdropLuminance: 0.14,
            glassTintAlpha: 0.72,
            isDarkGlassTint: false,
            current: .lightInkOnDarkGlass
        )
        XCTAssertEqual(heavyLightOnDark, .darkInkOnLightGlass)

        // Clean-room profile snapshot provides 4 stat columns, 6 tabs, and >= 9 works for smooth vertical scroll preview.
        let snapshot = LKProfilePreviewSnapshot.cleanRoomDefault
        XCTAssertEqual(snapshot.stats.count, 4)
        XCTAssertEqual(snapshot.tabs.count, 6)
        XCTAssertGreaterThanOrEqual(snapshot.works.count, 9)
    }

    func testTier1SubstrateKeyRemainsInvariantAcrossTransparencyAndAppearance() {
        // Tier 1 UIGlassEffect substrate MUST remain identical across Light/Dark and 0%..100% transparency
        // so `visualEffectView.effect` is NEVER torn down on finger-up (zero 1-frame blackout flash).
        let baseKey = LKGlassSubstrateKey(tier: .nativeTier1, styleVariant: .clear, isInteractive: false, isDark: false)
        for isDark in [false, true] {
            for pct in [100, 90, 55, 54, 30, 0] {
                let optics = LKGlobalGlassMaterialCurve.resolve(transparency: Double(pct) / 100.0, isDark: isDark)
                let style: LKGlassStyleVariant = optics.useClearGlassStyle ? .clear : .regular
                let key = LKGlassSubstrateKey(tier: .nativeTier1, styleVariant: style, isInteractive: false, isDark: isDark)
                XCTAssertEqual(key, baseKey, "Tier 1 substrate must stay invariant at \(pct)% (isDark=\(isDark))")
            }
        }
        // Tier 2 UIBlurEffect still tracks Light vs Dark blur style properly.
        let t2Light = LKGlassSubstrateKey(tier: .fallbackTier2, styleVariant: .clear, isInteractive: false, isDark: false)
        let t2Dark = LKGlassSubstrateKey(tier: .fallbackTier2, styleVariant: .clear, isInteractive: false, isDark: true)
        XCTAssertNotEqual(t2Light, t2Dark)
    }
}
