import AppKit
import ImageIO
import XCTest
@testable import PhotoBooth

/// Stands in for OpenAI's service, so these tests cost nothing and need no internet.
private final class FakeOpenAI: URLProtocol {
    static var status = 200
    static var answer = Data()
    static var lastRequest: URLRequest?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        FakeOpenAI.lastRequest = request
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: FakeOpenAI.status, httpVersion: nil, headerFields: nil)
        else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: FakeOpenAI.answer)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor
private final class PaperlessPrinter: PhotoPrinter {
    var name: String? = "Fake"
    var report = PrinterReport()
    var onChange: (() -> Void)?
    private(set) var jobs: [(width: Int, height: Int, copies: Int, isStrip: Bool)] = []
    func send(_ sheet: CGImage, copies: Int, title: String, isStrip: Bool) -> Bool {
        jobs.append((sheet.width, sheet.height, copies, isStrip))
        return true
    }
}

/// Checks cutting borders, making them with the stand-in service, and the backlog,
/// settings and border windows. These need a Mac.
final class ToolWindowTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func solid(_ width: Int, _ height: Int) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }

    func testAnyPictureBecomesABorderWithExactWindows() throws {
        for spots in PhotoSpots.allCases {
            let size = spots.requestSize
            // The size OpenAI sends back, and a square from somewhere else
            for picture in [try solid(size.width, size.height), try solid(1024, 1024)] {
                let layout = try PrintLayout.border(from: BorderCutter.cut(picture, spots: spots))
                XCTAssertEqual(layout.page, spots.page)
                XCTAssertEqual(layout.windows, spots.windows, spots.title)
            }
        }
        XCTAssertThrowsError(try BorderCutter.cut(solid(300, 200), spots: .sidewaysOne))
    }

    func testAPictureFromTheServiceBecomesABorder() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeOpenAI.self]
        let service = ImageService(session: URLSession(configuration: configuration))
        let spots = PhotoSpots.stripOfThree
        let art = try XCTUnwrap(NSBitmapImageRep(cgImage: solid(608, 1824)).representation(using: .png, properties: [:]))
        FakeOpenAI.status = 200
        FakeOpenAI.answer = Data(#"{"data":[{"b64_json":"\#(art.base64EncodedString())"}]}"#.utf8)

        let guide = try BorderCutter.guidePicture(for: spots)
        let answer = try await service.makeArt(prompt: "Stars", guide: guide, spots: spots, key: "test-key")
        let layout = try PrintLayout.border(from: BorderCutter.cut(BorderCutter.picture(from: answer), spots: spots))
        XCTAssertEqual(layout.windows, spots.windows)
        XCTAssertEqual(FakeOpenAI.lastRequest?.url?.host, "api.openai.com")
        XCTAssertEqual(FakeOpenAI.lastRequest?.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")

        FakeOpenAI.status = 401
        FakeOpenAI.answer = Data(#"{"error":{"code":"invalid_api_key","message":"No"}}"#.utf8)
        do {
            _ = try await service.makeArt(prompt: "Stars", guide: guide, spots: spots, key: "bad")
            XCTFail("A bad key should fail")
        } catch {
            XCTAssertEqual(error as? ImageServiceProblem, .badKey)
        }
    }

    func testTheKeyIsKeptInTheKeychain() throws {
        let keeper = KeyKeeper(service: "com.churchlh.photobooth.tests")
        keeper.remove()
        XCTAssertFalse(keeper.hasKey)
        try XCTSkipUnless(keeper.save("test-key"), "This Mac's Keychain is locked")
        XCTAssertTrue(keeper.hasKey)
        XCTAssertEqual(keeper.read(), "test-key")
        keeper.save("another")
        XCTAssertEqual(keeper.read(), "another")
        keeper.remove()
        XCTAssertNil(keeper.read())
    }

    /// Makes a session with real pictures in it.
    @MainActor
    private func makeDesk(groups: Int) throws -> (PrintDesk, PaperlessPrinter) {
        let session = try XCTUnwrap(BoothSession(folder: root.appendingPathComponent("2026-12-26 Wedding")))
        let jpeg = try XCTUnwrap(PrintLayout.jpeg(solid(960, 640)))
        let page = try XCTUnwrap(PrintLayout.jpeg(solid(600, 1800)))
        for group in 1..<(groups + 1) {
            for photo in 1...3 {
                _ = try PhotoStore(folder: session.photosFolder).save(jpeg, fileExtension: "JPG", as: Shot(group: group, photo: photo))
            }
            _ = try PhotoStore(folder: session.layoutsFolder).save(page, fileExtension: "JPG",
                                                                   named: String(format: "Group %03d layout", group))
        }
        let printer = PaperlessPrinter()
        return (PrintDesk(printer: printer, session: session), printer)
    }

    @MainActor
    private func waitUntil(_ condition: () -> Bool, line: UInt = #line) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Timed out", line: line)
    }

    @MainActor
    func testReprintsUseTheRightPaperShapeAndAreLogged() async throws {
        let (desk, printer) = try makeDesk(groups: 1)
        let group = try XCTUnwrap(desk.archive.groups().first)
        desk.print(try XCTUnwrap(group.layout), group: 1, what: "layout", copies: 2) { _ in }
        desk.print(group.photos[0], group: 1, what: "photo 1", copies: 1) { _ in }
        try await waitUntil { printer.jobs.count == 2 }
        XCTAssertEqual([printer.jobs[0].width, printer.jobs[0].height, printer.jobs[0].copies], [1200, 1800, 2],
                       "Two strips share a sheet")
        XCTAssertEqual([printer.jobs[1].width, printer.jobs[1].height], [1800, 1200], "One photo fills the sheet")
        XCTAssertEqual(printer.jobs.map(\.isStrip), [true, false], "Only the strip may be cut in half")
        XCTAssertEqual(desk.archive.groups().first?.copiesSent, 3)
    }

    @MainActor
    func testBacklogShowsEveryGroupAndFits() throws {
        let (desk, _) = try makeDesk(groups: 5)
        let backlog = BacklogWindowController(desk: desk)
        XCTAssertEqual(backlog.shown.map(\.number), [5, 4, 3, 2, 1])
        try checkFit(backlog.window, titles: ["Print Page", "Print Ticked", "Tick All", "Open Folder"])

        let empty = try XCTUnwrap(BoothSession(folder: root.appendingPathComponent("2026-12-27 Empty")))
        desk.use(empty)
        backlog.reload()
        XCTAssertTrue(backlog.shown.isEmpty)
    }

    @MainActor
    func testAnAnswerIsWrittenInsideThePhotos() async throws {
        let (desk, _) = try makeDesk(groups: 2)
        var posing: Int? = 2
        desk.groupInProgress = { posing }
        try desk.setAnswer(.yes, group: 1)
        try desk.setAnswer(.no, group: 2)
        let groups = desk.archive.groups()
        XCTAssertEqual(groups.map(\.answer), [.no, .yes])
        try await waitUntil { (try? FileManager.default.contentsOfDirectory(atPath: desk.archive.postFolder.path).count) == 4 }
        for file in groups[1].photos { XCTAssertEqual(PhotoLabel.keywords(in: file), ["OK to post"]) }
        XCTAssertEqual(PhotoLabel.keywords(in: desk.archive.postFolder.appendingPathComponent("Group 001 photo 1.JPG")), ["OK to post"])
        XCTAssertEqual(PhotoLabel.keywords(in: groups[0].photos[0]), [], "Group 2 is still posing, so leave its files alone")
        posing = nil
        desk.applyAnswer(group: 2)
        try await waitUntil { PhotoLabel.keywords(in: groups[0].photos[2]) == ["Do not post"] }
        XCTAssertNil(desk.problem)
        // It all comes back when the session is opened again.
        desk.use(desk.archive.session)
        XCTAssertEqual(desk.answers, [1: .yes, 2: .no])
        XCTAssertEqual(desk.newestGroup, 2)
    }

    /// The label must never cost any quality, or anything the camera wrote.
    func testALabelChangesNothingElse() throws {
        let file = root.appendingPathComponent("photo.JPG")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let picture = try XCTUnwrap(TestPicture.makeFrame(seconds: 1))
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(file as CFURL, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, picture, [
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "Canon EOS R6", kCGImagePropertyTIFFOrientation: 1],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:12:26 19:04:10", kCGImagePropertyExifISOSpeedRatings: [800]],
            kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCKeywords: ["Wedding"]]
        ] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let taken = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: taken], ofItemAtPath: file.path)

        func pixels() throws -> Data {
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(file as CFURL, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            return try XCTUnwrap(image.dataProvider?.data) as Data
        }
        let before = try pixels()
        XCTAssertEqual(PhotoLabel.keywords(in: file), ["Wedding"])
        for (answer, words) in [(SharingAnswer.yes, ["Wedding", "OK to post"]), (.no, ["Wedding", "Do not post"]),
                                (.no, ["Wedding", "Do not post"]), (.notAsked, ["Wedding"])] {
            try PhotoLabel.write(answer, to: file)
            XCTAssertEqual(PhotoLabel.keywords(in: file), words)
            XCTAssertEqual(try pixels(), before, "Every pixel must be the same")
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(file as CFURL, nil))
            let facts = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
            let exif = facts[kCGImagePropertyExifDictionary] as? [CFString: Any]
            XCTAssertEqual((facts[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFModel] as? String, "Canon EOS R6")
            XCTAssertEqual(exif?[kCGImagePropertyExifDateTimeOriginal] as? String, "2026:12:26 19:04:10")
            XCTAssertEqual(exif?[kCGImagePropertyExifISOSpeedRatings] as? [Int], [800])
            let date = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
            XCTAssertEqual(date, taken)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["photo.JPG"], "No leftovers")

        // With no other keywords, taking the label away leaves none.
        let plain = root.appendingPathComponent("plain.JPG")
        try XCTUnwrap(PrintLayout.jpeg(solid(60, 40))).write(to: plain)
        try PhotoLabel.write(.yes, to: plain)
        try PhotoLabel.write(.notAsked, to: plain)
        XCTAssertEqual(PhotoLabel.keywords(in: plain), [])
    }

    @MainActor
    func testSettingsAndBorderMakerFit() throws {
        let (desk, _) = try makeDesk(groups: 0)
        let library = BorderLibrary(folder: root.appendingPathComponent("Borders"))
        try library.add(BorderCutter.cut(solid(1024, 1024), spots: .stripOfThree), name: "Snow")
        let keys = KeyKeeper(service: "com.churchlh.photobooth.tests.window")
        let settings = SettingsWindowController(library: library, desk: desk, updater: Updater(), keys: keys)
        try checkFit(settings.window, titles: ["Add Border", "Make One with ChatGPT", "Open Borders Folder", "Move to Trash"])
        settings.select(.guestScreen)
        var changed: BoothSettings?
        settings.boothSettings = { BoothSettings(photos: 4, photoHold: 0, groupHold: 60) }
        settings.onBoothSettings = { changed = $0 }
        settings.refresh()
        try checkFit(settings.window, titles: ["Wait for a tap", "Move on after 1 minute"])
        let menus = everything(in: try XCTUnwrap(settings.window?.contentView)).compactMap { $0 as? NSPopUpButton }
        let photoMenu = try XCTUnwrap(menus.first { $0.title == "Wait for a tap" })
        photoMenu.selectItem(withTitle: "Move on after 10 seconds")
        photoMenu.sendAction(photoMenu.action, to: photoMenu.target)
        XCTAssertEqual(changed, BoothSettings(photos: 4, photoHold: 10, groupHold: 60), "Everything else stays as it was")
        settings.select(.printer)
        try checkFit(settings.window, titles: ["Printer Setup", "Print Test Page", "Strip Setup", "Use the Same Settings"])
        settings.select(.camera)
        try checkFit(settings.window, titles: ["Choose Canon SDK"])
        settings.select(.chatGPT)
        try checkFit(settings.window, titles: ["Save Key", "Get a Key from OpenAI", "Remove Key"])

        settings.select(.updates)
        try checkFit(settings.window, titles: ["Check for Updates", "Install and Reopen", "See All Versions on GitHub"])

        let maker = BorderMakerWindowController(keys: keys)
        try checkFit(maker.window, titles: ["Make Border", "Use ChatGPT Website", "Add Border", "Keep Border"])
    }

    /// Every named button must be there, fully inside the window, and not covered.
    @MainActor
    private func checkFit(_ window: NSWindow?, titles: [String], line: UInt = #line) throws {
        let window = try XCTUnwrap(window)
        let content = try XCTUnwrap(window.contentView)
        for size in [content.bounds.size, window.contentMinSize] {
            window.setContentSize(size)
            content.layoutSubtreeIfNeeded()
            XCTAssertEqual(content.bounds.width, size.width, accuracy: 1, "\(window.title) can't shrink", line: line)
            XCTAssertEqual(content.bounds.height, size.height, accuracy: 1, "\(window.title) can't shrink", line: line)
            let controls = everything(in: content).filter {
                $0 is NSControl && !$0.isHiddenOrHasHiddenAncestor && $0.bounds.width > 0 && !($0.superview is NSControl)
                    && $0.enclosingScrollView == nil && !(($0 as? NSTextField)?.stringValue.isEmpty == true && !(($0 as? NSTextField)?.isEditable ?? false))
            }
            for title in titles {
                let button = try XCTUnwrap(controls.compactMap { $0 as? NSButton }.first { $0.title == title }, "\(title) is missing", line: line)
                XCTAssertGreaterThanOrEqual(button.frame.width + 1, button.intrinsicContentSize.width, "\(title) is squeezed", line: line)
            }
            let frames = controls.map { ($0, $0.convert($0.bounds, to: content)) }
            for (index, first) in frames.enumerated() {
                XCTAssertTrue(content.bounds.insetBy(dx: -4, dy: -4).contains(first.1), "\(first.0) is cut off at \(size): \(first.1)", line: line)
                for second in frames[(index + 1)...] where !second.0.isDescendant(of: first.0)
                    && !first.0.isDescendant(of: second.0) {
                    let overlap = first.1.insetBy(dx: 3, dy: 3).intersection(second.1.insetBy(dx: 3, dy: 3))
                    XCTAssertTrue(overlap.isEmpty, "\(first.0) covers \(second.0) at \(size): \(overlap)", line: line)
                }
            }
        }
    }

    @MainActor
    private func everything(in view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + everything(in: $0) }
    }
}
