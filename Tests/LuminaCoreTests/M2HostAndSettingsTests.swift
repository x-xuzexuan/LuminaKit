import XCTest
@testable import LuminaCore
@testable import LKGlassKit
@testable import HostBridge
@testable import CustomBackdrop
@testable import LiquidGlassDock
@testable import LuminaSettingsUI

final class M2HostAndSettingsTests: XCTestCase {

    // MARK: - HostBridge Fail-Closed 6-Scope Classifier

    func testSensitiveAndSystemScreensAlwaysClassifyToOtherPassthrough() {
        let sensitiveClasses = [
            "UIAlertController",
            "PHPickerViewController",
            "SFSafariViewController",
            "LuminaSettingsViewController",
            "AWELoginViewController",
            "OAuthAuthorizeController",
            "VerificationCaptchaController",
            "PaymentCashierViewController",
            "OrderConfirmSheetController",
            "LiveBroadcastRoomViewController",
            "CameraRecordController",
            "QRCodeScannerViewController",
        ]
        for cls in sensitiveClasses {
            let signal = LKHostViewSignal(
                className: cls,
                selectedRootTab: .home,
                navigationStackDepth: 1,
                hasChatTextInput: true
            )
            XCTAssertEqual(
                LKHostSceneClassifier.classify(signal),
                .other,
                "Sensitive class \(cls) MUST fail-closed to .other"
            )
        }

        let systemModal = LKHostViewSignal(
            className: "CustomSheetController",
            selectedRootTab: .messages,
            isSystemModal: true
        )
        XCTAssertEqual(LKHostSceneClassifier.classify(systemModal), .other)
    }

    func testRootTabAndPushedDetailSixScopeRouting() {
        XCTAssertEqual(
            LKHostSceneClassifier.classify(LKHostViewSignal(className: "RootFeedVC", selectedRootTab: .home)),
            .homeFeed
        )
        XCTAssertEqual(
            LKHostSceneClassifier.classify(LKHostViewSignal(className: "RootInboxVC", selectedRootTab: .messages)),
            .messages
        )
        XCTAssertEqual(
            LKHostSceneClassifier.classify(LKHostViewSignal(className: "RootMineVC", selectedRootTab: .profile)),
            .profileSelf
        )
        XCTAssertEqual(
            LKHostSceneClassifier.classify(LKHostViewSignal(className: "RootFriendsVC", selectedRootTab: .friends)),
            .other
        )

        // Pushed chat room with bottom text input -> .chatRoom (never .messages)
        let chatSignal = LKHostViewSignal(
            className: "IMConversationDetailVC",
            selectedRootTab: .messages,
            navigationStackDepth: 2,
            hasChatTextInput: true
        )
        XCTAssertEqual(LKHostSceneClassifier.classify(chatSignal), .chatRoom)

        // Pushed other user's profile with Follow + DM buttons -> .profileOther (strictly isolated from .profileSelf)
        let otherProfileSignal = LKHostViewSignal(
            className: "AuthorDetailViewController",
            selectedRootTab: .home,
            navigationStackDepth: 2,
            visibleButtonLabels: ["关注", "私信"]
        )
        XCTAssertEqual(LKHostSceneClassifier.classify(otherProfileSignal), .profileOther)

        // Unrecognized pushed screen -> fail-closed .other
        let unknownDetail = LKHostViewSignal(
            className: "GeneralSettingsVC",
            selectedRootTab: .profile,
            navigationStackDepth: 2
        )
        XCTAssertEqual(LKHostSceneClassifier.classify(unknownDetail), .other)
    }

    func testCanonicalTabLabelMatching() {
        XCTAssertEqual(LKHostSceneClassifier.matchTabKind(from: "首页"), .home)
        XCTAssertEqual(LKHostSceneClassifier.matchTabKind(from: " 朋友 "), .friends)
        XCTAssertEqual(LKHostSceneClassifier.matchTabKind(from: "消息"), .messages)
        XCTAssertEqual(LKHostSceneClassifier.matchTabKind(from: "我"), .profile)
        XCTAssertNil(LKHostSceneClassifier.matchTabKind(from: "商城"))
        XCTAssertNil(LKHostSceneClassifier.matchTabKind(from: nil))
    }

    // MARK: - CustomBackdrop 5-Page Policy & Rollback Rules

