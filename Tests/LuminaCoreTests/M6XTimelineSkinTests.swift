import XCTest
@testable import LuminaCore
@testable import LKGlassKit
@testable import HostBridge
@testable import XTimelineSkin
@testable import LuminaSettingsUI

final class M6XTimelineSkinTests: XCTestCase {

    func testXTimelineSkinActivationIsStrictlyScopedToSafeHomeFeed() {
        XCTAssertTrue(
            LKXTimelineSkinPolicy.shouldActivate(
                masterEnabled: true,
                xHomeFeedEnabled: true,
                scope: .homeFeed,
                isExcludedClass: false
            )
        )
        XCTAssertFalse(
            LKXTimelineSkinPolicy.shouldActivate(
                masterEnabled: false,
                xHomeFeedEnabled: true,
                scope: .homeFeed,
                isExcludedClass: false
            )
        )
        XCTAssertFalse(
            LKXTimelineSkinPolicy.shouldActivate(
                masterEnabled: true,
                xHomeFeedEnabled: false,
                scope: .homeFeed,
                isExcludedClass: false
            )
        )
        XCTAssertFalse(
            LKXTimelineSkinPolicy.shouldActivate(
                masterEnabled: true,
                xHomeFeedEnabled: true,
                scope: .homeFeed,
                isExcludedClass: true
            )
        )
        for scope in [SceneScope.messages, .chatRoom, .profileSelf, .profileOther, .other] {
            XCTAssertFalse(
                LKXTimelineSkinPolicy.shouldActivate(
                    masterEnabled: true,
                    xHomeFeedEnabled: true,
                    scope: scope,
                    isExcludedClass: false
                ),
                "XTimelineSkin MUST NOT activate on \(scope.rawValue)"
            )
        }
    }

    func testExcludedClassesAndEngagementButtonsAreProtected() {
        for cls in ["AWELiveRoomViewController", "AWECommentPanelViewController", "AWESearchResultViewController", "AWEPhotoBrowserViewController", "AWECameraViewController"] {
            XCTAssertTrue(
                LKXTimelineElementFilter.isExcludedClass(cls),
                "Class '\(cls)' MUST be excluded"
            )
        }
        XCTAssertFalse(LKXTimelineElementFilter.isExcludedClass("AWEFeedTableViewController"))

        for label in ["赞", "点赞", "评论", "收藏", "转发", "分享", "关注", "已关注", "Like", "Comment", "Bookmark", "Share", "Follow"] {
            XCTAssertTrue(
                LKXTimelineElementFilter.isProtectedEngagementLabel(label),
                "Engagement label '\(label)' MUST be protected"
            )
        }
        XCTAssertFalse(LKXTimelineElementFilter.isProtectedEngagementLabel("首页"))
        XCTAssertFalse(LKXTimelineElementFilter.isProtectedEngagementLabel(nil))
    }

    func testRightRailAndBottomSlabGeometryFilters() {
        let win = CGRect(x: 0, y: 0, width: 393, height: 852)

        // Trailing vertical action rail -> valid candidate
        XCTAssertTrue(LKXTimelineElementFilter.isRightActionRailCandidate(
            frameInWindow: CGRect(x: 325, y: 360, width: 60, height: 340),
            windowBounds: win,
            hasScrollContent: false
        ))
        // Left-aligned or full-width container -> rejected
        XCTAssertFalse(LKXTimelineElementFilter.isRightActionRailCandidate(
            frameInWindow: CGRect(x: 16, y: 360, width: 60, height: 340),
            windowBounds: win,
            hasScrollContent: false
        ))
        XCTAssertFalse(LKXTimelineElementFilter.isRightActionRailCandidate(
            frameInWindow: CGRect(x: 0, y: 360, width: 393, height: 340),
            windowBounds: win,
            hasScrollContent: false
        ))
        // Scrollable container -> rejected
        XCTAssertFalse(LKXTimelineElementFilter.isRightActionRailCandidate(
            frameInWindow: CGRect(x: 325, y: 360, width: 60, height: 340),
            windowBounds: win,
            hasScrollContent: true
        ))

        // Opaque bottom safe-area slab -> clearable
        XCTAssertTrue(LKXTimelineElementFilter.isClearableBottomSlab(
            frameInWindow: CGRect(x: 0, y: 760, width: 393, height: 92),
            windowBounds: win,
            hasScrollContent: false,
            isWindow: false
        ))
        // Full-screen container or scroll host -> NEVER cleared
        XCTAssertFalse(LKXTimelineElementFilter.isClearableBottomSlab(
            frameInWindow: win,
            windowBounds: win,
            hasScrollContent: false,
            isWindow: false
        ))
        XCTAssertFalse(LKXTimelineElementFilter.isClearableBottomSlab(
            frameInWindow: CGRect(x: 0, y: 760, width: 393, height: 92),
            windowBounds: win,
            hasScrollContent: true,
            isWindow: false
        ))
    }

