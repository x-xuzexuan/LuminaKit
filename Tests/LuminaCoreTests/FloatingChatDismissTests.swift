import XCTest
@testable import LuminaCore
@testable import ChatRoomCanvas

final class FloatingChatDismissTests: XCTestCase {
    func testDismissCommitThresholds() {
        let tuning = MotionTuningParameters.m1InitialDefaults
        // Below both progress (0.28) and velocity (600) -> bounce back.
        XCTAssertFalse(FloatingChatDismissCalculator.shouldCommitDismiss(progress: 0.20, velocityY: 200, tuning: tuning))
        // Exceeds progress threshold -> commit dismiss.
        XCTAssertTrue(FloatingChatDismissCalculator.shouldCommitDismiss(progress: 0.30, velocityY: 50, tuning: tuning))
        // Exceeds velocity threshold even with small drag -> commit dismiss.
        XCTAssertTrue(FloatingChatDismissCalculator.shouldCommitDismiss(progress: 0.10, velocityY: 650, tuning: tuning))
    }

    func testScaleAndVeilInterpolation() {
        let tuning = MotionTuningParameters.m1InitialDefaults
        XCTAssertEqual(FloatingChatDismissCalculator.interpolatedScale(progress: 0.0, tuning: tuning), 1.0, accuracy: 0.001)
        XCTAssertEqual(FloatingChatDismissCalculator.interpolatedScale(progress: 1.0, tuning: tuning), 0.82, accuracy: 0.001)
        XCTAssertEqual(FloatingChatDismissCalculator.interpolatedVeilAlpha(progress: 0.0), 1.0, accuracy: 0.001)
        XCTAssertLessThan(FloatingChatDismissCalculator.interpolatedVeilAlpha(progress: 1.0), 0.15)
    }

    func testFourLevelNonEmptyPeerTitleFallback() {
        XCTAssertEqual(FloatingChatDismissCalculator.resolvedPeerTitle(remark: "备注名", nickname: "昵称", groupName: "群"), "备注名")
        XCTAssertEqual(FloatingChatDismissCalculator.resolvedPeerTitle(remark: "   ", nickname: "昵称", groupName: "群"), "昵称")
        XCTAssertEqual(FloatingChatDismissCalculator.resolvedPeerTitle(remark: nil, nickname: "", groupName: "群名"), "群名")
        XCTAssertEqual(FloatingChatDismissCalculator.resolvedPeerTitle(remark: nil, nickname: "  ", groupName: nil), "聊天")
    }
}
