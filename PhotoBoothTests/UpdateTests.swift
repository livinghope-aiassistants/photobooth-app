import CryptoKit
import XCTest
@testable import PhotoBooth

/// Plays the part of GitHub when it has had too many questions.
private final class BusyGitHub: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: url == Release.latestFile ? 200 : 403, httpVersion: nil, headerFields: nil)
        else { return }
        let fingerprint = String(repeating: "a", count: 64)
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("""
            {"tag_name":"build-999999","assets":[{"name":"PhotoBooth-app.zip","digest":"sha256:\(fingerprint)",
            "browser_download_url":"\(Release.downloadsFolder)build-999999/PhotoBooth-app.zip"}]}
            """.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

/// Checks updating with copies of the app in a temporary folder. The real app and
/// the internet are never touched.
final class UpdateTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func answer(tag: String = "build-9", file: String = "PhotoBooth-app.zip",
                        address: String = Release.downloadsFolder + "build-9/PhotoBooth-app.zip",
                        digest: String = "sha256:" + String(repeating: "a", count: 64)) -> Data {
        Data(#"{"tag_name":"\#(tag)","body":" New things\n","assets":[{"name":"\#(file)","browser_download_url":"\#(address)","digest":"\#(digest)"}]}"#.utf8)
    }

    func testGitHubsAnswerIsUnderstood() throws {
        let release = try XCTUnwrap(Release(json: answer()))
        XCTAssertEqual(release.number, 9)
        XCTAssertEqual(release.notes, "New things")
        XCTAssertEqual(release.sha256, String(repeating: "a", count: 64))
    }

    @MainActor
    func testABusyGitHubDoesNotHideAnUpdate() async {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BusyGitHub.self]
        let updater = Updater(session: URLSession(configuration: configuration))
        await updater.check()
        XCTAssertEqual(updater.available?.number, 999_999)
    }

    func testAnythingUnexpectedIsRefused() {
        XCTAssertNil(Release(json: Data("no".utf8)))
        XCTAssertNil(Release(json: answer(tag: "v9")))
        XCTAssertNil(Release(json: answer(file: "Other.zip")))
        XCTAssertNil(Release(json: answer(address: "https://example.com/PhotoBooth-app.zip")))
        XCTAssertNil(Release(json: answer(digest: "")))
    }

    private func run(_ command: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: command)
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, command)
    }

    /// Makes a tiny signed app with a version number.
    private func makeApp(in place: URL, number: Int, id: String = "com.churchlh.photobooth") throws -> URL {
        let app = place.appendingPathComponent("PhotoBooth.app")
        let programs = app.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: programs, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: programs.appendingPathComponent("PhotoBooth"))
        let info: NSDictionary = ["CFBundleIdentifier": id, "CFBundleVersion": "\(number)", "CFBundleExecutable": "PhotoBooth",
                                  "CFBundlePackageType": "APPL"]
        try info.write(to: app.appendingPathComponent("Contents/Info.plist"))
        try run("/usr/bin/codesign", ["--force", "--sign", "-", app.path])
        return app
    }

    private func makeDownload(number: Int, id: String = "com.churchlh.photobooth") throws -> (URL, String) {
        let app = try makeApp(in: folder.appendingPathComponent("new \(number) \(id)"), number: number, id: id)
        let zip = folder.appendingPathComponent("\(number) \(id).zip")
        try run("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.path, zip.path])
        return (zip, SHA256.hash(data: try Data(contentsOf: zip)).map { String(format: "%02x", $0) }.joined())
    }

    private func number(of app: URL) -> String? {
        NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleVersion"] as? String
    }

    func testANewVersionReplacesTheOldOneAndKeepsIt() throws {
        let app = try makeApp(in: folder.appendingPathComponent("Applications"), number: 8)
        let old = folder.appendingPathComponent("Previous version")
        let (zip, hash) = try makeDownload(number: 9)
        let release = try XCTUnwrap(Release(json: answer(digest: "sha256:" + hash)))
        try AppSwapper.checkPlace(app)
        try AppSwapper.install(zip: zip, release: release, over: app, keepOldIn: old)
        XCTAssertEqual(number(of: app), "9")
        XCTAssertEqual(number(of: old.appendingPathComponent("PhotoBooth.app")), "8")
        // Once more, now that there is already an old copy
        let (next, nextHash) = try makeDownload(number: 10)
        let later = try XCTUnwrap(Release(json: answer(tag: "build-10", digest: "sha256:" + nextHash)))
        try AppSwapper.install(zip: next, release: later, over: app, keepOldIn: old)
        XCTAssertEqual(number(of: app), "10")
        XCTAssertEqual(number(of: old.appendingPathComponent("PhotoBooth.app")), "9")
    }

    func testBadDownloadsChangeNothing() throws {
        let app = try makeApp(in: folder.appendingPathComponent("Applications"), number: 8)
        let old = folder.appendingPathComponent("Previous version")
        func attempt(_ zip: URL, _ hash: String) throws -> UpdateProblem? {
            let release = try XCTUnwrap(Release(json: answer(digest: "sha256:" + hash)))
            do { try AppSwapper.install(zip: zip, release: release, over: app, keepOldIn: old) } catch { return error as? UpdateProblem }
            return nil
        }
        let (good, _) = try makeDownload(number: 9)
        XCTAssertEqual(try attempt(good, String(repeating: "0", count: 64)), .damaged)
        let (otherApp, otherHash) = try makeDownload(number: 9, id: "com.example.other")
        XCTAssertEqual(try attempt(otherApp, otherHash), .wrongApp)
        let (older, olderHash) = try makeDownload(number: 7)
        XCTAssertEqual(try attempt(older, olderHash), .wrongApp)
        XCTAssertEqual(number(of: app), "8")
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
    }

    func testTheOldNameChangesOnceAndOnlyInApplications() throws {
        let elsewhere = try makeApp(in: folder.appendingPathComponent("Downloads"), number: 9)
        XCTAssertFalse(AppSwapper.takeNewName(elsewhere))
        let app = try makeApp(in: folder.appendingPathComponent("Applications"), number: 9)
        XCTAssertTrue(AppSwapper.takeNewName(app))
        XCTAssertEqual(number(of: AppSwapper.named(app)), "9")
        // A second copy must not land on top of the first.
        let another = try makeApp(in: folder.appendingPathComponent("Applications"), number: 8)
        XCTAssertFalse(AppSwapper.takeNewName(another))
        XCTAssertEqual(number(of: AppSwapper.named(app)), "9")
    }

    func testAnAppThatWasNeverMovedIsToldToMove() {
        XCTAssertThrowsError(try AppSwapper.checkPlace(URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/1/d/PhotoBooth.app"))) {
            XCTAssertEqual($0 as? UpdateProblem, .notInstalled)
        }
    }
}
