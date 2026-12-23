import XCTest
@testable import LuminaCore
@testable import LKGlassKit
@testable import HostBridge
@testable import ProfileCanvas
@testable import LuminaSettingsUI

final class M5ProfileCanvasTests: XCTestCase {

    func testProfileCanvasPolicyStrictlyIsolatesSelfAndOther() {
        XCTAssertEqual(
            LKProfileCanvasPolicy.resolveMode(
                masterEnabled: true,
                profileCanvasEnabled: true,
                otherProfileGlassEnabled: true,
                scope: .profileSelf
            ),
            .selfFull
        )
        XCTAssertEqual(
            LKProfileCanvasPolicy.resolveMode(
                masterEnabled: true,
                profileCanvasEnabled: true,
                otherProfileGlassEnabled: false,
                scope: .profileSelf
            ),
            .selfFull
        )
        XCTAssertEqual(
            LKProfileCanvasPolicy.resolveMode(
                masterEnabled: true,
                profileCanvasEnabled: true,
                otherProfileGlassEnabled: true,
                scope: .profileOther
            ),
            .otherGlassOnly
        )
        XCTAssertEqual(
            LKProfileCanvasPolicy.resolveMode(
                masterEnabled: true,
                profileCanvasEnabled: true,
                otherProfileGlassEnabled: false,
                scope: .profileOther
            ),
            .inactive
        )
        XCTAssertEqual(
            LKProfileCanvasPolicy.resolveMode(
                masterEnabled: false,
                profileCanvasEnabled: true,
                otherProfileGlassEnabled: true,
                scope: .profileSelf
            ),
            .inactive
        )
        XCTAssertEqual(
            LKProfileCanvasPolicy.resolveMode(
                masterEnabled: true,
                profileCanvasEnabled: false,
                otherProfileGlassEnabled: true,
                scope: .profileSelf
            ),
            .inactive
        )
        // M7.8: wallpaper OFF strictly deactivates ProfileCanvas so native white/dark host stays intact.
        XCTAssertEqual(
            LKProfileCanvasPolicy.resolveMode(
                masterEnabled: true,
                profileCanvasEnabled: true,
                otherProfileGlassEnabled: true,
                scope: .profileSelf,
                hasWallpaper: false
            ),
            .inactive
        )
        XCTAssertEqual(
            LKProfileCanvasPolicy.resolveMode(
                masterEnabled: true,
                profileCanvasEnabled: true,
                otherProfileGlassEnabled: true,
                scope: .profileOther,
                hasWallpaper: false
            ),
            .inactive
        )
        for scope in [SceneScope.homeFeed, .messages, .chatRoom, .other] {
            XCTAssertEqual(
                LKProfileCanvasPolicy.resolveMode(
                    masterEnabled: true,
                    profileCanvasEnabled: true,
                    otherProfileGlassEnabled: true,
                    scope: scope
                ),
                .inactive,
                "ProfileCanvas MUST NOT activate on \(scope.rawValue)"
            )
        }
    }

    func testProtectedActionButtonsAndMediaGridProtection() {
        for label in ["关注", "已关注", "互相关注", "私信", "发私信", "编辑资料", "Follow", "Following", "Message", "Edit Profile"] {
            XCTAssertTrue(
                LKProfileElementFilter.isProtectedActionLabel(label),
                "Action button '\(label)' MUST be protected"
            )
        }
        XCTAssertFalse(LKProfileElementFilter.isProtectedActionLabel("作品"))
        XCTAssertFalse(LKProfileElementFilter.isProtectedActionLabel("喜欢"))
        XCTAssertFalse(LKProfileElementFilter.isProtectedActionLabel(nil))

        // Standard 3-column & 2-column Douyin video/photo grid cells MUST be protected
        XCTAssertTrue(LKProfileElementFilter.isMediaGridCell(frameWidth: 130, frameHeight: 173, windowWidth: 393))
        XCTAssertTrue(LKProfileElementFilter.isMediaGridCell(frameWidth: 192, frameHeight: 256, windowWidth: 393))
        // Full-width structural container is not a media tile
        XCTAssertFalse(LKProfileElementFilter.isMediaGridCell(frameWidth: 393, frameHeight: 220, windowWidth: 393))
    }

