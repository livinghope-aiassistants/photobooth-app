import AppKit
import XCTest
@testable import PhotoBooth

/// Checks the real windows and pictures. These need a Mac to run.
final class ScreenTests: XCTestCase {

    @MainActor
    func testEveryControlFitsInTheOperatorWindow() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let booth = BoothController(camera: SimulatedCameraProvider(),
                                    store: PhotoStore(folder: folder, prefix: "TEST"))
        let session = try XCTUnwrap(BoothSession(folder: folder.appendingPathComponent("2026-12-26 Test")))
        let desk = PrintDesk(printer: MacPrinter(), session: session)
        let sequence = GroupSequence(booth: booth, settings: BoothSettings(), printMaker: desk)
        let controller = OperatorWindowController(booth: booth, sequence: sequence, desk: desk, displays: DisplayManager())
        let long = try XCTUnwrap(BoothSession(folder: folder.appendingPathComponent(
            "2026-12-26 The Living Hope Daddy Daughter Date Night And Dessert Party")))
        controller.showSessions([long], current: long)
        controller.showBorders([], current: nil)
        // Show the update button too, so its place is checked along with the rest.
        controller.showUpdate(try XCTUnwrap(Release(json: Data("""
            {"tag_name":"build-9","assets":[{"name":"PhotoBooth-app.zip","digest":"sha256:\(String(repeating: "a", count: 64))",
            "browser_download_url":"\(Release.downloadsFolder)build-9/PhotoBooth-app.zip"}]}
            """.utf8))))
        let window = try XCTUnwrap(controller.window)
        let content = try XCTUnwrap(window.contentView)

        // Two groups, so both pairs of Yes and No buttons are showing.
        try FileManager.default.createDirectory(at: session.folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try desk.setAnswer(.yes, group: 41)
        try desk.setAnswer(.no, group: 42)
        desk.use(session)
        controller.refresh()
        let answers = allSubviews(of: content).compactMap { $0 as? NSSegmentedControl }
        XCTAssertEqual(answers.map(\.selectedSegment), [1, 0])
        XCTAssertTrue(answers.allSatisfy { $0.isEnabled && !$0.isHidden })
        answers[0].selectedSegment = 0
        answers[0].sendAction(answers[0].action, to: answers[0].target)
        XCTAssertEqual(desk.answers[42], .yes)

        // Check the normal size and the smallest size the window allows.
        for size in [NSSize(width: 1180, height: 780), window.contentMinSize] {
            window.setContentSize(size)
            content.layoutSubtreeIfNeeded()
            print("LAYOUT window \(content.bounds.size)")

            let views = allSubviews(of: content)
            let buttons = views.compactMap { $0 as? NSButton }
            for title in ["Capture", "Start Photos", "Pause Booth", "New Session", "Connect Camera",
                          "Swap Screens", "Hide Guest Screen", "Open Folder",
                          "Guests can start it themselves", "Photo Backlog", "Settings", "Update Available",
                          "Print Last Again"] {
                let button = try XCTUnwrap(buttons.first { $0.title == title }, "\(title) is missing")
                let frame = button.convert(button.bounds, to: content)
                print("LAYOUT \(title) \(frame)")
                XCTAssertTrue(content.bounds.contains(frame), "\(title) is cut off: \(frame)")
                XCTAssertGreaterThanOrEqual(frame.width, button.intrinsicContentSize.width, "\(title) is squeezed")
                XCTAssertGreaterThan(frame.height, 15)
            }

            // A menu with no choices would look like an empty box.
            for menu in views.compactMap({ $0 as? NSPopUpButton }) {
                XCTAssertGreaterThan(menu.numberOfItems, 0, "An empty menu: \(menu)")
                XCTAssertFalse(menu.title.isEmpty, "A menu with no words: \(menu)")
            }

            // Nothing may sit on top of anything else.
            let controls = views.filter { ($0 is NSControl) && !$0.isHiddenOrHasHiddenAncestor && $0.bounds.width > 0 }
                .filter { !(($0 as? NSTextField)?.stringValue.isEmpty ?? false) }
                
                // Mac buttons have an invisible margin. Measure the part you can see.
                .map { ($0, $0.convert($0.alignmentRect(forFrame: $0.frame), from: $0.superview) as NSRect) }
                .map { ($0.0, $0.0.convert($0.1, to: content)) }
            for (index, first) in controls.enumerated() {
                XCTAssertTrue(content.bounds.contains(first.1), "\(first.0) is cut off: \(first.1)")
                for second in controls[(index + 1)...] where !first.0.isDescendant(of: second.0)
                    && !second.0.isDescendant(of: first.0) {
                    let overlap = first.1.insetBy(dx: 2, dy: 2).intersection(second.1.insetBy(dx: 2, dy: 2))
                    XCTAssertTrue(overlap.isEmpty, "\(first.0) covers \(second.0): \(overlap)")
                }
            }

            let pictures = views.compactMap { $0 as? PictureView }
                .sorted { $0.bounds.width > $1.bounds.width }
            XCTAssertEqual(pictures.count, 2)
            let live = pictures[0].convert(pictures[0].bounds, to: content)
            print("LAYOUT live view \(live)")
            let start = try XCTUnwrap(buttons.first { $0.title == "Start Photos" })
            XCTAssertEqual(start.convert(start.bounds, to: content).maxX, live.maxX, accuracy: 8,
                           "The buttons should line up with the right edge of the picture")
            let message = try XCTUnwrap(views.compactMap { $0 as? NSTextField }
                .first { $0.stringValue == booth.message.text })
            XCTAssertEqual(message.convert(message.bounds, to: content).width, live.width, accuracy: 8,
                           "The message needs the full width")
            XCTAssertGreaterThan(live.width, content.bounds.width / 2)
            XCTAssertGreaterThan(live.height, content.bounds.height * 0.45)
        }
    }

