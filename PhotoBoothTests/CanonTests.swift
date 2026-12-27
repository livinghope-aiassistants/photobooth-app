import XCTest
@testable import PhotoBooth

/// Checks that don't need Canon's SDK or a camera.
final class CanonTests: XCTestCase {

    func testMissingSDKIsExplained() {
        let nowhere = URL(fileURLWithPath: "/no/such/place/EDSDK")
        XCTAssertThrowsError(try CanonLibrary.load(from: [nowhere])) { error in
            XCTAssertTrue(error.localizedDescription.contains("folder there named Canon SDK"))
        }
    }

    func testErrorsAreInPlainEnglishWithACode() {
        let focus = CanonProblem.message(for: 0x8D01)
        XCTAssertTrue(focus.contains("focus"))
        XCTAssertTrue(focus.contains("0x8D01"))
        XCTAssertTrue(CanonProblem.message(for: 0x1234).contains("0x1234"))
    }

    func testOnlyRealDisconnectionsStartAReconnect() {
        XCTAssertTrue(CanonProblem.meansDisconnected(0xC1))
        XCTAssertFalse(CanonProblem.meansDisconnected(CanonProblem.busy))
        XCTAssertFalse(CanonProblem.meansDisconnected(CanonProblem.notReady))
    }

    func testStructuresAreTheSizeCanonExpects() {
        XCTAssertEqual(MemoryLayout<CanonDeviceInfo>.size, 520)
        XCTAssertEqual(MemoryLayout<CanonFileInfo>.stride, 288)
        XCTAssertEqual(MemoryLayout<CanonCapacity>.size, 12)
    }
}