    func testContainerAndChromeFiltersEnforceSelfVsOtherIsolation() {
        let win = CGRect(x: 0, y: 0, width: 393, height: 852)

        // Wide structural container in Self Profile -> clearable
        XCTAssertTrue(LKProfileElementFilter.isClearableContainer(
            frameInWindow: CGRect(x: 0, y: 100, width: 393, height: 180),
            windowBounds: win,
            cornerRadius: 0,
            isImageView: false,
            isControlOrButton: false,
            isLabel: false,
            isScrollView: false,
            isTextInput: false,
            containsProtectedAction: false,
            mode: .selfFull
        ))

        // Circular avatar container -> NEVER cleared
        XCTAssertFalse(LKProfileElementFilter.isClearableContainer(
            frameInWindow: CGRect(x: 20, y: 140, width: 96, height: 96),
            windowBounds: win,
            cornerRadius: 48,
            isImageView: false,
            isControlOrButton: false,
            isLabel: false,
            isScrollView: false,
            isTextInput: false,
            containsProtectedAction: false,
            mode: .selfFull
        ))

        // Others' Profile container containing `关注`/`私信` -> NEVER cleared
        XCTAssertFalse(LKProfileElementFilter.isClearableContainer(
            frameInWindow: CGRect(x: 0, y: 200, width: 393, height: 160),
            windowBounds: win,
            cornerRadius: 0,
            isImageView: false,
            isControlOrButton: false,
            isLabel: false,
            isScrollView: false,
            isTextInput: false,
            containsProtectedAction: true,
            mode: .otherGlassOnly
        ))

        // Header card & tab strip & bottom chrome allowed ONLY on `.selfFull`
        let headerRect = CGRect(x: 0, y: 88, width: 393, height: 220)
        XCTAssertTrue(LKProfileElementFilter.isGlassCardHeaderCandidate(
            frameInWindow: headerRect, windowBounds: win, hasScrollContent: false, mode: .selfFull
        ))
        XCTAssertFalse(LKProfileElementFilter.isGlassCardHeaderCandidate(
            frameInWindow: headerRect, windowBounds: win, hasScrollContent: false, mode: .otherGlassOnly
        ))

        let tabStripRect = CGRect(x: 0, y: 340, width: 393, height: 44)
        XCTAssertTrue(LKProfileElementFilter.isClearableTabStrip(
            frameInWindow: tabStripRect, windowBounds: win, hasScrollContent: false, mode: .selfFull
        ))
        XCTAssertFalse(LKProfileElementFilter.isClearableTabStrip(
            frameInWindow: tabStripRect, windowBounds: win, hasScrollContent: false, mode: .otherGlassOnly
        ))

        let bottomStrip = CGRect(x: 0, y: 760, width: 393, height: 92)
        XCTAssertTrue(LKProfileElementFilter.isClearableBottomChrome(
            frameInWindow: bottomStrip, windowBounds: win, hasScrollContent: false, isWindow: false, mode: .selfFull
        ))
        XCTAssertFalse(LKProfileElementFilter.isClearableBottomChrome(
            frameInWindow: bottomStrip, windowBounds: win, hasScrollContent: false, isWindow: false, mode: .otherGlassOnly
        ))
    }

    func testProfileSurfaceStyleMonotonicAndOtherIsLighter() {
        let settings = ProfileCanvasSettings.default
        let selfClear = LKProfileSurfaceStyle.resolve(
            settings: settings, mode: .selfFull, globalTransparency: 0.95,
            isDark: true, middlePolarity: .lightInkOnDarkGlass, hasWallpaper: true
        )
        let selfMid = LKProfileSurfaceStyle.resolve(
            settings: settings, mode: .selfFull, globalTransparency: 0.50,
            isDark: true, middlePolarity: .lightInkOnDarkGlass, hasWallpaper: true
        )
        let selfDense = LKProfileSurfaceStyle.resolve(
            settings: settings, mode: .selfFull, globalTransparency: 0.10,
            isDark: true, middlePolarity: .lightInkOnDarkGlass, hasWallpaper: true
        )
        XCTAssertLessThan(selfClear.fillAlpha, selfMid.fillAlpha)
        XCTAssertLessThan(selfMid.fillAlpha, selfDense.fillAlpha)

        let otherMid = LKProfileSurfaceStyle.resolve(
            settings: settings, mode: .otherGlassOnly, globalTransparency: 0.50,
            isDark: true, middlePolarity: .lightInkOnDarkGlass, hasWallpaper: true
        )
        XCTAssertLessThan(otherMid.fillAlpha, selfMid.fillAlpha)
        XCTAssertEqual(otherMid.borderWidth, 0.0)
        XCTAssertEqual(otherMid.borderAlpha, 0.0)

        let inactive = LKProfileSurfaceStyle.resolve(
            settings: settings, mode: .inactive, globalTransparency: 0.50,
            isDark: true, middlePolarity: .lightInkOnDarkGlass, hasWallpaper: true
        )
        XCTAssertEqual(inactive.fillAlpha, 0.0)

        let reduceT = LKProfileSurfaceStyle.resolve(
            settings: settings, mode: .selfFull, globalTransparency: 0.95,
            isDark: false, middlePolarity: .darkInkOnLightGlass, hasWallpaper: true, reduceTransparency: true
        )
        XCTAssertEqual(reduceT.fillAlpha, 0.86, accuracy: 0.001)
    }

    func testProfileConfigDecodingClampingDiagnosticsAndMenuUnlock() throws {
        // Older v2 JSON missing `profileCanvas` must decode cleanly to defaults.
        let decoded = try JSONDecoder().decode(LuminaConfig.self, from: Data("{\"schemaVersion\":2}".utf8))
        XCTAssertTrue(decoded.profileCanvasEnabled)
        XCTAssertEqual(decoded.profileCanvas, .default)

        // Out-of-range settings must clamp safely.
        var cfg = LuminaConfig.default
        cfg.profileCanvas.headerCornerRadius = 999
        cfg.profileCanvas.headerHorizontalInset = -15
        let clamped = cfg.clamped()
        XCTAssertEqual(clamped.profileCanvas.headerCornerRadius, ProfileCanvasSettings.maxCornerRadius)
        XCTAssertEqual(clamped.profileCanvas.headerHorizontalInset, ProfileCanvasSettings.minHorizontalInset)

        // Diagnostic report surfaces `profileCanvasSummary`.
        let diag = LKHostDiagnosticSnapshot(
            activeScope: .profileSelf,
            topViewControllerClass: "AWEUserHomeViewController",
            profileCanvasSummary: "profile-canvas=ON(mode=selfFull,vc=AWEUserHomeViewController,cleared=4,hdr=1,cards=1,protectedBtns=2)"
        )
        XCTAssertTrue(diag.formattedReport().contains("主页画布: profile-canvas=ON(mode=selfFull"))

        // Settings catalog now exposes `.profileAndFriends` as unlocked.
        let item = LKSettingsMenuCatalog.allItems.first { $0.id == .profileAndFriends }
        XCTAssertNotNil(item)
        XCTAssertTrue(item?.isAvailable == true)
        XCTAssertNil(item?.badgeText)
    }
}
