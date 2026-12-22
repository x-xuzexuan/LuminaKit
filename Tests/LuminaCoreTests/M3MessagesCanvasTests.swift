import XCTest
@testable import LuminaCore
@testable import LKGlassKit
@testable import HostBridge
@testable import MessagesCanvas
@testable import LuminaSettingsUI

final class M3MessagesCanvasTests: XCTestCase {

    func testMessagesCanvasActivationPolicyIsStrictlyScoped() {
        XCTAssertTrue(LKMessagesCanvasPolicy.shouldActivate(masterEnabled: true, messagesCanvasEnabled: true, scope: .messages))
        XCTAssertFalse(LKMessagesCanvasPolicy.shouldActivate(masterEnabled: false, messagesCanvasEnabled: true, scope: .messages))
        XCTAssertFalse(LKMessagesCanvasPolicy.shouldActivate(masterEnabled: true, messagesCanvasEnabled: false, scope: .messages))

        for scope in [SceneScope.homeFeed, .chatRoom, .profileSelf, .profileOther, .other] {
            XCTAssertFalse(
                LKMessagesCanvasPolicy.shouldActivate(masterEnabled: true, messagesCanvasEnabled: true, scope: scope),
                "MessagesCanvas MUST NOT activate on \(scope.rawValue)"
            )
        }
    }

    func testCardCornerPositionResolvesSingleTopMiddleBottom() {
        XCTAssertEqual(LKMessagesCardCornerPosition.resolve(row: 0, rowCountInSection: 1), .single)
        XCTAssertEqual(LKMessagesCardCornerPosition.resolve(row: 0, rowCountInSection: 0), .single)

        XCTAssertEqual(LKMessagesCardCornerPosition.resolve(row: 0, rowCountInSection: 3), .top)
        XCTAssertEqual(LKMessagesCardCornerPosition.resolve(row: 1, rowCountInSection: 3), .middle)
        XCTAssertEqual(LKMessagesCardCornerPosition.resolve(row: 2, rowCountInSection: 3), .bottom)
    }

    func testCellFilterProtectsAvatarsBadgesControlsAndTinyCells() {
        // Normal conversation row -> styleable
        XCTAssertTrue(LKMessagesCellFilter.isStyleableRow(frameWidth: 393, windowWidth: 393, frameHeight: 72))
        // Horizontal story avatar cell -> skipped
        XCTAssertFalse(LKMessagesCellFilter.isStyleableRow(frameWidth: 80, windowWidth: 393, frameHeight: 96))
        // Slim divider or oversized nested wrapper -> skipped
        XCTAssertFalse(LKMessagesCellFilter.isStyleableRow(frameWidth: 393, windowWidth: 393, frameHeight: 16))
        XCTAssertFalse(LKMessagesCellFilter.isStyleableRow(frameWidth: 393, windowWidth: 393, frameHeight: 420))

        let cellBounds = CGRect(x: 0, y: 0, width: 393, height: 76)
        // Wide opaque row wrapper container -> clearable
        XCTAssertTrue(LKMessagesCellFilter.isClearableRowSubcontainer(
            frameInCell: CGRect(x: 0, y: 0, width: 393, height: 76),
            cellBounds: cellBounds,
            cornerRadius: 0,
            isImageView: false,
            isControlOrButton: false,
            isLabel: false,
            isScrollView: false,
            isTextInput: false
        ))
        // Circular avatar view -> protected
        XCTAssertFalse(LKMessagesCellFilter.isClearableRowSubcontainer(
            frameInCell: CGRect(x: 16, y: 12, width: 52, height: 52),
            cellBounds: cellBounds,
            cornerRadius: 26,
            isImageView: false,
            isControlOrButton: false,
            isLabel: false,
            isScrollView: false,
            isTextInput: false
        ))
        // Unread badge pill -> protected
        XCTAssertFalse(LKMessagesCellFilter.isClearableRowSubcontainer(
            frameInCell: CGRect(x: 340, y: 40, width: 22, height: 22),
            cellBounds: cellBounds,
            cornerRadius: 11,
            isImageView: false,
            isControlOrButton: false,
            isLabel: false,
            isScrollView: false,
            isTextInput: false
        ))
        // ImageView / Control / Label / ScrollView -> protected
        XCTAssertFalse(LKMessagesCellFilter.isClearableRowSubcontainer(
            frameInCell: cellBounds, cellBounds: cellBounds, cornerRadius: 0,
            isImageView: true, isControlOrButton: false, isLabel: false, isScrollView: false, isTextInput: false
        ))
        XCTAssertFalse(LKMessagesCellFilter.isClearableRowSubcontainer(
            frameInCell: cellBounds, cellBounds: cellBounds, cornerRadius: 0,
            isImageView: false, isControlOrButton: true, isLabel: false, isScrollView: false, isTextInput: false
        ))
    }

