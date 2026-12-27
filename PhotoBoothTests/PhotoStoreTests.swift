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

    func testRetakeKeepsBothPhotos() throws {
        let store = PhotoStore(folder: folder.appendingPathComponent("Single photos"))
        _ = try store.save(Data("one".utf8), fileExtension: "JPG", as: Shot(group: 7, photo: 2))
        let kept = try store.save(Data("two".utf8), fileExtension: "JPG",
                                  as: Shot(group: 7, photo: 2, isRetake: true))

        XCTAssertEqual(kept.lastPathComponent, "Group 007 photo 2.JPG")
        XCTAssertEqual(try Data(contentsOf: kept), Data("two".utf8))
        let first = store.retakesFolder.appendingPathComponent("Group 007 photo 2.JPG")
        XCTAssertEqual(try Data(contentsOf: first), Data("one".utf8))
    }

    func testGroupPhotoIsNeverReplacedByAccident() throws {
        let store = PhotoStore(folder: folder)
        let first = try store.save(Data("one".utf8), fileExtension: "JPG", as: Shot(group: 1, photo: 1))
        let second = try store.save(Data("two".utf8), fileExtension: "JPG", as: Shot(group: 1, photo: 1))
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(try Data(contentsOf: first), Data("one".utf8))
    }

    func testGroupNumbersCarryOnFromTheFolder() throws {
        let store = PhotoStore(folder: folder)
        XCTAssertEqual(store.nextGroupNumber(), 1)
        _ = try store.save(Data("one".utf8), fileExtension: "JPG", as: Shot(group: 41, photo: 1))
        _ = try store.save(Data("two".utf8), fileExtension: "JPG")
        XCTAssertEqual(store.nextGroupNumber(), 42)
    }
}
