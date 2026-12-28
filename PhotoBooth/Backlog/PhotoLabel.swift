import Foundation
import ImageIO

/// Writes a group's answer inside a photo file, in its "metadata".
///
/// Metadata is information that travels inside a file but isn't part of the picture,
/// such as the date and the camera's name. Photos, Lightroom, Bridge and Spotlight can
/// all search the Keywords, so the answer stays with the photo wherever it goes.
enum PhotoLabel {
    static let yes = "OK to post"
    static let no = "Do not post"

    private static let kinds = ["public.jpeg", "public.png", "public.heic", "public.tiff"]

    static func keyword(for answer: SharingAnswer) -> String? {
        switch answer {
        case .yes: return yes
        case .no: return no
        case .notAsked: return nil
        }
    }

    /// The picture itself is copied exactly as it is, so it loses no quality.
    static func write(_ answer: SharingAnswer, to file: URL) throws {
        // A RAW file, or something that isn't a picture, has no safe place for a label.
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let kind = CGImageSourceGetType(source), kinds.contains(kind as String) else { return }
        let before = keywords(of: source)
        let others = before.filter { $0 != yes && $0 != no }
        let after = others + [keyword(for: answer)].compactMap { $0 }
        if before == after { return }

        // Only what is listed here changes. Everything the camera wrote stays.
        let changes = CGImageMetadataCreateMutable()
        // Merging in "null" is how you remove something.
        let isSet = after.isEmpty
            ? CGImageMetadataSetValueWithPath(changes, nil, "dc:subject" as CFString, kCFNull)
            : CGImageMetadataSetValueWithPath(changes, nil, "dc:subject" as CFString, after as CFArray)
        guard isSet else {
            throw CocoaError(.fileWriteUnknown)
        }

        // Make a new copy beside the old one, check it, and only then swap them.
        let copy = file.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).partial")
        defer { try? FileManager.default.removeItem(at: copy) }
        guard let destination = CGImageDestinationCreateWithURL(copy as CFURL, kind, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let options = [kCGImageDestinationMetadata: changes, kCGImageDestinationMergeMetadata: true] as [CFString: Any]
        var problem: Unmanaged<CFError>?
        guard CGImageDestinationCopyImageSource(destination, source, options as CFDictionary, &problem) else {
            if let problem { throw problem.takeRetainedValue() as Error }
            throw CocoaError(.fileWriteUnknown)
        }
        guard let check = CGImageSourceCreateWithURL(copy as CFURL, nil), CGImageSourceGetStatus(check) == .statusComplete,
              size(of: check) == size(of: source), keywords(of: check) == after else { throw CocoaError(.fileWriteUnknown) }

        // The file's date is when the photo was taken, so keep it.
        let dates = try FileManager.default.attributesOfItem(atPath: file.path)
            .filter { $0.key == .modificationDate || $0.key == .creationDate }
        _ = try FileManager.default.replaceItemAt(file, withItemAt: copy)
        try FileManager.default.setAttributes(dates, ofItemAtPath: file.path)
    }

    static func keywords(in file: URL) -> [String] {
        CGImageSourceCreateWithURL(file as CFURL, nil).map(keywords(of:)) ?? []
    }

    private static func keywords(of source: CGImageSource) -> [String] {
        guard let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil),
              let tag = CGImageMetadataCopyTagWithPath(metadata, nil, "dc:subject" as CFString),
              let items = CGImageMetadataTagCopyValue(tag) as? [Any] else { return [] }
        return items.compactMap { item in
            if let text = item as? String { return text }
            let value = item as CFTypeRef
            guard CFGetTypeID(value) == CGImageMetadataTagGetTypeID() else { return nil }
            return CGImageMetadataTagCopyValue(value as! CGImageMetadataTag) as? String
        }
    }

    private static func size(of source: CGImageSource) -> [Int] {
        let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        return [kCGImagePropertyPixelWidth, kCGImagePropertyPixelHeight].map { facts[$0] as? Int ?? 0 }
    }
}