    func testFivePageBackdropPolicyIndependentTogglesAndMasterRollback() {
        var config = LuminaConfig.default
        config.backdrop.homeEnabled = false
        config.backdrop.messagesEnabled = true
        config.backdrop.chatRoomEnabled = true
        config.backdrop.profileEnabled = true
        config.backdrop.profileOtherEnabled = false
        config.backdrop.lightModeDimming = 0.20
        config.backdrop.darkModeDimming = 0.40

        let brightZones = ZoneLuminanceSnapshot(topChrome: 0.85, middleContent: 0.80, bottomDock: 0.78)
        let initialPolarity = ZonePolaritySnapshot.uniform(.lightInkOnDarkGlass)

        // Disabled home scope -> no backdrop displayed
        let homeDec = LKBackdropPolicyResolver.resolve(
            config: config,
            scope: .homeFeed,
            appearance: .light,
            hasWallpaper: true,
            rawZones: brightZones,
            currentPolarity: initialPolarity,
            isDynamicVideoPlaying: true
        )
        XCTAssertFalse(homeDec.shouldDisplayBackdrop)
        // Dynamic video on home locks polarity statically to lightInkOnDarkGlass
        XCTAssertEqual(homeDec.zonePolarity, .uniform(.lightInkOnDarkGlass))

        // Enabled messages scope with Smart Invert on bright wallpaper -> dark ink on light glass
        let msgDec = LKBackdropPolicyResolver.resolve(
            config: config,
            scope: .messages,
            appearance: .light,
            hasWallpaper: true,
            rawZones: brightZones,
            currentPolarity: initialPolarity
        )
        XCTAssertTrue(msgDec.shouldDisplayBackdrop)
        XCTAssertEqual(msgDec.dimmingStrength, 0.20, accuracy: 0.0001)
        XCTAssertEqual(msgDec.effectiveZones.middleContent, 0.64, accuracy: 0.001)
        XCTAssertEqual(msgDec.zonePolarity.middleContent, .darkInkOnLightGlass)

        // Disabled profileOther scope -> passthrough
        let otherDec = LKBackdropPolicyResolver.resolve(
            config: config,
            scope: .profileOther,
            appearance: .dark,
            hasWallpaper: true,
            rawZones: brightZones,
            currentPolarity: initialPolarity
        )
        XCTAssertFalse(otherDec.shouldDisplayBackdrop)

        // Chat room in Dark mode strictly locks to lightInkOnDarkGlass even over bright wallpaper
        let chatDark = LKBackdropPolicyResolver.resolve(
            config: config,
            scope: .chatRoom,
            appearance: .dark,
            hasWallpaper: true,
            rawZones: brightZones,
            currentPolarity: .uniform(.darkInkOnLightGlass)
        )
        XCTAssertTrue(chatDark.shouldDisplayBackdrop)
        XCTAssertEqual(chatDark.dimmingStrength, 0.40, accuracy: 0.0001)
        XCTAssertEqual(chatDark.zonePolarity, .uniform(.lightInkOnDarkGlass))

        // Master kill-switch immediately disables backdrop on every scope (instant rollback)
        config.masterEnabled = false
        let rolledBack = LKBackdropPolicyResolver.resolve(
            config: config,
            scope: .messages,
            appearance: .light,
            hasWallpaper: true,
            rawZones: brightZones,
            currentPolarity: initialPolarity
        )
        XCTAssertFalse(rolledBack.shouldDisplayBackdrop)

        // No wallpaper selected -> stays false even if toggles are ON
        config.masterEnabled = true
        let noPhoto = LKBackdropPolicyResolver.resolve(
            config: config,
            scope: .messages,
            appearance: .light,
            hasWallpaper: false,
            rawZones: brightZones,
            currentPolarity: initialPolarity
        )
        XCTAssertFalse(noPhoto.shouldDisplayBackdrop)
    }

    // MARK: - Backwards-Compatible v1 -> v2 Config Decoding & Diagnostics

    func testBackwardsCompatibleConfigDecodeAndDiagnosticFormatting() throws {
        // Simulated v1 JSON missing M2 fields (`masterEnabled`, `dockAutoHideOnScroll`, `backdropMasterEnabled`).
        let legacyJSON = """
        {
          "schemaVersion": 1,
          "glassDockEnabled": true,
          "messagesCanvasEnabled": true,
          "chatRoomCanvasEnabled": true,
          "profileCanvasEnabled": true,
          "xHomeFeedEnabled": true,
          "recallVaultEnabled": false,
          "appearanceMode": "system",
          "mainPageBrightWallpaperStrategy": "smartInvert",
          "homePortraitLayoutMode": "fullscreenWithBottomGradient"
        }
        """
        let decoded = try JSONDecoder().decode(LuminaConfig.self, from: Data(legacyJSON.utf8))
        XCTAssertTrue(decoded.masterEnabled)
        XCTAssertTrue(decoded.dockAutoHideOnScroll)
        XCTAssertTrue(decoded.backdropMasterEnabled)
        XCTAssertFalse(decoded.recallVaultEnabled)
        XCTAssertEqual(decoded.glassMaterial.transparencyPercent, 90)

        let diag = LKHostDiagnosticSnapshot(
            activeScope: .profileSelf,
            topViewControllerClass: "SampleProfileVC",
            tabBarAdapterSummary: "标准 UITabBarController 已绑定",
            tabBindingDetails: "首页:UIControl(ev=64), 朋友:TouchRedirect(UIView,tapGR=1)",
            detectedTabLabels: ["首页", "朋友", "消息", "我"],
            selectedTab: .profile,
            friendsUnreadCount: 2,
            messagesUnreadCount: 15,
            isHostHookInstalled: true
        )
        let report = diag.formattedReport()
        XCTAssertTrue(report.contains(LuminaVersion.semanticVersion))
        XCTAssertTrue(report.contains("profileSelf"))
        XCTAssertTrue(report.contains("TouchRedirect(UIView,tapGR=1)"))
        XCTAssertTrue(report.contains("朋友=2, 消息=15"))
        XCTAssertTrue(report.contains("已强制验证"))
    }