    func testChromeFiltersClearTopHeaderAndBottomStripOnly() {
        let win = CGRect(x: 0, y: 0, width: 393, height: 852)
        // Top nav wrapper -> clearable
        XCTAssertTrue(LKMessagesCellFilter.isClearableTopChrome(
            frameInWindow: CGRect(x: 0, y: 0, width: 393, height: 98),
            windowBounds: win,
            hasScrollContent: false,
            isWindow: false
        ))
        // Full-screen container -> NEVER cleared as chrome
        XCTAssertFalse(LKMessagesCellFilter.isClearableTopChrome(
            frameInWindow: win,
            windowBounds: win,
            hasScrollContent: false,
            isWindow: false
        ))
        // Bottom safe-area band -> clearable
        XCTAssertTrue(LKMessagesCellFilter.isClearableBottomChrome(
            frameInWindow: CGRect(x: 0, y: 760, width: 393, height: 92),
            windowBounds: win,
            hasScrollContent: false,
            isWindow: false
        ))
        // Scrollable host -> NEVER cleared as bottom chrome
        XCTAssertFalse(LKMessagesCellFilter.isClearableBottomChrome(
            frameInWindow: CGRect(x: 0, y: 760, width: 393, height: 92),
            windowBounds: win,
            hasScrollContent: true,
            isWindow: false
        ))
    }

    func testMessagesSurfaceStyleMonotonicWithGlobalTransparency() {
        let settings = MessagesCanvasSettings.default
        let clear = LKMessagesSurfaceStyle.resolve(
            settings: settings,
            globalTransparency: 0.95,
            isDark: true,
            middlePolarity: .lightInkOnDarkGlass,
            hasWallpaper: true
        )
        let mid = LKMessagesSurfaceStyle.resolve(
            settings: settings,
            globalTransparency: 0.50,
            isDark: true,
            middlePolarity: .lightInkOnDarkGlass,
            hasWallpaper: true
        )
        let dense = LKMessagesSurfaceStyle.resolve(
            settings: settings,
            globalTransparency: 0.10,
            isDark: true,
            middlePolarity: .lightInkOnDarkGlass,
            hasWallpaper: true
        )
        XCTAssertLessThan(clear.fillAlpha, mid.fillAlpha)
        XCTAssertLessThan(mid.fillAlpha, dense.fillAlpha)

        let reduceT = LKMessagesSurfaceStyle.resolve(
            settings: settings,
            globalTransparency: 0.95,
            isDark: false,
            middlePolarity: .darkInkOnLightGlass,
            hasWallpaper: true,
            reduceTransparency: true
        )
        XCTAssertEqual(reduceT.fillAlpha, 0.88, accuracy: 0.001)
    }

    func testMessagesConfigBackwardsCompatibleDecodingAndClamping() throws {
        // Older v2 JSON missing `messagesCanvas` must decode cleanly to defaults.
        let decoded = try JSONDecoder().decode(LuminaConfig.self, from: Data("{\"schemaVersion\":2}".utf8))
        XCTAssertTrue(decoded.messagesCanvasEnabled)
        XCTAssertEqual(decoded.messagesCanvas, .default)

        // Out-of-range settings must clamp safely.
        var cfg = LuminaConfig.default
        cfg.messagesCanvas.cornerRadius = 999
        cfg.messagesCanvas.horizontalInset = -25
        let clamped = cfg.clamped()
        XCTAssertEqual(clamped.messagesCanvas.cornerRadius, MessagesCanvasSettings.maxCornerRadius)
        XCTAssertEqual(clamped.messagesCanvas.horizontalInset, MessagesCanvasSettings.minHorizontalInset)

        // Diagnostic snapshot surfaces live `messagesCanvasSummary`.
        let diag = LKHostDiagnosticSnapshot(
            activeScope: .messages,
            topViewControllerClass: "AWEIMSessionListViewController",
            messagesCanvasSummary: "messages-canvas=ON(vc=AWEIMSessionListViewController,lists=1,cells=10,cleared=22,cards=10,hdr=1)"
        )
        XCTAssertTrue(diag.formattedReport().contains("消息页画布: messages-canvas=ON(vc=AWEIMSessionListViewController"))

        // Settings catalog now exposes `.messagesCanvas` as unlocked.
        let messagesItem = LKSettingsMenuCatalog.allItems.first { $0.id == .messagesCanvas }
        XCTAssertNotNil(messagesItem)
        XCTAssertTrue(messagesItem?.isAvailable == true)
        XCTAssertNil(messagesItem?.badgeText)
    }
}
