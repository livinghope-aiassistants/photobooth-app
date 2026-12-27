import XCTest
@testable import PhotoBooth

/// Builds a small session folder, then reads it back.
final class GroupArchiveTests: XCTestCase {
    private var root: URL!
    private var archive: GroupArchive!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let session = try XCTUnwrap(BoothSession(folder: root.appendingPathComponent("2026-12-26 Wedding")))
        archive = GroupArchive(session: session)
        let photos = PhotoStore(folder: session.photosFolder)
        let pages = PhotoStore(folder: session.layoutsFolder)
        for group in [1, 2, 12] {
            for photo in 1...3 {
                _ = try photos.save(Data("\(group)-\(photo)".utf8), fileExtension: "JPG", as: Shot(group: group, photo: photo))
            }
            _ = try pages.save(Data("page".utf8), fileExtension: "JPG", named: String(format: "Group %03d layout", group))
        }
        _ = try photos.save(Data("extra".utf8), fileExtension: "JPG")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func group(_ number: Int) throws -> GroupRecord {
        try XCTUnwrap(archive.groups().first { $0.number == number })
    }

    func testFilesBecomeGroupsNewestFirst() throws {
        let groups = archive.groups()
        XCTAssertEqual(groups.map(\.number), [12, 2, 1])
        XCTAssertEqual(groups[0].photos.map(\.lastPathComponent),
                       ["Group 012 photo 1.JPG", "Group 012 photo 2.JPG", "Group 012 photo 3.JPG"])
        XCTAssertEqual(groups[0].layout?.lastPathComponent, "Group 012 layout.JPG")
        XCTAssertLessThan(abs(groups[0].time.timeIntervalSinceNow), 60)
    }

    func testPrintsAreCountedAndRemembered() throws {
        archive.recordPrint(group: 2, what: "layout", copies: 2)
        archive.recordPrint(group: 2, what: "photo 1", copies: 1)
        // A new archive reads the same folder, as it would after a restart.
        archive = GroupArchive(session: archive.session)
        XCTAssertEqual(try group(2).copiesSent, 3)
        XCTAssertEqual(try group(1).copiesSent, 0)
        let log = try String(contentsOf: archive.printLog, encoding: .utf8)
        XCTAssertEqual(log.split(separator: "\n").count, 3)
    }

    func testOKToPostCopiesAndNeverTouchesTheOriginals() throws {
        try archive.setOKToPost(true, for: group(1))
        XCTAssertTrue(try group(1).isOKToPost)
        XCTAssertFalse(try group(12).isOKToPost)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: archive.postFolder.path).count, 4)
        // Doing it twice is harmless.
        try archive.setOKToPost(true, for: group(1))

        try archive.setOKToPost(false, for: group(1))
        XCTAssertFalse(try group(1).isOKToPost)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: archive.postFolder.path).count, 0)
        XCTAssertEqual(try group(1).photos.count, 3)
        XCTAssertNotNil(try group(1).layout)
    }

    func testSearchAndFilters() throws {
        archive.recordPrint(group: 1, what: "layout", copies: 1)
        try archive.setOKToPost(true, for: group(2))
        let groups = archive.groups()
        func find(_ text: String, _ filter: BacklogFilter = .all) -> [Int] {
            GroupArchive.matching(groups, search: text, filter: filter).map(\.number)
        }
        XCTAssertEqual(find(""), [12, 2, 1])
        XCTAssertEqual(find("1"), [12, 1])
        XCTAssertEqual(find("012"), [12])
        XCTAssertEqual(find("Group 2"), [2])
        XCTAssertEqual(find("", .notPrinted), [12, 2])
        XCTAssertEqual(find("", .okToPost), [2])
        XCTAssertEqual(find("99"), [])
    }

    func testAnEmptySessionHasNoGroups() throws {
        let empty = try XCTUnwrap(BoothSession(folder: root.appendingPathComponent("2026-12-27 Nothing")))
        XCTAssertTrue(GroupArchive(session: empty).groups().isEmpty)
    }
}