    func testTabBarAlignmentMathAndTouchAlphaInvariant() {
        // Align Douyin's 5-slot "我" tab (~x=362) directly beneath our 4-tab capsule's "我" (~x=274).
        let hostCenter = CGPoint(x: 362, y: 800)
        let fingerPoint = CGPoint(x: 274, y: 812)
        let delta = LKTabBarAlignmentMath.translationDelta(
            fromHostSlotCenter: hostCenter,
            toTouchPoint: fingerPoint
        )
        XCTAssertEqual(delta.x, -88, accuracy: 0.001)
        XCTAssertEqual(delta.y, 12, accuracy: 0.001)
        // Applying delta puts host center directly on fingerPoint.
        XCTAssertEqual(hostCenter.x + delta.x, fingerPoint.x, accuracy: 0.001)
        XCTAssertEqual(hostCenter.y + delta.y, fingerPoint.y, accuracy: 0.001)

        // Invisible redirect alpha must stay strictly > 0.01 (UIKit hitTest cutoff) yet < 0.02 (invisible).
        XCTAssertTrue(LKTabBarAlignmentMath.isAlphaTouchEligible(LKTabBarAlignmentMath.invisibleTouchAliveAlpha))
        XCTAssertLessThan(LKTabBarAlignmentMath.invisibleTouchAliveAlpha, 0.02)
        XCTAssertFalse(LKTabBarAlignmentMath.isAlphaTouchEligible(0.001))
    }

    func testDockZOrderPlannerNeverBuriesDockBelowRootContainer() {
        // Modal not yet attached -> stay on top (never drop below subviews[0]).
        XCTAssertEqual(
            LKDockZOrderPlanner.plan(rootContainerIndex: 1, modalContainerIndex: nil),
            .bringToFront
        )
        // Modal mounted strictly above root (e.g. [bg(0), root(1), dock(2), modal(3)]) -> stay below modal(3).
        XCTAssertEqual(
            LKDockZOrderPlanner.plan(rootContainerIndex: 1, modalContainerIndex: 3),
            .insertBelowModal(index: 3)
        )
        // Degenerate case: modal index equals or precedes root -> never bury dock beneath root.
        XCTAssertEqual(
            LKDockZOrderPlanner.plan(rootContainerIndex: 1, modalContainerIndex: 1),
            .bringToFront
        )
        XCTAssertEqual(
            LKDockZOrderPlanner.plan(rootContainerIndex: 2, modalContainerIndex: 0),
            .bringToFront
        )
    }

    func testOpaqueWhiteMessagesSurfaceOverridesDarkWallpaperDockPolarity() {
        let config = LuminaConfig.default
        let darkCurtainZones = ZoneLuminanceSnapshot(topChrome: 0.14, middleContent: 0.18, bottomDock: 0.20)
        // Without override, dark wallpaper keeps white ink on bottom dock.
        let withWallpaperOnly = LKBackdropPolicyResolver.resolve(
            config: config,
            scope: .messages,
            appearance: .dark,
            hasWallpaper: true,
            rawZones: darkCurtainZones,
            currentPolarity: .uniform(.lightInkOnDarkGlass),
            opaqueBottomSurfaceLuminance: nil
        )
        XCTAssertEqual(withWallpaperOnly.zonePolarity.bottomDock, .lightInkOnDarkGlass)

        // When un-skinned opaque white Messages rows cover the dark wallpaper, bottomDock switches to dark ink.
        let coveredByWhiteCells = LKBackdropPolicyResolver.resolve(
            config: config,
            scope: .messages,
            appearance: .dark,
            hasWallpaper: true,
            rawZones: darkCurtainZones,
            currentPolarity: .uniform(.lightInkOnDarkGlass),
            opaqueBottomSurfaceLuminance: 0.98
        )
        XCTAssertEqual(coveredByWhiteCells.zonePolarity.bottomDock, .darkInkOnLightGlass)
    }

