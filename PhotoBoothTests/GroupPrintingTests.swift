import CoreGraphics
import XCTest
@testable import PhotoBooth

/// Stands in for the print desk, so these tests check only when prints happen.
@MainActor
private final class FakePrintMaker: PrintMaker {
    var count = 2
    var strip = false
    var page: CGImage?
    var hasPrinter = true
    var works = true
    var holdsPage = false
    var canPrint: Bool { hasPrinter && works }
    private(set) var printed: [Int] = []
    private(set) var finishedGroups: [Int] = []
    private var waiting: (@MainActor (CGImage?) -> Void)?

    init(page: CGImage?) { self.page = page }

    func photoCount(chosen: Int) -> Int { count }
    func isStrip(chosen: Int) -> Bool { strip }
    func begin(chosen: Int) {}
    func guide(forPhoto photo: Int) -> CGImage? { nil }
    func preview(chosen: Int) -> PagePreview? { nil }
    func finish(group: Int, photos: [CGImage?], done: @escaping @MainActor (CGImage?) -> Void) {
        finishedGroups.append(group)
        if holdsPage { waiting = done } else { done(page) }
    }
    func release() { waiting?(page) }
    func printLast(copies: Int) -> Bool {
        guard hasPrinter else { return false }
        printed.append(copies)
        return true
    }
}

final class GroupPrintingTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    @MainActor
    private func make(copies: Int = 1) throws -> (GroupSequence, FakePrintMaker) {
        let camera = FakeCamera()
        camera.answers = true
        let booth = BoothController(camera: camera, store: PhotoStore(folder: folder.appendingPathComponent("Single photos")))
        let maker = FakePrintMaker(page: try XCTUnwrap(TestPicture.makeFrame(seconds: 0)))
        let timing = GroupSequence.Timing(firstPose: 0.02, pose: 0.02, count: 0.02, review: 0.02, making: 5,
                                          finished: 1, tapRest: 0, forgetGroup: 30)
        let sequence = GroupSequence(booth: booth, settings: BoothSettings(copies: copies), printMaker: maker, timing: timing)
        booth.connect()
        return (sequence, maker)
    }

    @MainActor
    private func waitUntil(_ condition: () -> Bool, line: UInt = #line) async throws {
        for _ in 0..<1000 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTFail("Timed out", line: line)
    }

    @MainActor
    private func words(_ sequence: GroupSequence) -> (title: String, extra: String?) {
        if case .finished(_, let title, _, let extra, _) = sequence.scene { return (title, extra) }
        return ("", nil)
    }

    @MainActor
    func testEachGroupPrintsOnceByItself() async throws {
        let (sequence, maker) = try make(copies: 2)
        sequence.start()
        try await waitUntil { sequence.stage == .finished }
        XCTAssertEqual(maker.printed, [2])
        XCTAssertEqual(maker.finishedGroups, [1])
        XCTAssertEqual(words(sequence).title, "Printing now")
        try await waitUntil { sequence.stage == .welcome }
        XCTAssertEqual(maker.printed, [2])
    }

    @MainActor
    func testOneGroupCanHaveMorePrintsThenItGoesBack() async throws {
        let (sequence, maker) = try make(copies: 1)
        maker.strip = true
        sequence.setCopiesForGroup(3)
        sequence.start()
        // Someone else joins while the photos are being taken.
        sequence.setCopiesForGroup(4)
        try await waitUntil { sequence.stage == .finished }
        XCTAssertEqual(maker.printed, [4])
        if case .finished(_, _, let detail, let extra, _) = sequence.scene {
            XCTAssertEqual(detail, "8 strips are on their way")
            XCTAssertEqual(extra, "Print 2 more strips")
        }
        sequence.startOver()
        XCTAssertEqual(sequence.copiesForGroup, 1)
        XCTAssertEqual(sequence.settings.copies, 1)
        sequence.start()
        try await waitUntil { sequence.stage == .finished }
        XCTAssertEqual(maker.printed, [4, 1])
    }

    func testAmountsAreInWordsPeopleUse() {
        XCTAssertEqual(PrintWords.amount(sheets: 1, isStrip: true), "2 strips")
        XCTAssertEqual(PrintWords.amount(sheets: 1, isStrip: false), "1 print")
        XCTAssertEqual(PrintWords.amount(sheets: 5, isStrip: false), "5 prints")
    }

    @MainActor
    func testGuestsCanPrintThreeMoreCopies() async throws {
        let (sequence, maker) = try make()
        sequence.start()
        try await waitUntil { sequence.stage == .finished }
        XCTAssertNotNil(words(sequence).extra)
        for _ in 0..<6 { sequence.printExtra() }
        XCTAssertEqual(maker.printed, [1, 1, 1, 1])
        XCTAssertNil(words(sequence).extra)
    }

    @MainActor
    func testOutOfPaperTellsGuestsWhatToDo() async throws {
        let (sequence, maker) = try make()
        maker.works = false
        sequence.start()
        try await waitUntil { sequence.stage == .finished }
        // The Mac keeps the print in line until someone adds paper.
        XCTAssertEqual(maker.printed, [1])
        XCTAssertEqual(words(sequence).title, "Your photos are saved")
        XCTAssertNil(words(sequence).extra)
        sequence.printExtra()
        XCTAssertEqual(maker.printed, [1])
    }

    @MainActor
    func testNoPrinterStillFinishesTheGroup() async throws {
        let (sequence, maker) = try make()
        maker.hasPrinter = false
        sequence.start()
        try await waitUntil { sequence.stage == .finished }
        XCTAssertEqual(words(sequence).title, "All done")
    }

    @MainActor
    func testDontPrintMeansDontPrint() async throws {
        let (sequence, maker) = try make(copies: 0)
        sequence.start()
        try await waitUntil { sequence.stage == .finished }
        XCTAssertEqual(maker.printed, [])
        XCTAssertEqual(maker.finishedGroups, [1], "The page is still made and saved")
        XCTAssertEqual(words(sequence).title, "All done")
    }

    @MainActor
    func testStartOverWhileThePageIsMadeDoesNotPrint() async throws {
        let (sequence, maker) = try make()
        maker.holdsPage = true
        sequence.start()
        try await waitUntil { sequence.stage == .making }
        sequence.startOver()
        maker.release()
        XCTAssertEqual(maker.printed, [])
        XCTAssertEqual(sequence.stage, .welcome)
    }

    @MainActor
    func testPausingWhileThePageIsMadePrintsItOnce() async throws {
        let (sequence, maker) = try make()
        maker.holdsPage = true
        sequence.start()
        try await waitUntil { sequence.stage == .making }
        sequence.pause()
        maker.release()
        sequence.resume()
        XCTAssertEqual(sequence.stage, .finished)
        XCTAssertEqual(maker.printed, [1])
    }

    @MainActor
    func testTheBorderDecidesHowManyPhotos() async throws {
        let (sequence, maker) = try make()
        maker.count = 5
        if case .welcome(_, let detail, _, _) = sequence.scene { XCTAssertEqual(detail, "We'll take 5 photos and print them") }
        sequence.start()
        try await waitUntil { sequence.stage == .finished }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(
            atPath: folder.appendingPathComponent("Single photos").path).count, 5)
    }
}
