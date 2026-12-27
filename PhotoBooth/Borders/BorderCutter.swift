import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Turns any picture into a finished border by cutting out the photo windows.
///
/// AI models are good at art and poor at measuring. So the app never trusts a
/// picture to have its holes in the right place. It cuts them itself, to the dot.
enum BorderCutter {

    /// Fits the picture to the page, then makes every photo window see-through.
    static func cut(_ picture: CGImage, spots: PhotoSpots) throws -> Data {
        let page = spots.page
        // Enlarging more than twice would print blurry.
        let scale = max(CGFloat(page.width) / CGFloat(picture.width), CGFloat(page.height) / CGFloat(picture.height))
        guard scale <= 2 else { throw BorderProblem.tooSmall(width: picture.width, height: picture.height) }

        guard let context = makeContext(page) else { throw BorderProblem.unreadable }
        let whole = CGRect(x: 0, y: 0, width: page.width, height: page.height)
        // White underneath, in case the picture has see-through spots of its own.
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(whole)
        let size = CGSize(width: CGFloat(picture.width) * scale, height: CGFloat(picture.height) * scale)
        context.draw(picture, in: CGRect(x: (whole.width - size.width) / 2, y: (whole.height - size.height) / 2,
                                         width: size.width, height: size.height))
        for window in spots.windows { context.clear(flip(window, page)) }
        return try png(context.makeImage())
    }

    /// The layout guide: gray where the art goes and white where the photos go.
    static func guidePicture(for spots: PhotoSpots) throws -> Data {
        let page = spots.page
        guard let context = makeContext(page) else { throw BorderProblem.unreadable }
        context.setFillColor(CGColor(srgbRed: 0.54, green: 0.58, blue: 0.59, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: page.width, height: page.height))
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        for window in spots.windows { context.fill(flip(window, page)) }
        return try png(context.makeImage())
    }

    static func picture(from data: Data) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let picture = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw BorderProblem.unreadable }
        return picture
    }

    private static func makeContext(_ page: PageShape) -> CGContext? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let context = CGContext(data: nil, width: page.width, height: page.height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.interpolationQuality = .high
        return context
    }

    /// Our windows are measured from the top. Core Graphics measures from the bottom.
    private static func flip(_ window: CGRect, _ page: PageShape) -> CGRect {
        CGRect(x: window.minX, y: CGFloat(page.height) - window.maxY, width: window.width, height: window.height)
    }

    private static func png(_ image: CGImage?) throws -> Data {
        let data = NSMutableData()
        guard let image, let file = CGImageDestinationCreateWithData(
            data as CFMutableData, UTType.png.identifier as CFString, 1, nil) else { throw BorderProblem.unreadable }
        CGImageDestinationAddImage(file, image, nil)
        guard CGImageDestinationFinalize(file) else { throw BorderProblem.unreadable }
        return data as Data
    }
}