    func testDockRenderStyleDefaultsAndRoundTripCompatibility() throws {
        // Older v1/v2 JSON missing dockRenderStyle/dockShowLabels must default to native UITabBar + labels.
        let legacyJSON = """
        {
          "schemaVersion": 2,
          "masterEnabled": true,
          "glassDockEnabled": true
        }
        """
        let decodedLegacy = try JSONDecoder().decode(LuminaConfig.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decodedLegacy.dockRenderStyle, .nativeUITabBar)
        XCTAssertTrue(decodedLegacy.dockShowLabels)

        var custom = LuminaConfig.default
        custom.dockRenderStyle = .customGlassCapsule
        custom.dockShowLabels = false
        let encoded = try JSONEncoder().encode(custom)
        let roundTripped = try JSONDecoder().decode(LuminaConfig.self, from: encoded)
        XCTAssertEqual(roundTripped.dockRenderStyle, .customGlassCapsule)
        XCTAssertFalse(roundTripped.dockShowLabels)

        let diag = LKHostDiagnosticSnapshot(
            activeScope: .homeFeed,
            topViewControllerClass: "SampleFeedVC",
            tabBarAdapterSummary: "宿主自定义底栏已安全绑定",
            hostSDKInfo: "SDK=27.1, Compat=NO, OS=27.1"
        )
        XCTAssertTrue(diag.formattedReport().contains("宿主 SDK 信息: SDK=27.1, Compat=NO, OS=27.1"))
    }

    func testHostBarSuppressionPolicyAndActionDiagnostic() {
        // Master ON + Dock ON + Bound -> stays suppressed even when Camera/Chat modal covers root tabs.
        XCTAssertTrue(
            LKHostBarSuppressionPolicy.shouldSuppressHostTabBar(
                masterEnabled: true,
                glassDockEnabled: true,
                isHostBarBound: true
            )
        )
        // Kill-switch, Dock OFF, or Unbound fail-safe -> immediately restores native host bar.
        XCTAssertFalse(
            LKHostBarSuppressionPolicy.shouldSuppressHostTabBar(
                masterEnabled: false,
                glassDockEnabled: true,
                isHostBarBound: true
            )
        )
        XCTAssertFalse(
            LKHostBarSuppressionPolicy.shouldSuppressHostTabBar(
                masterEnabled: true,
                glassDockEnabled: false,
                isHostBarBound: true
            )
        )
        XCTAssertFalse(
            LKHostBarSuppressionPolicy.shouldSuppressHostTabBar(
                masterEnabled: true,
                glassDockEnabled: true,
                isHostBarBound: false
            )
        )

        let diag = LKHostDiagnosticSnapshot(
            activeScope: .homeFeed,
            topViewControllerClass: "SampleFeedVC",
            lastActionDiagnostic: "tab=消息 path=TabVC[2] prev=0->2 vcChg=1"
        )
        XCTAssertTrue(diag.formattedReport().contains("最近操作: tab=消息 path=TabVC[2] prev=0->2 vcChg=1"))
    }

    func testNativeDockSlotGeometryAcrossIPhoneWidths() {
        for width in [CGFloat(375), CGFloat(393), CGFloat(440)] {
            // 4 capsule slots
            XCTAssertEqual(LKNativeDockSlotGeometry.classify(pointX: width * 0.14, barWidth: width), .tab(index: 0))
            XCTAssertEqual(LKNativeDockSlotGeometry.classify(pointX: width * 0.30, barWidth: width), .tab(index: 1))
            XCTAssertEqual(LKNativeDockSlotGeometry.classify(pointX: width * 0.47, barWidth: width), .tab(index: 2))
            XCTAssertEqual(LKNativeDockSlotGeometry.classify(pointX: width * 0.65, barWidth: width), .tab(index: 3))
            // Detached Search circle
            XCTAssertEqual(LKNativeDockSlotGeometry.classify(pointX: width * 0.87, barWidth: width), .search)
            // Outer margins and inter-capsule gap must pass through (never accidentally select a tab or `+`)
            XCTAssertNil(LKNativeDockSlotGeometry.classify(pointX: 4, barWidth: width))
            XCTAssertNil(LKNativeDockSlotGeometry.classify(pointX: width - 3, barWidth: width))
        }
    }

    func testShieldTargetLocksEveryInstanceExceptAlignedOne() {
        XCTAssertEqual(LKShieldTarget.resolve(isAlignedInstance: false), .locked)
        XCTAssertEqual(LKShieldTarget.locked.alpha, 0.0)
        XCTAssertTrue(LKShieldTarget.locked.hidden)
        XCTAssertFalse(LKShieldTarget.locked.interaction)
        let aligned = LKShieldTarget.resolve(isAlignedInstance: true)
        XCTAssertTrue(LKTabBarAlignmentMath.isAlphaTouchEligible(aligned.alpha))
        XCTAssertFalse(aligned.hidden)
        XCTAssertTrue(aligned.interaction)
    }

