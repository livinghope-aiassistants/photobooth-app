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
        let controller = OperatorWindowController(booth: booth, displays: DisplayManager())
        let window = try XCTUnwrap(controller.window)
        let content = try XCTUnwrap(window.contentView)

        // Check the normal size and the smallest size the window allows.
        for size in [NSSize(width: 1180, height: 720), window.contentMinSize] {
            window.setContentSize(size)
            content.layoutSubtreeIfNeeded()
            print("LAYOUT window \(content.bounds.size)")

            let views = allSubviews(of: content)
            let buttons = views.compactMap { $0 as? NSButton }
            for title in ["Capture", "Connect Camera", "Swap Screens", "Hide Guest Screen", "Open Photos Folder"] {
                let button = try XCTUnwrap(buttons.first { $0.title == title }, "\(title) is missing")
                let frame = button.convert(button.bounds, to: content)
                print("LAYOUT \(title) \(frame)")
                XCTAssertTrue(content.bounds.contains(frame), "\(title) is cut off: \(frame)")
                XCTAssertGreaterThanOrEqual(frame.width, button.intrinsicContentSize.width, "\(title) is squeezed")
                XCTAssertGreaterThan(frame.height, 15)
            }

            let pictures = views.compactMap { $0 as? PictureView }
                .sorted { $0.bounds.width > $1.bounds.width }
            XCTAssertEqual(pictures.count, 2)
            let live = pictures[0].convert(pictures[0].bounds, to: content)
            print("LAYOUT live view \(live)")
            XCTAssertGreaterThan(live.width, content.bounds.width / 2)
            XCTAssertGreaterThan(live.height, content.bounds.height / 2)
        }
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
