import Foundation

/// Saves photos to the Mac without ever replacing an existing one.
final class PhotoStore: @unchecked Sendable {
    // "@unchecked Sendable" tells Swift we have made this safe to use from a
    // background queue ourselves. We have: BoothController saves one at a time.

    let folder: URL
    private let prefix: String

    init(folder: URL, prefix: String) {
        self.folder = folder
        self.prefix = prefix
    }

    /// Test pictures go in their own folder, away from real photographs.
    static func defaultFolder(simulated: Bool) -> URL {
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures")
        return pictures
            .appendingPathComponent("PhotoBooth")
            .appendingPathComponent("Phase1")
            .appendingPathComponent(simulated ? "Simulated" : "Originals")
    }

    func createFolder() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// Saves the photo and returns where it went.
    func save(_ data: Data, fileExtension: String, date: Date = Date()) throws -> URL {
        try createFolder()

        // Write to a temporary name first and rename it at the end. If the power
        // goes out halfway, there is no half-finished file that looks like a photo.
        let temporary = folder.appendingPathComponent(".\(UUID().uuidString).partial")
        do {
            try data.write(to: temporary)
            let destination = nextFreeURL(fileExtension: fileExtension, date: date)
            // moveItem refuses to replace an existing file, which is what we want.
            try FileManager.default.moveItem(at: temporary, to: destination)
            return destination
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
    }

    private func nextFreeURL(fileExtension: String, date: Date) -> URL {
        var number = 1
        while true {
            let name = PhotoStore.fileName(prefix: prefix, date: date, number: number,
                                           fileExtension: fileExtension)
            let url = folder.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: url.path) { return url }
            number += 1
        }
    }

    /// Example: TEST_20261223_143015_0001.JPG
    static func fileName(prefix: String, date: Date, number: Int, fileExtension: String,
                         timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        // This locale keeps the format the same whatever region the Mac is set to.
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let count = String(format: "%04d", number)
        return "\(prefix)_\(formatter.string(from: date))_\(count).\(fileExtension)"
    }
}
