import Foundation

/// One event, such as "Spring Banquet", with its own folder on the Mac.
///
/// The folder is the record. There is no hidden database, so you can copy, back
/// up or rename photos in Finder and nothing breaks.
struct BoothSession: Equatable {
    /// Example: Pictures/Photo Booth/2026-12-26 Spring Banquet
    let folder: URL
    /// Example: 2026-12-26
    let day: String
    /// Example: Spring Banquet
    let name: String

    var folderName: String { folder.lastPathComponent }
    var photosFolder: URL { folder.appendingPathComponent("Single photos") }
    /// The finished pages, ready to print again.
    var layoutsFolder: URL { folder.appendingPathComponent("Layouts") }
    /// This session's own copy of its border design.
    var borderFile: URL { folder.appendingPathComponent("Border.png") }

    /// Reads the day and name back out of a folder. Returns nil for other folders.
    init?(folder: URL) {
        let text = folder.lastPathComponent
        guard text.range(of: #"^\d{4}-\d{2}-\d{2} ."#, options: .regularExpression) != nil else { return nil }
        self.folder = folder
        day = String(text.prefix(10))
        name = String(text.dropFirst(11))
    }
}

/// Makes, lists and reopens sessions.
@MainActor
final class SessionLibrary {

    static let testName = "Test photos"

    let root: URL
    private let settings: UserDefaults
    private var folderKey: String { "lastSession.\(root.lastPathComponent)" }
    private var timeKey: String { "lastSessionTime.\(root.lastPathComponent)" }

    init(root: URL, settings: UserDefaults = .standard) {
        self.root = root
        self.settings = settings
    }

    /// Pictures from the pretend camera go in their own place, away from real photographs.
    static func defaultRoot(simulated: Bool) -> URL {
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures")
        return pictures.appendingPathComponent(simulated ? "Photo Booth Simulated" : "Photo Booth")
    }

    /// Every session, newest first. The date comes first in the name, so sorting
    /// by name also sorts by night.
    func all() -> [BoothSession] {
        let folders = (try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
        return folders
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .compactMap { BoothSession(folder: $0) }
            .sorted { $0.folderName > $1.folderName }
    }

    /// Makes a new session folder. If the name is taken today, it adds a number
    /// instead of mixing two events together.
    func create(name: String, date: Date = Date()) throws -> BoothSession {
        let base = "\(SessionLibrary.day(of: date)) \(SessionLibrary.safeName(name))"
        var folderName = base
        var number = 2
        while FileManager.default.fileExists(atPath: root.appendingPathComponent(folderName).path) {
            folderName = "\(base) \(number)"
            number += 1
        }
        return try open(folderNamed: folderName)
    }

    /// Opens a session, making its folder if needed.
    func open(folderNamed folderName: String) throws -> BoothSession {
        guard let session = BoothSession(folder: root.appendingPathComponent(folderName)) else {
            throw CocoaError(.fileNoSuchFile)
        }
        try FileManager.default.createDirectory(at: session.photosFolder, withIntermediateDirectories: true)
        markInUse(session)
        return session
    }

    /// Picks the session to show when the app opens. If the app was closed or the
    /// Mac restarted partway through an event, this carries on where it left off,
    /// even after midnight. Otherwise it opens "Test photos".
    func openLastOrTest(now: Date = Date()) throws -> BoothSession {
        if let folderName = settings.string(forKey: folderKey),
           let time = settings.object(forKey: timeKey) as? Date,
           now.timeIntervalSince(time) < 12 * 60 * 60,
           FileManager.default.fileExists(atPath: root.appendingPathComponent(folderName).path) {
            return try open(folderNamed: folderName)
        }
        return try open(folderNamed: "\(SessionLibrary.day(of: now)) \(SessionLibrary.testName)")
    }

    func markInUse(_ session: BoothSession, now: Date = Date()) {
        settings.set(session.folderName, forKey: folderKey)
        settings.set(now, forKey: timeKey)
    }

    /// Removes characters that folder names can't hold, on a Mac or on Windows.
    static func safeName(_ name: String) -> String {
        let banned = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        let cleaned = name.components(separatedBy: banned).joined(separator: "-")
        let trimmed = String(cleaned.prefix(60))
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        return trimmed.isEmpty ? "Untitled" : trimmed
    }

    static func day(of date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}
