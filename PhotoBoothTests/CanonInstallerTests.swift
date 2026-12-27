import XCTest
@testable import PhotoBooth

/// Uses a made-up framework with the same layout as Canon's. Canon's own files are
/// never part of the tests.
final class CanonInstallerTests: XCTestCase {
    private var root: URL!
    private var destination: URL { root.appendingPathComponent("App/Canon SDK") }
    private let manager = FileManager.default

    override func setUpWithError() throws {
        root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? manager.removeItem(at: root)
    }

    /// Makes EDSDK/Framework/EDSDK.framework, shortcuts and all.
    @discardableResult
    private func makeSDK(in place: String, text: String = "code", hasShortcut: Bool = true) throws -> URL {
        let sdk = root.appendingPathComponent(place).appendingPathComponent("EDSDK")
        let framework = sdk.appendingPathComponent("Framework/EDSDK.framework")
        try manager.createDirectory(at: framework.appendingPathComponent("Versions/A"), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: framework.appendingPathComponent("Versions/A/EDSDK"))
        try manager.createSymbolicLink(atPath: framework.appendingPathComponent("Versions/Current").path, withDestinationPath: "A")
        if hasShortcut {
            try manager.createSymbolicLink(atPath: framework.appendingPathComponent("EDSDK").path,
                                           withDestinationPath: "Versions/Current/EDSDK")
        }
        return sdk
    }

    private func installed() -> String? {
        CanonInstaller.program(in: destination.appendingPathComponent("EDSDK.framework"))
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }

    private func run(_ command: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: command)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, command)
    }

    func testAnyFolderAroundTheFrameworkWorks() throws {
        let sdk = try makeSDK(in: "Canon SDK")
        for choice in [sdk.deletingLastPathComponent(), sdk, sdk.appendingPathComponent("Framework"),
                       sdk.appendingPathComponent("Framework/EDSDK.framework")] {
            try? manager.removeItem(at: destination)
            try CanonInstaller.install(from: choice, into: destination)
            XCTAssertEqual(installed(), "code", choice.lastPathComponent)
        }
    }

    func testAMissingShortcutIsNotAProblem() throws {
        let sdk = try makeSDK(in: "Moved", hasShortcut: false)
        try CanonInstaller.install(from: sdk, into: destination)
        XCTAssertEqual(installed(), "code")
    }

    func testCanonsOwnDownloadOpensLayerByLayer() throws {
        // A disk image, in a zip, in another zip, just like the real one
        let sdk = try makeSDK(in: "Disk")
        let image = root.appendingPathComponent("Macintosh.dmg")
        try run("/usr/bin/hdiutil", ["create", "-srcfolder", sdk.deletingLastPathComponent().path, "-volname", "Macintosh", image.path])
        let inside = root.appendingPathComponent("Inside")
        try manager.createDirectory(at: inside, withIntermediateDirectories: true)
        try run("/usr/bin/ditto", ["-c", "-k", image.path, inside.appendingPathComponent("Macintosh.dmg.zip").path])
        let download = root.appendingPathComponent("EDSDK_v13_Macintosh.zip")
        try run("/usr/bin/ditto", ["-c", "-k", inside.path, download.path])

        try CanonInstaller.install(from: download, into: destination)
        XCTAssertEqual(installed(), "code")
    }

    func testAWrongChoiceKeepsTheCopyThatWorks() throws {
        try CanonInstaller.install(from: makeSDK(in: "Good"), into: destination)
        let empty = root.appendingPathComponent("Empty")
        try manager.createDirectory(at: empty, withIntermediateDirectories: true)
        XCTAssertThrowsError(try CanonInstaller.install(from: empty, into: destination))
        let notAZip = root.appendingPathComponent("EDSDK.zip")
        try Data("no".utf8).write(to: notAZip)
        XCTAssertThrowsError(try CanonInstaller.install(from: notAZip, into: destination))
        XCTAssertEqual(installed(), "code")

        try CanonInstaller.install(from: makeSDK(in: "Newer", text: "newer code"), into: destination)
        XCTAssertEqual(installed(), "newer code")
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: destination.path), ["EDSDK.framework"])
    }
}
