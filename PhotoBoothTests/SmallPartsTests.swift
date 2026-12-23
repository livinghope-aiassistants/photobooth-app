import XCTest
@testable import PhotoBooth

final class SmallPartsTests: XCTestCase {

    func testSecondClickIsIgnoredDuringACapture() {
        var gate = CaptureGate()
        XCTAssertTrue(gate.beginCapture())
        XCTAssertFalse(gate.beginCapture())
        gate.beginReview()
        XCTAssertFalse(gate.beginCapture())
        gate.reset()
        XCTAssertTrue(gate.beginCapture())
    }

    func testFrameSlotHoldsOneFrame() {
        let slot = FrameSlot()
        XCTAssertTrue(slot.reserve())
        XCTAssertFalse(slot.reserve())
        slot.release()
        XCTAssertTrue(slot.reserve())
    }

    func testFrameRateIsMeasured() {
        var counter = FrameRateCounter()
        for frame in 0...60 { counter.recordFrame(at: Double(frame) / 30) }
        XCTAssertEqual(counter.rate(at: 2), 30, accuracy: 0.5)
        XCTAssertEqual(counter.rate(at: 10), 0)
    }
}
