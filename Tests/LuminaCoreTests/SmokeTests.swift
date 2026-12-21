import XCTest
@testable import LuminaCore

final class SmokeTests: XCTestCase {
    func testVersionMetadata() {
        XCTAssertFalse(LuminaVersion.semanticVersion.isEmpty)
        XCTAssertTrue(LuminaVersion.zeroAudioEnforced)
    }
}
