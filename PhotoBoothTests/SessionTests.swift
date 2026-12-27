import XCTest
@testable import PhotoBooth

final class SessionTests: XCTestCase {
    private var root: URL!
    private var settings: UserDefaults!
    private let settingsName = "PhotoBoothTests-\(UUID().uuidString)"
    /// Noon on December 26, 2026, wherever the test runs.
    private let noon = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 12))!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        settings = try XCTUnwrap(UserDefaults(suiteName: settingsName))
    }

    override func tearDownWithError() throws {
        settings.removePersistentDomain(forName: settingsName)
        try? FileManager.default.removeItem(at: root)
    }

    @MainActor
    func testNewSessionMakesItsOwnFolder() throws {
        let session = try SessionLibrary(root: root, settings: settings).create(name: "Spring Banquet", date: noon)
        XCTAssertEqual(session.folderName, "2026-12-26 Spring Banquet")
        XCTAssertEqual(session.name, "Spring Banquet")
        XCTAssertTrue(FileManager.default.fileExists(atPath: session.photosFolder.path))
    }

    @MainActor
    func testSameNameOnTheSameDayIsNotMixedTogether() throws {
        let library = SessionLibrary(root: root, settings: settings)
        _ = try library.create(name: "Wedding", date: noon)
        let second = try library.create(name: "Wedding", date: noon)
        XCTAssertEqual(second.folderName, "2026-12-26 Wedding 2")
        XCTAssertEqual(library.all().count, 2)
    }

    @MainActor
    func testAwkwardNamesStayInsideTheFolder() throws {
        XCTAssertEqual(SessionLibrary.safeName("Dads/Daughters: 6:30"), "Dads-Daughters- 6-30")
        XCTAssertEqual(SessionLibrary.safeName("../../Desktop"), "-..-Desktop")
        XCTAssertEqual(SessionLibrary.safeName("   "), "Untitled")
        let session = try SessionLibrary(root: root, settings: settings).create(name: "../../Desktop", date: noon)
        XCTAssertEqual(session.folder.deletingLastPathComponent().path, root.path)
    }

    @MainActor
    func testReopeningAfterMidnightCarriesOnWithTheSameSession() throws {
        let library = SessionLibrary(root: root, settings: settings)
        let session = try library.create(name: "New Year's Eve", date: noon)
        library.markInUse(session, now: noon.addingTimeInterval(11 * 3600))
        let later = try library.openLastOrTest(now: noon.addingTimeInterval(13 * 3600))
        XCTAssertEqual(later.folderName, session.folderName)
    }

    @MainActor
    func testOldSessionIsNotReusedForTheNextEvent() throws {
        let library = SessionLibrary(root: root, settings: settings)
        let session = try library.create(name: "Wedding", date: noon)
        library.markInUse(session, now: noon)
        let nextDay = try library.openLastOrTest(now: noon.addingTimeInterval(24 * 3600))
        XCTAssertEqual(nextDay.folderName, "2026-12-27 Test photos")
    }

    @MainActor
    func testOtherFoldersAreNotListed() throws {
        let library = SessionLibrary(root: root, settings: settings)
        _ = try library.create(name: "Wedding", date: noon)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Backups"),
                                                withIntermediateDirectories: true)
        XCTAssertEqual(library.all().map(\.name), ["Wedding"])
    }

    @MainActor
    func testSimulatedPhotosHaveTheirOwnFolder() {
        XCTAssertNotEqual(SessionLibrary.defaultRoot(simulated: true), SessionLibrary.defaultRoot(simulated: false))
    }

    func testBoothSettingsAreRemembered() {
        XCTAssertEqual(BoothSettings(from: settings), BoothSettings())
        let changed = BoothSettings(photos: 4, countdown: 10, guestsCanStart: false, copies: 0)
        changed.save(to: settings)
        XCTAssertEqual(BoothSettings(from: settings), changed)
    }
}
