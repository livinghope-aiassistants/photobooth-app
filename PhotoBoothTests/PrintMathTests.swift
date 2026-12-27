import XCTest
@testable import PhotoBooth

/// Checks the arithmetic with tiny pictures drawn as text. A dot is see-through
/// and a # is solid.
final class PrintMathTests: XCTestCase {

    private func alpha(_ rows: [String]) -> (dots: [UInt8], width: Int, height: Int) {
        (rows.joined().map { $0 == "#" ? 255 : 0 }, rows[0].count, rows.count)
    }

    func testWindowsAreFoundInReadingOrder() {
        let page = alpha([
            "##########",
            "#...##...#",
            "#...##...#",
            "##########",
            "#...##...#",
            "#...##...#",
            "##########"
        ])
        XCTAssertEqual(PrintMath.windows(alpha: page.dots, width: page.width, height: page.height), [
            CGRect(x: 1, y: 1, width: 3, height: 2), CGRect(x: 6, y: 1, width: 3, height: 2),
            CGRect(x: 1, y: 4, width: 3, height: 2), CGRect(x: 6, y: 4, width: 3, height: 2)
        ])
    }

    func testSlightlyUnevenWindowsStillReadLeftToRight() {
        let left = CGRect(x: 0, y: 12, width: 100, height: 100)
        let right = CGRect(x: 200, y: 0, width: 100, height: 100)
        XCTAssertEqual(PrintMath.readingOrder([right, left]), [left, right])
    }

    func testSolidDesignHasNoWindows() {
        let page = alpha(["####", "####"])
        XCTAssertTrue(PrintMath.windows(alpha: page.dots, width: 4, height: 2).isEmpty)
    }

    func testTinyHolesAreIgnored() {
        var dots = [UInt8](repeating: 255, count: 100 * 100)
        dots[5050] = 0
        XCTAssertTrue(PrintMath.windows(alpha: dots, width: 100, height: 100).isEmpty)
    }

    func testPhotoFillsAWindowFromTheMiddle() {
        // A 3:2 photo in a square window loses the same amount from each side.
        let part = PrintMath.visiblePart(ofPhoto: CGSize(width: 960, height: 640), in: CGSize(width: 300, height: 300))
        XCTAssertEqual(part, CGRect(x: 160, y: 0, width: 640, height: 640))
    }

    func testGuideIsGrayOutsideWhiteAtTheEdgeAndClearInside() {
        let dots = PrintMath.guide(width: 960, height: 640, window: CGRect(x: 0, y: 0, width: 300, height: 300),
                                   alpha: nil, pageWidth: 300, pageHeight: 300)
        func dot(_ x: Int, _ y: Int) -> [UInt8] { Array(dots[(y * 960 + x) * 4..<(y * 960 + x) * 4 + 4]) }
        XCTAssertEqual(dot(100, 320), [118, 118, 118, 255], "Outside the print is solid gray")
        XCTAssertEqual(dot(161, 320), [255, 255, 255, 255], "The edge is a white line")
        XCTAssertEqual(dot(480, 320), [0, 0, 0, 0], "The middle is clear")
        XCTAssertEqual(dot(480, 1), [255, 255, 255, 255], "The line closes along the top")
        XCTAssertEqual(dot(860, 320), [118, 118, 118, 255])
    }

    func testDecorationsThatPokeIntoTheWindowAreGray() {
        var alpha = [UInt8](repeating: 0, count: 300 * 200)
        for y in 0..<50 { for x in 0..<50 { alpha[y * 300 + x] = 255 } }
        let dots = PrintMath.guide(width: 960, height: 640, window: CGRect(x: 0, y: 0, width: 300, height: 200),
                                   alpha: alpha, pageWidth: 300, pageHeight: 200)
        XCTAssertEqual(dots[(60 * 960 + 60) * 4], 118)
        XCTAssertEqual(dots[(60 * 960 + 60) * 4 + 3], 255)
        XCTAssertEqual(dots[(320 * 960 + 480) * 4 + 3], 0)
    }

    func testPageShapes() {
        XCTAssertEqual(PageShape.matching(width: 1800, height: 1200), .sideways)
        XCTAssertEqual(PageShape.matching(width: 2400, height: 3600), .upright)
        XCTAssertEqual(PageShape.matching(width: 600, height: 1800), .strip)
        XCTAssertNil(PageShape.matching(width: 1080, height: 1080))
        XCTAssertNil(PageShape.matching(width: 1800, height: 0))
    }

    func testPhotoPaperIsFilledToTheEdge() {
        // A sideways 6 x 4 sheet on upright paper that is a little under 4 x 6
        let place = PrintMath.placement(sheet: CGSize(width: 432, height: 288), paper: CGSize(width: 283, height: 420))
        XCTAssertTrue(place.isTurned)
        XCTAssertLessThanOrEqual(place.rect.minX, 0)
        XCTAssertLessThanOrEqual(place.rect.minY, 0)
        XCTAssertGreaterThanOrEqual(place.rect.maxX, 283)
        XCTAssertGreaterThanOrEqual(place.rect.maxY, 420)
    }

    func testLetterPaperPrintsAtTrueSizeInTheMiddle() {
        let place = PrintMath.placement(sheet: CGSize(width: 288, height: 432), paper: CGSize(width: 612, height: 792))
        XCTAssertFalse(place.isTurned)
        XCTAssertEqual(place.rect, CGRect(x: 162, y: 180, width: 288, height: 432))
    }

    func testPrinterProblemsAreInPlainEnglish() {
        let empty = PrinterReport(options: "copies=1 printer-state=4 printer-state-reasons=media-empty-error,media-needed",
                                  jobs: "Booth-12 me 1024 Sat\nBooth-13 me 1024 Sat\n")
        XCTAssertEqual(empty.problem, "The printer is out of paper.")
        XCTAssertEqual(empty.waiting, 2)
        XCTAssertNil(PrinterReport(options: "printer-state=3 printer-state-reasons=none").problem)
        XCTAssertNil(PrinterReport(options: "printer-state=4 printer-state-reasons=media-low-warning").problem)
        XCTAssertNotNil(PrinterReport(options: "printer-state=5 printer-state-reasons=paused").problem)
    }
}
