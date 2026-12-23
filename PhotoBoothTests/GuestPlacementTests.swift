import XCTest
@testable import PhotoBooth

final class GuestPlacementTests: XCTestCase {
    private let main = DisplayInfo(id: "main", name: "Built-in Display")
    private let tv = DisplayInfo(id: "tv", name: "TV")

    private func place(_ displays: [DisplayInfo], _ choice: GuestChoice,
                       mirrored: Bool = false, on: Bool = true) -> GuestPlacement {
        GuestPlacementRules.placement(displays: displays, isMirrored: mirrored,
                                      choice: choice, isTurnedOn: on)
    }

    private func assertHidden(_ placement: GuestPlacement, line: UInt = #line) {
        if case .hidden = placement { return }
        XCTFail("Expected hidden, got \(placement)", line: line)
    }

    func testOneScreenUsesAPreviewWindow() {
        XCTAssertEqual(place([main], .automatic), .previewWindow)
    }

    func testSecondScreenIsPickedAutomatically() {
        XCTAssertEqual(place([main, tv], .automatic), .fullScreen(displayID: "tv"))
    }

    func testChosenScreenIsUsedWhateverTheOrder() {
        XCTAssertEqual(place([tv, main], .display(id: "tv")), .fullScreen(displayID: "tv"))
    }

    func testUnpluggingTheGuestScreenHidesTheWindow() {
        assertHidden(place([main], .display(id: "tv")))
    }

    func testGuestsNeverCoverTheOnlyScreen() {
        assertHidden(place([main], .display(id: "main")))
    }

    func testMirroredScreensAreReported() {
        assertHidden(place([main], .automatic, mirrored: true))
    }

    func testTurnedOffIsHidden() {
        assertHidden(place([main, tv], .automatic, on: false))
    }
}
