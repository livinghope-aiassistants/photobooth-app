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

    private func answer(_ answer: SharingAnswer, _ group: Int) throws {
        try archive.recordAnswer(answer, group: group)
        try archive.applyAnswer(group: group)
    }

    private var posted: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: archive.postFolder.path)) ?? []).sorted()
    }

    func testAYesMakesCopiesAndANoTakesThemAway() throws {
        try answer(.yes, 1)
        XCTAssertEqual(try group(1).answer, .yes)
        XCTAssertEqual(try group(12).answer, .notAsked)
        XCTAssertEqual(posted.count, 4)
        // Doing it twice is harmless.
        try answer(.yes, 1)
        XCTAssertEqual(posted.count, 4)

        try answer(.no, 1)
        XCTAssertEqual(try group(1).answer, .no)
        XCTAssertEqual(posted, [])
        XCTAssertEqual(try group(1).photos.count, 3)
        XCTAssertNotNil(try group(1).layout)

        // The latest answer counts, and the file keeps every one, even after a restart.
        archive = GroupArchive(session: archive.session)
        XCTAssertEqual(archive.answers(), [1: .no])
        XCTAssertEqual(try String(contentsOf: archive.answerLog, encoding: .utf8).split(separator: "\n").count, 4)
    }

    func testEveryPhotoIsLabeledEvenTheRetakes() throws {
        let photos = PhotoStore(folder: archive.session.photosFolder)
        _ = try photos.save(Data("again".utf8), fileExtension: "JPG", as: Shot(group: 2, photo: 1, isRetake: true))
        var labeled: [String] = []
        archive = GroupArchive(session: archive.session) { answer, file in
            XCTAssertEqual(answer, .no)
            labeled.append(file.lastPathComponent)
        }
        try archive.applyAnswer(group: 2)
        XCTAssertEqual(labeled, [], "Nobody asked, so nothing changes")
        try answer(.no, 2)
        XCTAssertEqual(labeled.count, 5)
        XCTAssertTrue(labeled.allSatisfy { $0.hasPrefix("Group 002") })
        XCTAssertEqual(posted, [])
    }

    func testIfLabelingFailsNothingIsPosted() throws {
        try answer(.yes, 1)
        archive = GroupArchive(session: archive.session) { _, _ in throw CocoaError(.fileWriteUnknown) }
        XCTAssertThrowsError(try answer(.no, 1))
        XCTAssertEqual(posted, [])
        XCTAssertEqual(try group(1).answer, .no)
    }

    func testSearchAndFilters() throws {
        archive.recordPrint(group: 1, what: "layout", copies: 1)
        try answer(.yes, 2)
        try answer(.no, 12)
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
        XCTAssertEqual(find("", .saidNo), [12])
        XCTAssertEqual(find("", .notAsked), [1])
        XCTAssertEqual(find("99"), [])
    }

    func testAnEmptySessionHasNoGroups() throws {
        let empty = try XCTUnwrap(BoothSession(folder: root.appendingPathComponent("2026-12-27 Nothing")))
        XCTAssertTrue(GroupArchive(session: empty).groups().isEmpty)
    }
}
