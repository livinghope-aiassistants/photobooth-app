import CoreGraphics
import Foundation
import ImageIO

/// Makes a smaller copy of a photo for the screens.
///
/// A 24-megapixel photo takes roughly 100 MB of memory once it is opened up for
/// display. The screens don't need that much detail, so we only ever open a small copy.
/// The saved file is never touched.
enum PhotoPreview {

    static func make(from data: Data, maxPixels: Int) -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { make(from: $0, maxPixels: maxPixels) }
    }

    static func make(from file: URL, maxPixels: Int) -> CGImage? {
        CGImageSourceCreateWithURL(file as CFURL, nil).flatMap { make(from: $0, maxPixels: maxPixels) }
    }

    private static func make(from source: CGImageSource, maxPixels: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
            // Turns the picture upright if the camera was held sideways.
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    static func pixelSize(of data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int,
              let height = info[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        return (width, height)
    }
}
