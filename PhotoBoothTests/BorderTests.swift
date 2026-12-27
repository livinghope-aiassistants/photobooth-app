import XCTest
@testable import PhotoBooth

/// Checks the border library and what gets sent to OpenAI. Nothing here uses the
/// internet or costs money.
final class BorderTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testLibraryKeepsBothBordersWithTheSameName() throws {
        let library = BorderLibrary(folder: folder)
        XCTAssertTrue(library.all().isEmpty)
        let first = try library.add(Data("one".utf8), name: "Snow")
        let second = try library.add(Data("two".utf8), name: "Snow")
        XCTAssertEqual(library.all().map(BorderLibrary.name), ["Snow", "Snow 2"])
        XCTAssertEqual(try Data(contentsOf: first), Data("one".utf8))
        XCTAssertEqual(library.match(for: second)?.lastPathComponent, "Snow 2.png")
        XCTAssertNil(library.match(for: folder.appendingPathComponent("missing.png")))
    }

    func testAwkwardNamesStayInTheLibrary() throws {
        let file = try BorderLibrary(folder: folder).add(Data("one".utf8), name: "../../Dad/Daughter")
        XCTAssertEqual(file.deletingLastPathComponent().path, folder.path)
        XCTAssertEqual(BorderLibrary.safeName(" \n"), "-")
        XCTAssertEqual(BorderLibrary.safeName("  "), "New border")
    }

    func testEveryPlanFitsOpenAIsSizeRules() {
        for spots in PhotoSpots.allCases {
            let size = spots.requestSize
            XCTAssertEqual(size.width % 16, 0)
            XCTAssertEqual(size.height % 16, 0)
            XCTAssertTrue((655_360...8_294_400).contains(size.width * size.height))
            XCTAssertLessThanOrEqual(Double(max(size.width, size.height)) / Double(min(size.width, size.height)), 3)
            // Exactly the page's shape, so nothing is cropped or stretched.
            XCTAssertEqual(size.width * spots.page.height, size.height * spots.page.width)
            XCTAssertGreaterThanOrEqual(size.width, spots.page.width)
        }
    }

    func testPromptHasTheSizeThePhotoSpotsAndYourWords() {
        let prompt = BorderPrompt.make(look: "  Gold stars on navy  ", words: "Spring Banquet 2027", spots: .stripOfThree)
        XCTAssertTrue(prompt.contains("600 x 1800"))
        XCTAssertTrue(prompt.contains("Photo area 3: starts 7% from the left and 56% from the top"))
        XCTAssertFalse(prompt.contains("Photo area 4"))
        XCTAssertTrue(prompt.contains("\"Spring Banquet 2027\""))
        XCTAssertTrue(prompt.hasSuffix("Gold stars on navy"))
        XCTAssertTrue(BorderPrompt.make(look: "Snow", words: "", spots: .uprightTwo).contains("Do not put any words"))
    }

    func testSuggestedName() {
        XCTAssertEqual(BorderPrompt.suggestedName(look: "Snow", words: "Christmas Eve"), "Christmas Eve")
        XCTAssertEqual(BorderPrompt.suggestedName(look: "one two three four five six seven", words: ""),
                       "one two three four five six")
        XCTAssertEqual(BorderPrompt.suggestedName(look: "", words: ""), "New border")
    }

    func testRequestIsBuiltTheWayOpenAIExpects() throws {
        let request = ImageService.request(prompt: "Stars", guide: Data("PICTURE".utf8), spots: .sidewaysFour,
                                           key: "test-key", boundary: "LINE")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "https://api.openai.com/v1/images/edits")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "multipart/form-data; boundary=LINE")
        let body = String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self)
        XCTAssertTrue(body.contains("name=\"size\"\r\n\r\n1824x1216\r\n"))
        XCTAssertTrue(body.contains("name=\"prompt\"\r\n\r\nStars\r\n"))
        XCTAssertTrue(body.contains("filename=\"guide.png\"\r\nContent-Type: image/png\r\n\r\nPICTURE\r\n--LINE--"))
        XCTAssertFalse(body.contains("test-key"))
    }

    func testAnswersAreUnderstood() throws {
        let good = Data(#"{"data":[{"b64_json":"UElDVFVSRQ=="}]}"#.utf8)
        XCTAssertEqual(try ImageService.picture(from: good, status: 200), Data("PICTURE".utf8))

        func problem(_ status: Int, _ code: String = "") -> ImageServiceProblem? {
            let answer = Data(#"{"error":{"code":"\#(code)","message":"Words"}}"#.utf8)
            do { _ = try ImageService.picture(from: answer, status: status) } catch { return error as? ImageServiceProblem }
            return nil
        }
        XCTAssertEqual(problem(401, "invalid_api_key"), .badKey)
        XCTAssertEqual(problem(403), .needsVerification)
        XCTAssertEqual(problem(429, "insufficient_quota"), .noCredit)
        XCTAssertEqual(problem(429, "rate_limit_exceeded"), .tooBusy)
        XCTAssertEqual(problem(400, "moderation_blocked"), .notAllowed)
        XCTAssertEqual(problem(400), .other("Words"))
        XCTAssertEqual(problem(200), .noPicture)
    }
}
