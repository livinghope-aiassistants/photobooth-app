import Foundation

/// Finds the piece of Canon's SDK we need inside whatever you choose, and keeps a
/// copy where the app always looks.
///
/// The copy goes in Application Support, the Mac's usual place for an app's own
/// files. It can't go inside the app itself, because each update replaces the app.
enum CanonInstaller {

    enum Problem: LocalizedError {
        case notFound, damaged(String)

        var errorDescription: String? {
            switch self {
            case .notFound:
                return "EDSDK.framework isn't in there, or part of it is missing. Choose the zip file you got from Canon, "
                    + "the Macintosh disk image, or the EDSDK folder."
            case .damaged(let name):
                return "\(name) couldn't be opened. Try downloading it again."
            }
        }
    }

    static var home: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent("Photo Booth/Canon SDK")
    }

    /// The code file inside a framework. The usual way in is a shortcut at the top.
    /// If that shortcut is missing, go straight to the real file.
    static func program(in framework: URL) -> URL? {
        ["EDSDK", "Versions/Current/EDSDK", "Versions/A/EDSDK"]
            .map { framework.appendingPathComponent($0) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Takes a folder, a zip or a disk image. Canon's download is a zip that holds
    /// another zip that holds a disk image, so this opens one layer at a time.
    static func install(from choice: URL, into destination: URL = home) throws {
        let manager = FileManager.default
        let work = manager.temporaryDirectory.appendingPathComponent("CanonSDK-\(UUID().uuidString)")
        try manager.createDirectory(at: work, withIntermediateDirectories: true)
        var mounted: [URL] = []
        defer {
            for disk in mounted { _ = run("/usr/bin/hdiutil", ["detach", disk.path, "-force"]) }
            try? manager.removeItem(at: work)
        }
        guard let framework = try find(in: choice, work: work, layersLeft: 4, mounted: &mounted) else { throw Problem.notFound }

        // Copy to a new name first, so a failed copy never spoils one that works.
        try manager.createDirectory(at: destination, withIntermediateDirectories: true)
        let fresh = destination.appendingPathComponent("New-\(UUID().uuidString).framework")
        let final = destination.appendingPathComponent("EDSDK.framework")
        do {
            try manager.copyItem(at: framework, to: fresh)
            if manager.fileExists(atPath: final.path) { try manager.removeItem(at: final) }
            try manager.moveItem(at: fresh, to: final)
        } catch {
            try? manager.removeItem(at: fresh)
            throw error
        }
    }

    private static func find(in place: URL, work: URL, layersLeft: Int, mounted: inout [URL]) throws -> URL? {
        guard layersLeft > 0 else { return nil }
        let manager = FileManager.default
        if place.lastPathComponent == "EDSDK.framework", program(in: place) != nil { return place }

        switch place.pathExtension.lowercased() {
        case "zip":
            let folder = work.appendingPathComponent(UUID().uuidString)
            guard run("/usr/bin/ditto", ["-x", "-k", place.path, folder.path]) else { throw Problem.damaged(place.lastPathComponent) }
            return try find(in: folder, work: work, layersLeft: layersLeft - 1, mounted: &mounted)
        case "dmg":
            let disk = work.appendingPathComponent(UUID().uuidString)
            try manager.createDirectory(at: disk, withIntermediateDirectories: true)
            guard run("/usr/bin/hdiutil", ["attach", place.path, "-readonly", "-nobrowse", "-mountpoint", disk.path]) else {
                throw Problem.damaged(place.lastPathComponent)
            }
            mounted.append(disk)
            return try find(in: disk, work: work, layersLeft: layersLeft - 1, mounted: &mounted)
        default:
            break
        }

        // A folder: look for the framework first, then for a layer to open.
        guard let walker = manager.enumerator(at: place, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) else { return nil }
        var layers: [URL] = []
        for case let item as URL in walker {
            if walker.level > 5 { walker.skipDescendants(); continue }
            if item.lastPathComponent == "EDSDK.framework", program(in: item) != nil { return item }
            let name = item.lastPathComponent.lowercased()
            // Only open files that look like Canon's, in case you chose a busy folder.
            if name.hasSuffix(".zip") || name.hasSuffix(".dmg"), name.hasPrefix("edsdk") || name.hasPrefix("macintosh") {
                layers.append(item)
            }
        }
        for layer in layers {
            if let found = try find(in: layer, work: work, layersLeft: layersLeft - 1, mounted: &mounted) { return found }
        }
        return nil
    }

    private static func run(_ command: String, _ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: command)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}
