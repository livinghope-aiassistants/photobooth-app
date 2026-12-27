import Foundation

/// Says which photo this is, so its file can be named after its group.
struct Shot: Equatable, Sendable {
    let group: Int
    /// Counts from 1.
    let photo: Int
    var isRetake = false

    /// Example: Group 007 photo 2
    var name: String { String(format: "Group %03d photo %d", group, photo) }
}

/// Saves photos to the Mac. It never replaces or deletes one.
final class PhotoStore: @unchecked Sendable {
    // "@unchecked Sendable" tells Swift we have made this safe to use from a
    // background queue ourselves. We have: BoothController saves one at a time.

    let folder: URL
    private let prefix: String

    init(folder: URL, prefix: String = "Extra") {
        self.folder = folder
        self.prefix = prefix
    }

    /// When a guest takes a photo again, the first one moves here.
    var retakesFolder: URL {
        folder.deletingLastPathComponent().appendingPathComponent("Retakes")
    }

    func createFolder() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// Saves a photo and returns where it went. A photo that belongs to a group is
    /// named after it. Without a shot or a name, it is named after the time.
    func save(_ data: Data, fileExtension: String, as shot: Shot? = nil, named name: String? = nil,
              date: Date = Date()) throws -> URL {
        try createFolder()

        // Write to a temporary name first and rename it at the end. If the power
        // goes out halfway, there is no half-finished file that looks like a photo.
        let temporary = folder.appendingPathComponent(".\(UUID().uuidString).partial")
        do {
            try data.write(to: temporary)
            // The new photo is safely on the disk now, so the old one can move over.
            if let shot, shot.isRetake { try setAside(shot) }
            let destination: URL
            if let name = shot?.name ?? name {
                destination = PhotoStore.freeURL(in: folder, name: name, fileExtension: fileExtension)
            } else {
                destination = nextFreeURL(fileExtension: fileExtension, date: date)
            }
            // moveItem refuses to replace an existing file, which is what we want.
            try FileManager.default.moveItem(at: temporary, to: destination)
            return destination
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
    }

    /// The number for the next group: one more than the highest number on the disk.
    func nextGroupNumber() -> Int {
        let files = [folder, retakesFolder].flatMap {
            (try? FileManager.default.contentsOfDirectory(atPath: $0.path)) ?? []
        }
        let numbers = files.compactMap { file -> Int? in
            guard file.hasPrefix("Group ") else { return nil }
            return Int(file.dropFirst(6).prefix { $0.isNumber })
        }
        return (numbers.max() ?? 0) + 1
    }

    private func setAside(_ shot: Shot) throws {
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        for file in files where file.deletingPathExtension().lastPathComponent == shot.name {
            try FileManager.default.createDirectory(at: retakesFolder, withIntermediateDirectories: true)
            let destination = PhotoStore.freeURL(in: retakesFolder, name: shot.name, fileExtension: file.pathExtension)
            try FileManager.default.moveItem(at: file, to: destination)
        }
    }

    /// Adds (2), (3) and so on if the name is taken.
    private static func freeURL(in folder: URL, name: String, fileExtension: String) -> URL {
        var url = folder.appendingPathComponent("\(name).\(fileExtension)")
        var number = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(name) (\(number)).\(fileExtension)")
            number += 1
        }
        return url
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

    /// Example: Extra_20261223_143015_0001.JPG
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