    func testCenterPublishControlFilterIsolatesPlusButtonOnly() {
        // Douyin 5-slot geometry from diagnostic: friends=117, center `+`=196, messages=275
        XCTAssertTrue(
            LKCenterControlFilter.isStrictlyBetweenFriendsAndMessages(
                controlMidX: 196,
                friendsCenterX: 117,
                messagesCenterX: 275
            )
        )
        XCTAssertFalse(
            LKCenterControlFilter.isStrictlyBetweenFriendsAndMessages(
                controlMidX: 117,
                friendsCenterX: 117,
                messagesCenterX: 275
            )
        )
        XCTAssertFalse(
            LKCenterControlFilter.isStrictlyBetweenFriendsAndMessages(
                controlMidX: 275,
                friendsCenterX: 117,
                messagesCenterX: 275
            )
        )
        XCTAssertFalse(
            LKCenterControlFilter.isStrictlyBetweenFriendsAndMessages(
                controlMidX: 39,
                friendsCenterX: 117,
                messagesCenterX: 275
            )
        )
    }

    // MARK: - M2.9 Fullscreen Feed Presentation, Native Touch Routing & Dock Visibility

    func testFeedPresentationPolicyAndViewportMath() {
        XCTAssertTrue(
            LKFeedPresentationPolicy.shouldExpandMedia(
                masterEnabled: true,
                glassDockEnabled: true,
                layoutMode: .fullscreenWithBottomGradient
            )
        )
        XCTAssertFalse(
            LKFeedPresentationPolicy.shouldExpandMedia(
                masterEnabled: true,
                glassDockEnabled: true,
                layoutMode: .safeViewportCard
            )
        )
        XCTAssertFalse(
            LKFeedPresentationPolicy.shouldExpandMedia(
                masterEnabled: false,
                glassDockEnabled: true,
                layoutMode: .fullscreenWithBottomGradient
            )
        )

        let window = CGRect(x: 0, y: 0, width: 393, height: 852)
        let reservedFeed = CGRect(x: 0, y: 0, width: 393, height: 769) // 83pt legacy tab bar gap
        let expanded = LKFeedViewportMath.expandedFrameInWindow(
            currentInWindow: reservedFeed,
            canvas: window,
            windowBounds: window,
            safeAreaTop: 59
        )
        XCTAssertEqual(expanded, window)

        // Already fullscreen -> nil (no redundant writes)
        XCTAssertNil(
            LKFeedViewportMath.expandedFrameInWindow(
                currentInWindow: window,
                canvas: window,
                windowBounds: window,
                safeAreaTop: 59
            )
        )
        // Small embedded player or huge gap (> 192pt) -> nil (preserve original layout)
        XCTAssertNil(
            LKFeedViewportMath.expandedFrameInWindow(
                currentInWindow: CGRect(x: 0, y: 0, width: 393, height: 500),
                canvas: window,
                windowBounds: window,
                safeAreaTop: 59
            )
        )
        // Landscape window -> nil
        XCTAssertNil(
            LKFeedViewportMath.expandedFrameInWindow(
                currentInWindow: CGRect(x: 0, y: 0, width: 852, height: 340),
                canvas: CGRect(x: 0, y: 0, width: 852, height: 393),
                windowBounds: CGRect(x: 0, y: 0, width: 852, height: 393),
                safeAreaTop: 0
            )
        )

        // Aspect-preserving drawable scaling (TTMetalViewVP)
        let scaled = LKFeedViewportMath.drawableAspectExpandedFrame(
            nativeDrawable: CGRect(x: 0, y: 0, width: 393, height: 769),
            originalContainerHeight: 769,
            expandedContainerHeight: 852,
            containerWidth: 393,
            containerMidX: 196.5
        )
        XCTAssertNotNil(scaled)
        XCTAssertEqual(scaled!.height, 852, accuracy: 0.01)
        XCTAssertEqual(scaled!.width, 393 * 852 / 769, accuracy: 0.05)
        XCTAssertEqual(scaled!.midX, 196.5, accuracy: 0.01)
    }

    func testFeedExclusionsAndLiveInsetProtection() {
        XCTAssertTrue(LKFeedViewportMath.isExcludedControllerClass("AWESearchResultViewController"))
        XCTAssertTrue(LKFeedViewportMath.isExcludedControllerClass("AWECommentPanelViewController"))
        XCTAssertTrue(LKFeedViewportMath.isExcludedControllerClass("AWELiveAudienceViewController"))
        XCTAssertTrue(LKFeedViewportMath.isExcludedControllerClass("AWEImageBrowserViewController"))
        XCTAssertTrue(LKFeedViewportMath.isExcludedControllerClass("AWEMixVideoPanelDetailTableViewController", isShowingRelatedMix: true))
        XCTAssertFalse(LKFeedViewportMath.isExcludedControllerClass("AWEMixVideoPanelDetailTableViewController", isShowingRelatedMix: false))
        XCTAssertFalse(LKFeedViewportMath.isExcludedControllerClass("AWEFeedTableViewController"))

        XCTAssertTrue(LKFeedViewportMath.isExcludedRouteValue("search_result"))
        XCTAssertTrue(LKFeedViewportMath.isExcludedRouteValue("co_play_watch"))
        XCTAssertFalse(LKFeedViewportMath.isExcludedRouteValue("homepage_hot"))

        let streamBounds = CGRect(x: 0, y: 0, width: 393, height: 769)
        XCTAssertFalse(LKFeedViewportMath.isLivePlayerInset(playerFrame: streamBounds, streamBounds: streamBounds))
        XCTAssertTrue(LKFeedViewportMath.isLivePlayerInset(playerFrame: CGRect(x: 12, y: 0, width: 369, height: 769), streamBounds: streamBounds))
    }

