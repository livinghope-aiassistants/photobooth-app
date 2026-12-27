import Foundation

/// The borders you have added, kept in one folder so any event can use them.
///
/// It is an ordinary folder: Pictures/Photo Booth/Borders. A PNG you drop in there
/// with Finder shows up in the app too.
final class BorderLibrary {

    let folder: URL

    init(folder: URL) {
        self.folder = folder
    }

    func all() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return files.filter { $0.pathExtension.lowercased() == "png" }
            .sorted { BorderLibrary.name(of: $0).lowercased() < BorderLibrary.name(of: $1).lowercased() }
    }

    static func name(of file: URL) -> String { file.deletingPathExtension().lastPathComponent }

    /// Saves a border. If the name is taken, it adds a number and keeps both.
    @discardableResult
    func add(_ png: Data, name: String) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let base = BorderLibrary.safeName(name)
        var file = folder.appendingPathComponent("\(base).png")
        var number = 2
        while FileManager.default.fileExists(atPath: file.path) {
            file = folder.appendingPathComponent("\(base) \(number).png")
            number += 1
        }
        try png.write(to: file, options: .atomic)
        return file
    }

    /// The library border that a session's own copy came from, if it is still here.
    func match(for sessionCopy: URL) -> URL? {
        guard FileManager.default.fileExists(atPath: sessionCopy.path) else { return nil }
        return all().first { FileManager.default.contentsEqual(atPath: $0.path, andPath: sessionCopy.path) }
    }

    static func safeName(_ name: String) -> String {
        let banned = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters).union(.newlines)
        let cleaned = name.components(separatedBy: banned).joined(separator: "-")
        let trimmed = String(cleaned.prefix(60))
            .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".")))
        return trimmed.isEmpty ? "New border" : trimmed
    }
}