    /// Checks each guest screen at a small touchscreen, a TV and an upright screen.
    @MainActor
    func testGuestScreensFitAndTheButtonsWork() throws {
        let image = try XCTUnwrap(TestPicture.makeFrame(seconds: 1))
        let strip = try XCTUnwrap(PrintLayout.plain(photos: 3).compose(photos: [image], title: "Test", day: "Today"))
        let sideways = try XCTUnwrap(PrintLayout.plain(photos: 1).compose(photos: [image], title: "Test", day: "Today"))
        let page = try preview(photos: 3)
        let four = GroupProgress(photos: [image, image, nil, nil], current: 3)
        let view = GuestView()
        var taps = 0
        var retakes = 0
        view.onTap = { taps += 1 }
        view.onRetake = { retakes += 1 }
        let long = "The Living Hope Daddy Daughter Date Night And Dessert Party"
        let scenes: [GuestScene] = [
            .waiting,
            .welcome(title: "Spring Banquet", detail: "We'll take 3 photos for you", showsStart: true, page: page),
            .welcome(title: long, detail: "We'll take 3 photos for you", showsStart: true, page: page),
            .live(caption: "Let's try that one again", number: nil, guide: image, progress: four),
            .live(caption: "Look at the camera", number: 10, guide: image, progress: four),
            .photo(image, caption: "Keep this one?", showsRetake: true, guide: image, progress: four),
            .photo(image, caption: "Got it", showsRetake: false, guide: nil, progress: nil),
            .photo(image, caption: nil, showsRetake: true, guide: image, progress: four, nextButton: "Next photo"),
            .photo(image, caption: "Got it", showsRetake: false, guide: nil, progress: four, nextButton: "Next photo"),
            .making(page: page, photos: [image, image, nil]),
            .making(page: nil, photos: []),
            .finished(pictures: [image], title: "All done", detail: "Your photos are saved. Thank you", extraButton: nil),
            .finished(pictures: [image, image, image, image], title: "Your photos are saved",
                      detail: "Ask a team member for your print", extraButton: nil),
            .finished(pictures: [strip], title: "Printing now", detail: "2 copies are on their way",
                      extraButton: "Print another copy"),
            .finished(pictures: [sideways], title: "Printing now", detail: "Your copy is on its way",
                      extraButton: "Print another copy"),
            .finished(pictures: [strip], title: "Printing now", detail: "2 strips are on their way",
                      extraButton: "Print 2 more strips", nextButton: "Next group"),
            .finished(pictures: [sideways], title: "Your photos are saved", detail: "Ask a team member for your print",
                      extraButton: "Print another copy", nextButton: "Next group"),
            .finished(pictures: [image, image, image], title: "All done", detail: "Your photos are saved. Thank you",
                      extraButton: nil, nextButton: "Next group")
        ]
        for size in [NSSize(width: 1280, height: 720), NSSize(width: 1920, height: 1080), NSSize(width: 1024, height: 768), NSSize(width: 720, height: 1280)] {
            view.setFrameSize(size)
            for scene in scenes {
                view.show(scene)
                view.layoutSubtreeIfNeeded()
                let shown = view.subviews.filter { !$0.isHidden }
                // The big picture sits behind the words. Everything else needs its own space.
                let words = shown.filter { !($0 is BandView) && (!($0 is PictureView) || $0.frame.width < view.bounds.width - 1) }
                for item in shown {
                    XCTAssertTrue(view.bounds.insetBy(dx: -1, dy: -1).contains(item.frame),
                                  "\(item) is cut off at \(size): \(item.frame)")
                }
                for (index, first) in words.enumerated() {
                    for second in words[(index + 1)...] {
                        XCTAssertFalse(first.frame.insetBy(dx: 1, dy: 1).intersects(second.frame.insetBy(dx: 1, dy: 1)),
                                       "\(first) covers \(second) at \(size)")
                    }
                }
            }
        }

        view.setFrameSize(NSSize(width: 1280, height: 720))
        view.show(.welcome(title: "Test", detail: "Test", showsStart: true, page: nil))
        view.layoutSubtreeIfNeeded()
        view.touched(at: NSPoint(x: 640, y: 360))
        XCTAssertEqual(taps, 1)

        view.show(.photo(image, caption: "Keep this one?", showsRetake: true, guide: image, progress: nil))
        view.layoutSubtreeIfNeeded()
        view.touched(at: NSPoint(x: 640, y: 100))
        XCTAssertEqual(retakes, 0, "Only the button takes the photo again")
        let button = try XCTUnwrap(view.subviews.compactMap { $0 as? BlockView }.first { $0.text == "Take it again" })
        view.touched(at: NSPoint(x: button.frame.midX, y: button.frame.midY))
        XCTAssertEqual(retakes, 1)
        XCTAssertEqual(taps, 1)

        var extras = 0
        view.onExtraCopy = { extras += 1 }
        view.show(.finished(pictures: [strip], title: "Test", detail: "Test", extraButton: "Print another copy"))
        view.layoutSubtreeIfNeeded()
        let more = try XCTUnwrap(view.subviews.compactMap { $0 as? BlockView }.first { $0.text == "Print another copy" })
        view.touched(at: NSPoint(x: more.frame.midX, y: more.frame.midY))
        XCTAssertEqual(extras, 1)
        XCTAssertEqual(taps, 1)

        // Waiting for a tap: each button does its own job, even close to its edge.
        view.show(.photo(image, caption: nil, showsRetake: true, guide: image, progress: nil, nextButton: "Next photo"))
        view.layoutSubtreeIfNeeded()
        view.touched(at: NSPoint(x: 640, y: 100))
        XCTAssertEqual([taps, retakes], [1, 1], "Only the buttons decide")
        let next = try XCTUnwrap(view.subviews.compactMap { $0 as? BlockView }.first { $0.text == "Next photo" })
        view.touched(at: NSPoint(x: next.frame.minX + 2, y: next.frame.midY))
        XCTAssertEqual([taps, retakes], [2, 1])

        view.show(.finished(pictures: [strip], title: "Test", detail: "Test", extraButton: "Print another copy",
                            nextButton: "Next group"))
        view.layoutSubtreeIfNeeded()
        let done = try XCTUnwrap(view.subviews.compactMap { $0 as? BlockView }.first { $0.text == "Next group" })
        view.touched(at: NSPoint(x: done.frame.minX + 2, y: done.frame.minY + 2))
        XCTAssertEqual([taps, extras], [3, 1])
    }

    private func preview(photos: Int) throws -> PagePreview {
        let layout = PrintLayout.plain(photos: photos)
        return PagePreview(image: try XCTUnwrap(layout.emptyPage(title: "Spring Banquet", day: "December 27, 2026")),
                           windows: layout.windows)
    }

    func testBrandFontsTravelWithTheApp() {
        XCTAssertTrue(Brand.areFontsReady)
        for face in Brand.Face.allCases { XCTAssertEqual(Brand.font(face, 20).fontName, face.rawValue) }
    }

    func testSimulatedPhotoIsFullSizeAndPreviewIsSmall() throws {
        let data = try XCTUnwrap(TestPicture.makePhoto())
        let size = try XCTUnwrap(PhotoPreview.pixelSize(of: data))
        XCTAssertEqual(size.width, 6000)
        XCTAssertEqual(size.height, 4000)

        let preview = try XCTUnwrap(PhotoPreview.make(from: data, maxPixels: 2048))
        XCTAssertEqual(preview.width, 2048)
        XCTAssertEqual(Double(preview.width) / Double(preview.height), 1.5, accuracy: 0.01)
    }

    @MainActor
    private func allSubviews(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + allSubviews(of: $0) }
    }
}