    func testDockVisibilityPolicyPreventsDualBarDisappearance() {
        // Root screen with transient `.other` scope while host bar is bound & suppressed -> keep dock visible!
        XCTAssertTrue(
            LKDockVisibilityPolicy.shouldShowDock(
                shouldSuppressHostBar: true,
                scope: .other,
                selectedTab: nil,
                isPushedOrModal: false,
                isExcludedScreen: false
            )
        )
        // Pushed detail, modal, chatRoom, profileOther, or excluded screen -> hide dock.
        XCTAssertFalse(
            LKDockVisibilityPolicy.shouldShowDock(
                shouldSuppressHostBar: true,
                scope: .homeFeed,
                selectedTab: .home,
                isPushedOrModal: true,
                isExcludedScreen: false
            )
        )
        XCTAssertFalse(
            LKDockVisibilityPolicy.shouldShowDock(
                shouldSuppressHostBar: true,
                scope: .other,
                selectedTab: .home,
                isPushedOrModal: false,
                isExcludedScreen: true
            )
        )
        XCTAssertFalse(
            LKDockVisibilityPolicy.shouldShowDock(
                shouldSuppressHostBar: true,
                scope: .chatRoom,
                selectedTab: .messages,
                isPushedOrModal: false,
                isExcludedScreen: false
            )
        )
        XCTAssertFalse(
            LKDockVisibilityPolicy.shouldShowDock(
                shouldSuppressHostBar: false,
                scope: .homeFeed,
                selectedTab: .home,
                isPushedOrModal: false,
                isExcludedScreen: false
            )
        )
    }

    func testDouyinClassRoutingTouchRoutingAndBadgeFormatting() {
        XCTAssertEqual(
            LKHostSceneClassifier.classify(LKHostViewSignal(className: "AWEFeedTableViewController")),
            .homeFeed
        )
        XCTAssertEqual(
            LKHostSceneClassifier.classify(LKHostViewSignal(className: "AWELiveAudienceViewController", selectedRootTab: .home)),
            .other
        )
        XCTAssertEqual(
            LKHostSceneClassifier.classify(LKHostViewSignal(className: "AWESearchViewController", selectedRootTab: .home)),
            .other
        )
        XCTAssertEqual(
            LKHostSceneClassifier.classify(LKHostViewSignal(className: "AWEUserHomeViewController", selectedRootTab: .profile, navigationStackDepth: 1)),
            .profileSelf
        )
        XCTAssertEqual(
            LKHostSceneClassifier.classify(LKHostViewSignal(className: "AWEUserHomeViewController", selectedRootTab: .home, navigationStackDepth: 2, visibleButtonLabels: ["关注", "私信"])),
            .profileOther
        )

        // Native touch pipeline stays enabled unless programmatic dispatch actually fails.
        XCTAssertFalse(LKTabTouchRoutingPolicy.shouldUseAlignedRedirectFallback(hasFailedProgrammaticDispatch: false, isCustomGestureBar: true))
        XCTAssertTrue(LKTabTouchRoutingPolicy.shouldUseAlignedRedirectFallback(hasFailedProgrammaticDispatch: true, isCustomGestureBar: true))
        XCTAssertFalse(LKTabTouchRoutingPolicy.shouldUseAlignedRedirectFallback(hasFailedProgrammaticDispatch: true, isCustomGestureBar: false))

        // Badge formatting supports numeric, capped 99+, dot-only, and clear states.
        XCTAssertNil(LKNativeDockBadgeFormatter.badgeString(count: 0, hasDot: false))
        XCTAssertEqual(LKNativeDockBadgeFormatter.badgeString(count: 0, hasDot: true), "")
        XCTAssertEqual(LKNativeDockBadgeFormatter.badgeString(count: 7, hasDot: true), "7")
        XCTAssertEqual(LKNativeDockBadgeFormatter.badgeString(count: 120, hasDot: false), "99+")
    }