    func testSurfaceStyleMonotonicWithTransparencyAndBrightStrategy() {
        let settings = XTimelineSkinSettings.default
        let clear = LKXTimelineSurfaceStyle.resolve(
            settings: settings, globalTransparency: 0.95, brightStrategy: .smartInvert, isDark: true
        )
        let mid = LKXTimelineSurfaceStyle.resolve(
            settings: settings, globalTransparency: 0.50, brightStrategy: .smartInvert, isDark: true
        )
        let dense = LKXTimelineSurfaceStyle.resolve(
            settings: settings, globalTransparency: 0.10, brightStrategy: .smartInvert, isDark: true
        )
        XCTAssertLessThan(clear.railFillAlpha, mid.railFillAlpha)
        XCTAssertLessThan(mid.railFillAlpha, dense.railFillAlpha)

        let darkVeil = LKXTimelineSurfaceStyle.resolve(
            settings: settings, globalTransparency: 0.90, brightStrategy: .darkVeil, isDark: true
        )
        XCTAssertGreaterThan(darkVeil.bottomScrimAlpha, clear.bottomScrimAlpha)
        XCTAssertGreaterThan(darkVeil.topScrimAlpha, clear.topScrimAlpha)

        var nativeSettings = settings
        nativeSettings.actionRailStyle = .native
        let native = LKXTimelineSurfaceStyle.resolve(
            settings: nativeSettings, globalTransparency: 0.50, brightStrategy: .smartInvert, isDark: true
        )
        XCTAssertEqual(native.railFillAlpha, 0.0)
        XCTAssertEqual(native.railBorderAlpha, 0.0)

        let reduceT = LKXTimelineSurfaceStyle.resolve(
            settings: settings, globalTransparency: 0.95, brightStrategy: .smartInvert, isDark: true, reduceTransparency: true
        )
        XCTAssertEqual(reduceT.railFillAlpha, 0.62, accuracy: 0.001)
    }

    func testXTimelineConfigDecodingClampingDiagnosticsAndMenuUnlock() throws {
        // Older v2 JSON missing `xTimelineSkin` must decode cleanly to defaults.
        let decoded = try JSONDecoder().decode(LuminaConfig.self, from: Data("{\"schemaVersion\":2}".utf8))
        XCTAssertTrue(decoded.xHomeFeedEnabled)
        XCTAssertEqual(decoded.xTimelineSkin, .default)

        // Out-of-range settings must clamp safely.
        var cfg = LuminaConfig.default
        cfg.xTimelineSkin.bottomScrimHeight = 999
        cfg.xTimelineSkin.bottomScrimOpacity = 2.0
        cfg.xTimelineSkin.topScrimOpacity = -1.0
        let clamped = cfg.clamped()
        XCTAssertEqual(clamped.xTimelineSkin.bottomScrimHeight, XTimelineSkinSettings.maxBottomScrimHeight)
        XCTAssertEqual(clamped.xTimelineSkin.bottomScrimOpacity, XTimelineSkinSettings.maxBottomScrimOpacity)
        XCTAssertEqual(clamped.xTimelineSkin.topScrimOpacity, XTimelineSkinSettings.minScrimOpacity)

        // Diagnostic report surfaces `xTimelineSkinSummary`.
        let diag = LKHostDiagnosticSnapshot(
            activeScope: .homeFeed,
            topViewControllerClass: "AWEFeedTableViewController",
            xTimelineSkinSummary: "x-skin=ON(vc=AWEFeedTableViewController,rail=minimalGlassRail/1,scrimTop=1,scrimBot=1,cleared=1,protected=4)"
        )
        XCTAssertTrue(diag.formattedReport().contains("首页 X 皮肤: x-skin=ON(vc=AWEFeedTableViewController"))

        // Settings catalog now exposes `.xStylePlayer` as unlocked.
        let item = LKSettingsMenuCatalog.allItems.first { $0.id == .xStylePlayer }
        XCTAssertNotNil(item)
        XCTAssertTrue(item?.isAvailable == true)
        XCTAssertNil(item?.badgeText)
    }
}
