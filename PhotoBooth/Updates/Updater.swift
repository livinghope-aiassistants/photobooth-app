import AppKit
import CryptoKit

/// Checks GitHub for a newer version and, when you say so, installs it.
///
/// It checks by itself but never installs by itself. An event is the worst time for
/// the app to change, so that choice is always yours.
@MainActor
final class Updater {

    enum State: Equatable {
        case idle, checking, upToDate, installing
        case available(Release)
        case failed(String)
    }

    var onChange: (() -> Void)?
    private(set) var state = State.idle {
        didSet { onChange?() }
    }

    private let session: URLSession
    private var timer: Timer?

    /// GitHub gives every build a number, and it is stored inside the app.
    static var currentNumber: Int {
        Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
    }

    init(session: URLSession = .shared) {
        self.session = session
    }

    /// The newer version, if there is one.
    var available: Release? {
        if case .available(let release) = state { return release }
        return nil
    }

    /// Checks shortly after the app opens, then every 6 hours.
    func startChecking() {
        Task { await check(isQuiet: true) }
        let timer = Timer(timeInterval: 6 * 60 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { _ = Task { await self?.check(isQuiet: true) } }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// A quiet check says nothing if it fails. Many events have no internet.
    func check(isQuiet: Bool = false) async {
        guard state != .checking, state != .installing else { return }
        let before = state
        state = .checking
        do {
            var release = try? await ask(Release.latest)
            if release == nil { release = try await ask(Release.latestFile) }
            guard let release else { throw UpdateProblem.notPublished }
            state = release.number > Updater.currentNumber ? .available(release) : .upToDate
        } catch {
            state = isQuiet ? before : .failed(error.localizedDescription)
        }
    }

    private func ask(_ address: URL) async throws -> Release {
        var request = URLRequest(url: address, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json, application/octet-stream", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await session.data(for: request) else { throw UpdateProblem.offline }
        guard (response as? HTTPURLResponse)?.statusCode == 200, let release = Release(json: data) else {
            throw UpdateProblem.notPublished
        }
        return release
    }

    /// Downloads the new version, checks it and swaps it in. The caller reopens the app.
    func install(_ release: Release) async throws {
        state = .installing
        do {
            let app = Bundle.main.bundleURL
            try AppSwapper.checkPlace(app)
            guard let (zip, response) = try? await session.download(from: release.download),
                  (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateProblem.offline }
            defer { try? FileManager.default.removeItem(at: zip) }
            // Unzipping takes a moment, so do it away from the main thread.
            try await Task.detached {
                try AppSwapper.install(zip: zip, release: release, over: app)
            }.value
        } catch {
            state = .available(release)
            throw error
        }
    }

    /// Quits, waits for the old copy to finish closing, then opens the new one.
    static func reopen(_ app: URL = Bundle.main.bundleURL) {
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; open \"$2\"", "reopen",
                            "\(ProcessInfo.processInfo.processIdentifier)", app.path]
        try? helper.run()
        NSApp.terminate(nil)
    }
}

/// The careful part: makes sure a download is right before it replaces anything.
enum AppSwapper {

    /// The version you had before is kept here, in case you want it back.
    static var previousFolder: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("Photo Booth/Previous version")
    }

    /// macOS runs a freshly downloaded app from a hidden, locked place until you
    /// move it. The app can't replace itself there.
    static func checkPlace(_ app: URL) throws {
        let folder = app.deletingLastPathComponent().path
        if app.path.contains("/AppTranslocation/") || !FileManager.default.isWritableFile(atPath: folder) {
            throw UpdateProblem.notInstalled
        }
    }

    /// The same place, with the app's real name.
    static func named(_ app: URL) -> URL { app.deletingLastPathComponent().appendingPathComponent("OnThree.app") }

    /// Renames PhotoBooth.app to OnThree.app. Returns true if it did. Only happens in
    /// an Applications folder, and never on top of another copy.
    static func takeNewName(_ app: URL) -> Bool {
        guard app.lastPathComponent == "PhotoBooth.app",
              app.deletingLastPathComponent().lastPathComponent == "Applications",
              !FileManager.default.fileExists(atPath: named(app).path) else { return false }
        return (try? FileManager.default.moveItem(at: app, to: named(app))) != nil
    }

    static func install(zip: URL, release: Release, over app: URL, keepOldIn oldFolder: URL = previousFolder) throws {
        // A "hash" is a fingerprint of a file. If even one letter of the file is
        // different, the fingerprint is completely different.
        let data = try Data(contentsOf: zip, options: .mappedIfSafe)
        let fingerprint = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard fingerprint == release.sha256 else { throw UpdateProblem.damaged }

        let manager = FileManager.default
        let work = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? manager.removeItem(at: work) }
        try run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path])
        // The download keeps its old name inside, so older versions can still update.
        let new = ["OnThree.app", "PhotoBooth.app"].map { work.appendingPathComponent($0) }
            .first { manager.fileExists(atPath: $0.path) } ?? work.appendingPathComponent("OnThree.app")

        // Read the file directly. macOS remembers what it saw in bundles before.
        guard let info = NSDictionary(contentsOf: new.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == "com.churchlh.photobooth",
              info["CFBundleVersion"] as? String == "\(release.number)" else { throw UpdateProblem.wrongApp }
        do { try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", new.path]) } catch { throw UpdateProblem.damaged }

        // Move the old one aside, then the new one in. If that fails, put it back.
        let old = oldFolder.appendingPathComponent(app.lastPathComponent)
        do {
            try manager.createDirectory(at: oldFolder, withIntermediateDirectories: true)
            if manager.fileExists(atPath: old.path) { try manager.removeItem(at: old) }
            try manager.moveItem(at: app, to: old)
        } catch {
            throw UpdateProblem.notAllowed(error.localizedDescription)
        }
        do {
            try manager.moveItem(at: new, to: app)
        } catch {
            try? manager.moveItem(at: old, to: app)
            throw UpdateProblem.notAllowed(error.localizedDescription)
        }
    }

    private static func run(_ command: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: command)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 { throw UpdateProblem.damaged }
    }
}