    func testDouyin4160SettingsEntryFormattingConfigAndMenuSearch() throws {
        // Version badge formatting matches clean `vX.Y.Z` style.
        XCTAssertEqual(LKSettingsEntryFormatting.shortVersionBadge(from: "0.2.10-m2"), "v0.2.10")
        XCTAssertEqual(LKSettingsEntryFormatting.shortVersionBadge(from: "v1.1.3"), "v1.1.3")
        XCTAssertEqual(LKSettingsEntryFormatting.shortVersionBadge(from: "   "), "v0.0.0")

        // Card inset clamping.
        XCTAssertEqual(LKSettingsEntryFormatting.sanitizedCardInset(nil), 16)
        XCTAssertEqual(LKSettingsEntryFormatting.sanitizedCardInset(2), 16)
        XCTAssertEqual(LKSettingsEntryFormatting.sanitizedCardInset(20), 20)
        XCTAssertEqual(LKSettingsEntryFormatting.sanitizedCardInset(80), 16)

        // New floating-pill config flag defaults to false and decodes safely from older JSON.
        XCTAssertFalse(LuminaConfig.default.showFloatingSettingsPill)
        let decoded = try JSONDecoder().decode(LuminaConfig.self, from: Data("{}".utf8))
        XCTAssertFalse(decoded.showFloatingSettingsPill)

        // Settings detail controller is fail-closed excluded so floating dock stays hidden.
        XCTAssertTrue(LKHostSceneClassifier.isExcludedClass("LKSettingsDetailViewController"))

        // Comment / share / live overlay panels must hide the floating dock.
        XCTAssertTrue(LKHostSceneClassifier.isExcludedOverlayClass("AWECommentContainerViewController"))
        XCTAssertTrue(LKHostSceneClassifier.isExcludedOverlayClass("AWECommentListViewController"))
        XCTAssertTrue(LKHostSceneClassifier.isExcludedOverlayClass("AWECommentPanelView"))
        XCTAssertTrue(LKHostSceneClassifier.isExcludedOverlayClass("AWESharePanelViewController"))
        XCTAssertFalse(LKHostSceneClassifier.isExcludedOverlayClass("AWEFeedTableViewController"))

        // Menu catalog & live search filtering.
        let allSections = LKSettingsMenuCatalog.filteredSections(query: "")
        XCTAssertEqual(allSections.map(\.title), ["视觉与美化", "诊断与维护"])
        XCTAssertTrue(allSections.flatMap(\.items).contains { $0.id == .liquidGlass && $0.isAvailable })
        XCTAssertTrue(allSections.flatMap(\.items).contains { $0.id == .insStyleZone && $0.badgeText == "暂未开放" })

        let glassHits = LKSettingsMenuCatalog.filteredSections(query: "透明").flatMap(\.items)
        XCTAssertEqual(glassHits.map(\.id), [.liquidGlass, .messagesCanvas])

        let wallpaperHits = LKSettingsMenuCatalog.filteredSections(query: "WALLPAPER").flatMap(\.items)
        XCTAssertEqual(wallpaperHits.map(\.id), [.backdropAndAppearance])

        XCTAssertTrue(LKSettingsMenuCatalog.filteredSections(query: "不存在的条目xyz").isEmpty)

        // Publish/Plus (`+`) buttons must never be bound as navigation tab slots.
        XCTAssertTrue(LKTabButtonClassFilter.isPublishOrPlusButton(className: "AWENormalModeTabBarPlusButton"))
        XCTAssertTrue(LKTabButtonClassFilter.isPublishOrPlusButton(className: "AWENormalModeTabBarGeneralPlusButton"))
        XCTAssertTrue(LKTabButtonClassFilter.isPublishOrPlusButton(className: "CustomShootCameraButton"))
        XCTAssertFalse(LKTabButtonClassFilter.isPublishOrPlusButton(className: "AWENormalModeTabBarGeneralButton"))

        // Safe bottom-bar wrapper filter clears narrow bottom containers without touching full-screen/scroll hosts.
        let winBounds = CGRect(x: 0, y: 0, width: 393, height: 852)
        XCTAssertTrue(LKBottomChromeFilter.isClearableBottomBarWrapper(
            frameInWindow: CGRect(x: 0, y: 769, width: 393, height: 83),
            windowBounds: winBounds,
            hasScrollContent: false,
            isWindow: false
        ))
        XCTAssertFalse(LKBottomChromeFilter.isClearableBottomBarWrapper(
            frameInWindow: winBounds,
            windowBounds: winBounds,
            hasScrollContent: false,
            isWindow: false
        ))
        XCTAssertFalse(LKBottomChromeFilter.isClearableBottomBarWrapper(
            frameInWindow: CGRect(x: 0, y: 769, width: 393, height: 83),
            windowBounds: winBounds,
            hasScrollContent: true,
            isWindow: false
        ))
        XCTAssertFalse(LKBottomChromeFilter.isClearableBottomBarWrapper(
            frameInWindow: CGRect(x: 0, y: 769, width: 393, height: 83),
            windowBounds: winBounds,
            hasScrollContent: false,
            isWindow: true
        ))
        XCTAssertTrue(LKBottomChromeFilter.isBottomDecorationClassName("AWENormalModeTabBarBlurView"))
        XCTAssertTrue(LKBottomChromeFilter.isBottomDecorationClassName("AWETabBarSkinContainerView"))
        XCTAssertFalse(LKBottomChromeFilter.isBottomDecorationClassName("UIView"))
    }

