import XCTest
@testable import PhotoBooth

final class PhotoStoreTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testFileNameHasDateTimeAndNumber() throws {
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let name = PhotoStore.fileName(prefix: "TEST", date: Date(timeIntervalSince1970: 0),
                                       number: 7, fileExtension: "JPG", timeZone: utc)
        XCTAssertEqual(name, "TEST_19700101_000000_0007.JPG")
    }

    func testTwoPhotosInTheSameSecondAreBothKept() throws {
        let store = PhotoStore(folder: folder, prefix: "TEST")
        let date = Date()
        let first = try store.save(Data("one".utf8), fileExtension: "JPG", date: date)
        let second = try store.save(Data("two".utf8), fileExtension: "JPG", date: date)

        XCTAssertNotEqual(first, second)
        XCTAssertEqual(try Data(contentsOf: first), Data("one".utf8))
        XCTAssertEqual(try Data(contentsOf: second), Data("two".utf8))
    }

    func testNoTemporaryFilesAreLeftBehind() throws {
        let store = PhotoStore(folder: folder, prefix: "TEST")
        _ = try store.save(Data("one".utf8), fileExtension: "JPG")
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(files.count, 1)
    }

    func testSimulatedPhotosHaveTheirOwnFolder() {
        XCTAssertNotEqual(PhotoStore.defaultFolder(simulated: true),
                          PhotoStore.defaultFolder(simulated: false))
    }
}
