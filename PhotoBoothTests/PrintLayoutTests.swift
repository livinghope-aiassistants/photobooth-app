import AppKit
import XCTest
@testable import PhotoBooth

/// A printer that keeps what it is sent instead of using paper.
@MainActor
private final class FakePrinter: PhotoPrinter {
    var name: String? = "Fake"
    var report = PrinterReport()
    var onChange: (() -> Void)?
    private(set) var sheets: [CGImage] = []
    func send(_ sheet: CGImage, copies: Int, title: String, isStrip: Bool) -> Bool {
        sheets.append(sheet)
        return true
    }
}

/// Makes real pages from real border files, then checks the colors on them.
final class PrintLayoutTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func template(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Border templates/\(name).png")
    }

    private func solid(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 300, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 300, height: 200))
        return try XCTUnwrap(context.makeImage())
    }

    /// The color at a spot, measured from the top left.
    private func color(_ image: CGImage, _ x: Int, _ y: Int) throws -> [Int] {
        let data = try XCTUnwrap(image.dataProvider?.data) as Data
        let start = y * image.bytesPerRow + x * 4
        return [Int(data[start]), Int(data[start + 1]), Int(data[start + 2])]
    }

    func testEveryTemplateMatchesItsName() throws {
        let expected = [("Sideways 4x6 - 1 photo", PageShape.sideways, 1), ("Sideways 4x6 - 4 photos", .sideways, 4),
                        ("Upright 4x6 - 2 photos", .upright, 2), ("Photo strip 2x6 - 3 photos", .strip, 3)]
        for (name, page, count) in expected {
            let layout = try PrintLayout.border(from: Data(contentsOf: template(name)))
            XCTAssertEqual(layout.page, page, name)
            XCTAssertEqual(layout.windows.count, count, name)
            XCTAssertEqual(layout.guides.count, count, name)
        }
        // The templates promise the same photo positions as the plain layouts.
        XCTAssertEqual(try PrintLayout.border(from: Data(contentsOf: template("Photo strip 2x6 - 3 photos"))).windows,
                       PrintLayout.plain(photos: 3).windows)
        XCTAssertEqual(try PrintLayout.border(from: Data(contentsOf: template("Sideways 4x6 - 4 photos"))).windows,
                       PrintLayout.plain(photos: 4).windows)
        XCTAssertEqual(try PrintLayout.border(from: Data(contentsOf: template("Sideways 4x6 - 1 photo"))).windows,
                       PrintLayout.plain(photos: 1).windows)
    }

    func testPhotosLandInTheirWindowsUnderTheBorder() throws {
        let layout = try PrintLayout.border(from: Data(contentsOf: template("Photo strip 2x6 - 3 photos")))
        let page = try XCTUnwrap(layout.compose(photos: [solid(1, 0, 0), solid(0, 1, 0), solid(0, 0, 1)],
                                                title: "Test", day: "Today"))
        XCTAssertEqual([page.width, page.height], [600, 1800])
        XCTAssertEqual(try color(page, 300, 265), [255, 0, 0], "Photo 1 is at the top")
        XCTAssertEqual(try color(page, 300, 745), [0, 255, 0])
        XCTAssertEqual(try color(page, 300, 1225), [0, 0, 255])
        XCTAssertEqual(try color(page, 15, 900), [138, 147, 150], "The border covers the rest")
        XCTAssertEqual(try color(page, 42, 265), [255, 0, 0], "No gap along the window's edge")

        let sheet = try XCTUnwrap(PrintLayout.sheet(for: page))
        XCTAssertEqual([sheet.width, sheet.height], [1200, 1800], "Two strips fill one 4 x 6")
        XCTAssertEqual(try color(sheet, 900, 265), [255, 0, 0])
    }

    func testPlainLayoutsHaveWordsUnderThePhotos() throws {
        for photos in [1, 3, 4] {
            let layout = PrintLayout.plain(photos: photos)
            XCTAssertEqual(layout.windows.count, photos)
            let page = try XCTUnwrap(layout.compose(photos: Array(repeating: solid(1, 0, 0), count: photos),
                                                    title: "The Living Hope Daddy Daughter Date Night And Dessert Party",
                                                    day: "December 26, 2026"))
            let bottom = Int(layout.windows.map(\.maxY).max() ?? 0)
            var teal = 0
            for y in stride(from: bottom + 4, to: page.height, by: 3) {
                for x in stride(from: 0, to: page.width, by: 3) {
                    let dot = try color(page, x, y)
                    // The name is teal: little red, more green and blue.
                    if dot[0] < 80 && dot[1] > 110 && dot[2] > 120 {
                        teal += 1
                        XCTAssertTrue(x > page.width / 20 && x < page.width * 19 / 20, "The name runs off the page")
                    }
                }
            }
            XCTAssertGreaterThan(teal, 50, "The event name is missing with \(photos) photos")
        }
    }

    func testTheEmptyPageHasHolesOnlyWhereThePhotosGo() throws {
        for photos in [1, 3, 4] {
            let layout = PrintLayout.plain(photos: photos)
            let page = try XCTUnwrap(layout.emptyPage(title: "Test", day: "Today"))
            let data = try XCTUnwrap(page.dataProvider?.data) as Data
            func alpha(_ x: Int, _ y: Int) -> UInt8 { data[y * page.bytesPerRow + x * 4 + 3] }
            for window in layout.windows { XCTAssertEqual(alpha(Int(window.midX), Int(window.midY)), 0) }
            XCTAssertEqual(alpha(5, 5), 255)
        }
    }

    func testBadBordersExplainThemselves() throws {
        XCTAssertThrowsError(try PrintLayout.border(from: Data("no".utf8))) {
            XCTAssertEqual($0 as? BorderProblem, .unreadable)
        }
        let small = try XCTUnwrap(NSBitmapImageRep(cgImage: solid(1, 0, 0)).representation(using: .png, properties: [:]))
        XCTAssertThrowsError(try PrintLayout.border(from: small)) {
            XCTAssertEqual($0 as? BorderProblem, .tooSmall(width: 300, height: 200))
        }
    }

    @MainActor
    func testEachSessionKeepsItsOwnBorder() async throws {
        let settings = try XCTUnwrap(UserDefaults(suiteName: "PhotoBoothTests-\(UUID().uuidString)"))
        let library = SessionLibrary(root: root, settings: settings)
        let wedding = try library.create(name: "Wedding")
        let banquet = try library.create(name: "Banquet")
        let printer = FakePrinter()
        let desk = PrintDesk(printer: printer, session: wedding)

        try desk.chooseBorder(template("Upright 4x6 - 2 photos"), for: wedding)
        XCTAssertEqual(desk.photoCount(chosen: 3), 2)
        desk.use(banquet)
        XCTAssertEqual(desk.photoCount(chosen: 3), 3)
        desk.use(wedding)
        XCTAssertEqual(desk.photoCount(chosen: 3), 2)

        // Make a page, and check that it was saved and can be printed.
        desk.begin(chosen: 3)
        let photos = [try solid(1, 0, 0), try solid(0, 0, 1)]
        let page: CGImage? = await withCheckedContinuation { done in
            desk.finish(group: 7, photos: photos) { done.resume(returning: $0) }
        }
        XCTAssertNotNil(page)
        let file = wedding.layoutsFolder.appendingPathComponent("Group 007 layout.JPG")
        XCTAssertEqual(PhotoPreview.pixelSize(of: try Data(contentsOf: file))?.width, 1200)
        XCTAssertTrue(desk.printLast(copies: 1))
        XCTAssertEqual(printer.sheets.count, 1)
    }

    /// GitHub's Mac has a pretend printer. On a Mac with no printers, this is skipped.
    @MainActor
    func testPrinterChoicesSurviveARestart() throws {
        guard let name = NSPrinter.printerNames.first, let printer = NSPrinter(name: name) else {
            throw XCTSkip("This Mac has no printer")
        }
        let settings = try XCTUnwrap(UserDefaults(suiteName: "PhotoBoothTests-\(UUID().uuidString)"))
        let info = NSPrintInfo()
        info.printer = printer
        info.paperSize = NSSize(width: 288, height: 432)
        info.dictionary()[NSPrintInfo.AttributeKey.copies] = 3
        info.updateFromPMPrintSettings()
        MacPrinter(saved: settings).remember(info)

        let after = MacPrinter(saved: settings)
        XCTAssertEqual(after.name, name)
        let again = try XCTUnwrap(after.makeInfo())
        XCTAssertEqual(again.printer.name, name)
        XCTAssertEqual(again.paperSize.width, 288, accuracy: 2)
        XCTAssertEqual(again.paperSize.height, 432, accuracy: 2)

        // Strips use the usual settings until they get their own.
        XCTAssertFalse(after.hasStripSettings)
        XCTAssertEqual(try XCTUnwrap(after.makeInfo(forStrips: true)).paperSize.width, 288, accuracy: 2)
        info.paperSize = NSSize(width: 612, height: 792)
        after.remember(info, forStrips: true)
        XCTAssertEqual(try XCTUnwrap(after.makeInfo(forStrips: true)).paperSize.width, 612, accuracy: 2)
        XCTAssertEqual(try XCTUnwrap(after.makeInfo()).paperSize.width, 288, accuracy: 2)
        after.forgetStripSettings()
        XCTAssertEqual(try XCTUnwrap(after.makeInfo(forStrips: true)).paperSize.width, 288, accuracy: 2)
    }

    func testLongDay() async {
        let day = await PrintDesk.longDay("2026-12-26")
        XCTAssertEqual(day, "December 26, 2026")
    }
}
