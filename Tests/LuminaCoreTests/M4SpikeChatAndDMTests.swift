import XCTest
@testable import LuminaCore
@testable import LKGlassKit
@testable import HostBridge
@testable import ChatRoomCanvas

final class M4SpikeChatAndDMTests: XCTestCase {

    func testChatRoomCanvasPolicyStrictlyScopedToChatRoom() {
        XCTAssertTrue(LKChatRoomCanvasPolicy.shouldActivate(masterEnabled: true, chatRoomCanvasEnabled: true, scope: .chatRoom))
        XCTAssertFalse(LKChatRoomCanvasPolicy.shouldActivate(masterEnabled: false, chatRoomCanvasEnabled: true, scope: .chatRoom))
        XCTAssertFalse(LKChatRoomCanvasPolicy.shouldActivate(masterEnabled: true, chatRoomCanvasEnabled: false, scope: .chatRoom))

        for scope in [SceneScope.homeFeed, .messages, .profileSelf, .profileOther, .other] {
            XCTAssertFalse(
                LKChatRoomCanvasPolicy.shouldActivate(masterEnabled: true, chatRoomCanvasEnabled: true, scope: scope),
                "ChatRoomCanvas MUST NOT activate on \(scope.rawValue)"
            )
        }
    }

    func testChatRoomElementFilterProtectsComposerBubblesAndAvatars() {
        let win = CGRect(x: 0, y: 0, width: 393, height: 852)
        // Top header without text inputs or scroll views -> clearable
        XCTAssertTrue(LKChatRoomElementFilter.isClearableTopChrome(
            frameInWindow: CGRect(x: 0, y: 0, width: 393, height: 98),
            windowBounds: win,
            hasScrollContent: false,
            containsTextInput: false,
            isWindow: false
        ))
        // Any container holding a text input -> NEVER cleared
        XCTAssertFalse(LKChatRoomElementFilter.isClearableTopChrome(
            frameInWindow: CGRect(x: 0, y: 0, width: 393, height: 98),
            windowBounds: win,
            hasScrollContent: false,
            containsTextInput: true,
            isWindow: false
        ))

        let cellBounds = CGRect(x: 0, y: 0, width: 393, height: 68)
        // Full-row structural background wrapper -> clearable
        XCTAssertTrue(LKChatRoomElementFilter.isClearableCellWrapper(
            frameInCell: CGRect(x: 0, y: 0, width: 393, height: 68),
            cellBounds: cellBounds,
            cornerRadius: 0,
            isImageView: false,
            isControlOrButton: false,
            isLabel: false,
            isScrollView: false,
            isTextInput: false
        ))
        // Narrow message bubble (width 220 < 88% of 393) -> NEVER cleared!
        XCTAssertFalse(LKChatRoomElementFilter.isClearableCellWrapper(
            frameInCell: CGRect(x: 60, y: 8, width: 220, height: 52),
            cellBounds: cellBounds,
            cornerRadius: 16,
            isImageView: false,
            isControlOrButton: false,
            isLabel: false,
            isScrollView: false,
            isTextInput: false
        ))
        // Avatar circle -> NEVER cleared!
        XCTAssertFalse(LKChatRoomElementFilter.isClearableCellWrapper(
            frameInCell: CGRect(x: 12, y: 12, width: 44, height: 44),
            cellBounds: cellBounds,
            cornerRadius: 22,
            isImageView: false,
            isControlOrButton: false,
            isLabel: false,
            isScrollView: false,
            isTextInput: false
        ))
    }

    func testHostInputClassifierFailClosedRules() {
        XCTAssertEqual(
            LKHostInputClassifier.classify(
                isEditingText: false, isSecureTextEntry: true,
                contentTypeToken: "password", placeholder: "密码", accessibilityLabel: nil, scope: .other
            ),
            .none
        )
        XCTAssertEqual(
            LKHostInputClassifier.classify(
                isEditingText: true, isSecureTextEntry: true,
                contentTypeToken: nil, placeholder: nil, accessibilityLabel: nil, scope: .chatRoom
            ),
            .secureTextEntry
        )
        XCTAssertEqual(
            LKHostInputClassifier.classify(
                isEditingText: true, isSecureTextEntry: false,
                contentTypeToken: "oneTimeCode", placeholder: "输入验证码", accessibilityLabel: nil, scope: .other
            ),
            .passwordOrOTP
        )
        XCTAssertEqual(
            LKHostInputClassifier.classify(
                isEditingText: true, isSecureTextEntry: false,
                contentTypeToken: nil, placeholder: "搜索抖音用户", accessibilityLabel: nil, scope: .homeFeed
            ),
            .searchField
        )
        XCTAssertEqual(
            LKHostInputClassifier.classify(
                isEditingText: true, isSecureTextEntry: false,
                contentTypeToken: nil, placeholder: "发消息", accessibilityLabel: nil, scope: .chatRoom
            ),
            .normalChatComposer
        )
        XCTAssertEqual(
            LKHostInputClassifier.classify(
                isEditingText: true, isSecureTextEntry: false,
                contentTypeToken: nil, placeholder: "善语结善缘，评论一下", accessibilityLabel: nil, scope: .homeFeed
            ),
            .normalCommentComposer
        )
        // Unknown text field outside chatRoom -> fail-closed .ambiguous
        XCTAssertEqual(
            LKHostInputClassifier.classify(
                isEditingText: true, isSecureTextEntry: false,
                contentTypeToken: nil, placeholder: "自定义输入框", accessibilityLabel: nil, scope: .other
            ),
            .ambiguous
        )
    }

    func testUnreadDeltaDetectorSkipsColdLaunchBaseline() {
        var detector = LKDMUnreadDeltaDetector()
        // Initial launch unread count (e.g. 30 from real Douyin diagnostic) must NOT fire a banner.
        XCTAssertNil(detector.observe(count: 30))
        XCTAssertTrue(detector.hasSettledBaseline)
        XCTAssertEqual(detector.lastObservedCount, 30)

        // Same or decreasing count -> nil
        XCTAssertNil(detector.observe(count: 30))
        XCTAssertNil(detector.observe(count: 28))

        // Positive delta -> emits exact delta!
        XCTAssertEqual(detector.observe(count: 31), 3)
        XCTAssertNil(detector.observe(count: 31))

        // Reset requires settling baseline again
        detector.reset()
        XCTAssertFalse(detector.hasSettledBaseline)
        XCTAssertNil(detector.observe(count: 5))
        XCTAssertEqual(detector.observe(count: 7), 2)
    }

    func testDiagnosticSnapshotSurfacesM4Lines() {
        let diag = LKHostDiagnosticSnapshot(
            activeScope: .chatRoom,
            topViewControllerClass: "AWEIMChatViewController",
            messagesCanvasSummary: "messages-canvas=OFF(vc=none,lists=0,cells=0,cleared=0,cards=0,hdr=0)",
            chatRoomCanvasSummary: "chat-canvas=ON(vc=AWEIMChatViewController,lists=1,cells=8,cleared=12,hdr=1)",
            dmBridgeSummary: "dm-bridge=ON(state=idle,q=0,chat=OFF,im=[AWEIMChatViewController])"
        )
        let report = diag.formattedReport()
        XCTAssertTrue(report.contains("聊天页画布: chat-canvas=ON(vc=AWEIMChatViewController"))
        XCTAssertTrue(report.contains("悬浮私信桥接: dm-bridge=ON(state=idle,q=0,chat=OFF,im=[AWEIMChatViewController])"))
    }
}