    // MARK: - M7.7 Same-Layer Dock Mirroring & Zero-Flash Backdrop Handoff

    func testHostBarDesiredVisibilityAndSameLayerContainerPlanner() {
        XCTAssertTrue(LKHostBarDesiredVisibility(alpha: 1.0, hidden: false).isVisible)
        XCTAssertTrue(LKHostBarDesiredVisibility(alpha: 0.25, hidden: false).isVisible)
        XCTAssertFalse(LKHostBarDesiredVisibility(alpha: 0.0, hidden: false).isVisible)
        XCTAssertFalse(LKHostBarDesiredVisibility(alpha: 0.01, hidden: false).isVisible)
        XCTAssertFalse(LKHostBarDesiredVisibility(alpha: 1.0, hidden: true).isVisible)

        let windowSize = CGSize(width: 393, height: 852)
        XCTAssertTrue(LKDockHostContainerPlanner.canHostSameLayerDock(containerSize: windowSize, windowSize: windowSize))
        XCTAssertFalse(LKDockHostContainerPlanner.canHostSameLayerDock(containerSize: CGSize(width: 393, height: 83), windowSize: windowSize))
        XCTAssertFalse(LKDockHostContainerPlanner.canHostSameLayerDock(containerSize: CGSize(width: 200, height: 852), windowSize: windowSize))

        XCTAssertEqual(
            LKDockHostContainerPlanner.resolveMountMode(hasValidHostContainer: true, isHostBarInWindow: true),
            .sameLayerAsHostBar
        )
        XCTAssertEqual(
            LKDockHostContainerPlanner.resolveMountMode(hasValidHostContainer: false, isHostBarInWindow: true),
            .windowFallback
        )
        XCTAssertEqual(
            LKDockHostContainerPlanner.resolveMountMode(hasValidHostContainer: true, isHostBarInWindow: false),
            .windowFallback
        )

        // Same-layer dock stays mounted beneath pushed/modal views for swipe-back reveal,
        // while immediately mirroring the host tab bar's own hide request.
        XCTAssertTrue(
            LKDockVisibilityPolicy.shouldShowDock(
                shouldSuppressHostBar: true,
                scope: .homeFeed,
                selectedTab: .home,
                isPushedOrModal: true,
                isExcludedScreen: false,
                mountMode: .sameLayerAsHostBar,
                hostBarDesiredVisible: true
            )
        )
        XCTAssertFalse(
            LKDockVisibilityPolicy.shouldShowDock(
                shouldSuppressHostBar: true,
                scope: .homeFeed,
                selectedTab: .home,
                isPushedOrModal: false,
                isExcludedScreen: false,
                mountMode: .sameLayerAsHostBar,
                hostBarDesiredVisible: false
            )
        )
        XCTAssertFalse(
            LKDockVisibilityPolicy.shouldShowDock(
                shouldSuppressHostBar: true,
                scope: .chatRoom,
                selectedTab: .messages,
                isPushedOrModal: true,
                isExcludedScreen: false,
                mountMode: .sameLayerAsHostBar,
                hostBarDesiredVisible: true
            )
        )
    }

    func testBackdropMountPlannerEliminatesSameHostAndDescendantDetachFlashes() {
        XCTAssertEqual(
            LKBackdropMountPlanner.plan(
                shouldDisplay: true,
                hasCurrentMount: true,
                isSameHost: true,
                isCandidateDescendantOfCurrent: false
            ),
            .keepCurrent
        )
        XCTAssertEqual(
            LKBackdropMountPlanner.plan(
                shouldDisplay: true,
                hasCurrentMount: true,
                isSameHost: false,
                isCandidateDescendantOfCurrent: true
            ),
            .keepCurrent
        )
        XCTAssertEqual(
            LKBackdropMountPlanner.plan(
                shouldDisplay: true,
                hasCurrentMount: true,
                isSameHost: false,
                isCandidateDescendantOfCurrent: false
            ),
            .seamlessHandoff
        )
        XCTAssertEqual(
            LKBackdropMountPlanner.plan(
                shouldDisplay: false,
                hasCurrentMount: true,
                isSameHost: true,
                isCandidateDescendantOfCurrent: false
            ),
            .detach
        )
        XCTAssertEqual(
            LKBackdropMountPlanner.plan(
                shouldDisplay: false,
                hasCurrentMount: false,
                isSameHost: false,
                isCandidateDescendantOfCurrent: false
            ),
            .keepCurrent
        )
        XCTAssertTrue(LKDockHostContainerPlanner.isOuterNavigationContainer(hasNavigationTransitionChild: true))
        XCTAssertFalse(LKDockHostContainerPlanner.isOuterNavigationContainer(hasNavigationTransitionChild: false))
    }
}
