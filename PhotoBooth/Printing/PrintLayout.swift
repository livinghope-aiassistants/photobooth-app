import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// One page design: its shape, where the photos go, and the border on top.
///
/// Swift calls this a final class instead of a struct so that the guides it works
/// out are remembered and shared, not copied.
final class PrintLayout: @unchecked Sendable {
    // Everything here is set once and never changed, so any thread may read it.

    let page: PageShape
    let windows: [CGRect]
    /// Nil for the plain layouts that come with the app.
    let border: CGImage?
    /// One guide for each window. See PrintMath.guide.
    let guides: [CGImage]

    /// Guides are drawn at this size, the same 3:2 shape as the camera's photos.
    private static let guideWidth = 960
    private static let guideHeight = 640

    private init(page: PageShape, windows: [CGRect], border: CGImage?, alpha: [UInt8]?) {
        self.page = page
        self.windows = windows
        self.border = border
        guides = windows.compactMap { window in
            let dots = PrintMath.guide(width: PrintLayout.guideWidth, height: PrintLayout.guideHeight,
                                       window: window, alpha: alpha, pageWidth: page.width, pageHeight: page.height)
            return PrintLayout.image(fromDots: dots, width: PrintLayout.guideWidth, height: PrintLayout.guideHeight)
        }
    }

    private convenience init(_ spots: PhotoSpots) {
        self.init(page: spots.page, windows: spots.windows, border: nil, alpha: nil)
    }

    // MARK: - Making a layout

    /// A plain layout for 1, 3 or 4 photos, used when there is no border design.
    static func plain(photos: Int) -> PrintLayout {
        switch photos {
        case 1:
            return PrintLayout(.sidewaysOne)
        case 4:
            return PrintLayout(.sidewaysFour)
        default:
            return PrintLayout(.stripOfThree)
        }
    }

    /// Reads a border design and works out where the photos go.
    static func border(from data: Data) throws -> PrintLayout {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let picture = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw BorderProblem.unreadable }
        guard let page = PageShape.matching(width: picture.width, height: picture.height) else {
            throw BorderProblem.wrongShape(width: picture.width, height: picture.height)
        }
        // Half size is 150 dots per inch, the least that still prints cleanly.
        guard picture.width * 2 >= page.width else {
            throw BorderProblem.tooSmall(width: picture.width, height: picture.height)
        }

        // Redraw it at exactly the page size, so one dot in the design is one dot on
        // the page. Then the fourth byte of each dot is its alpha.
        guard let context = makeContext(width: page.width, height: page.height, isSolid: false) else {
            throw BorderProblem.unreadable
        }
        context.draw(picture, in: CGRect(x: 0, y: 0, width: page.width, height: page.height))
        guard let border = context.makeImage(), let memory = context.data else { throw BorderProblem.unreadable }
        let bytes = memory.assumingMemoryBound(to: UInt8.self)
        var alpha = [UInt8](repeating: 0, count: page.width * page.height)
        for y in 0..<page.height {
            for x in 0..<page.width { alpha[y * page.width + x] = bytes[y * context.bytesPerRow + x * 4 + 3] }
        }

        let windows = PrintMath.windows(alpha: alpha, width: page.width, height: page.height)
        if windows.isEmpty { throw BorderProblem.noWindows }
        if windows.count > PrintMath.maxPhotos { throw BorderProblem.tooManyWindows(windows.count) }
        return PrintLayout(page: page, windows: windows, border: border, alpha: alpha)
    }

    // MARK: - Drawing the page

    /// Puts the photos on the page, then the border on top.
    func compose(photos: [CGImage?], title: String, day: String) -> CGImage? {
        guard let context = PrintLayout.makeContext(width: page.width, height: page.height, isSolid: true) else { return nil }
        let whole = CGRect(x: 0, y: 0, width: page.width, height: page.height)
        let isPlain = border == nil
        context.setFillColor(isPlain ? Brand.ivory.cgColor : CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(whole)

        for (window, photo) in zip(windows, photos) {
            guard let photo else { continue }
            // Reach 2 dots under the border, so no sliver of paper shows between them.
            let place = isPlain ? window : window.insetBy(dx: -2, dy: -2).intersection(whole)
            let part = PrintMath.visiblePart(ofPhoto: CGSize(width: photo.width, height: photo.height), in: place.size)
            let scale = place.width / part.width
            // Core Graphics measures up from the bottom, so turn the numbers over.
            let flipped = CGRect(x: place.minX, y: whole.height - place.maxY, width: place.width, height: place.height)
            context.saveGState()
            context.clip(to: flipped)
            context.draw(photo, in: CGRect(x: flipped.minX - part.minX * scale, y: flipped.minY - part.minY * scale,
                                           width: CGFloat(photo.width) * scale, height: CGFloat(photo.height) * scale))
            context.restoreGState()
        }

        if let border {
            context.draw(border, in: whole)
        } else {
            drawFooter(title: title, day: day, in: context)
        }
        return context.makeImage()
    }

    /// The page with see-through photo spots, for the guest screen.
    func emptyPage(title: String, day: String) -> CGImage? {
        if let border { return border }
        guard let context = PrintLayout.makeContext(width: page.width, height: page.height, isSolid: false) else { return nil }
        context.setFillColor(Brand.ivory.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: page.width, height: page.height))
        drawFooter(title: title, day: day, in: context)
        for window in windows {
            context.clear(CGRect(x: window.minX, y: CGFloat(page.height) - window.maxY, width: window.width, height: window.height))
        }
        return context.makeImage()
    }

    /// One photo on its own, filling a whole 4 x 6.
    static func fullPage(_ photo: CGImage) -> CGImage? {
        let page: PageShape = photo.width >= photo.height ? .sideways : .upright
        guard let context = makeContext(width: page.width, height: page.height, isSolid: true) else { return nil }
        let size = CGSize(width: page.width, height: page.height)
        let part = PrintMath.visiblePart(ofPhoto: CGSize(width: photo.width, height: photo.height), in: size)
        let scale = size.width / part.width
        context.draw(photo, in: CGRect(x: -part.minX * scale, y: -part.minY * scale,
                                       width: CGFloat(photo.width) * scale, height: CGFloat(photo.height) * scale))
        return context.makeImage()
    }

    static func isStrip(_ page: CGImage) -> Bool { page.width * 2 < page.height }

    /// What goes on the 4 x 6 paper. Strips print two at a time.
    static func sheet(for page: CGImage) -> CGImage? {
        guard isStrip(page) else { return page }
        guard let context = makeContext(width: page.width * 2, height: page.height, isSolid: true) else { return nil }
        for x in [0, page.width] {
            context.draw(page, in: CGRect(x: x, y: 0, width: page.width, height: page.height))
        }
        return context.makeImage()
    }

    static func jpeg(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let file = CGImageDestinationCreateWithData(
            data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(file, image, [
            kCGImageDestinationLossyCompressionQuality: 0.95,
            // Tells other programs the real size: 4 x 6 inches, not 25 x 17.
            kCGImagePropertyDPIWidth: 300,
            kCGImagePropertyDPIHeight: 300
        ] as CFDictionary)
        return CGImageDestinationFinalize(file) ? data as Data : nil
    }

    /// The event's name and date, in the space under the photos.
    private func drawFooter(title: String, day: String, in context: CGContext) {
        let bottomOfPhotos = windows.map(\.maxY).max() ?? 0
        let room = CGFloat(page.height) - bottomOfPhotos
        let width = CGFloat(page.width) * 0.88
        let isStrip = page == .strip
        drawLine(title, size: room * (isStrip ? 0.24 : 0.42), maxWidth: width, middle: room * 0.60,
                 face: .display, color: Brand.teal.cgColor, in: context)
        drawLine(day, size: room * (isStrip ? 0.12 : 0.20), maxWidth: width, middle: room * 0.24,
                 face: .text, color: Brand.grey.cgColor, in: context)
    }

    private func drawLine(_ text: String, size: CGFloat, maxWidth: CGFloat, middle: CGFloat,
                          face: Brand.Face, color: CGColor, in context: CGContext) {
        func line(_ size: CGFloat) -> (CTLine, CGFloat) {
            let font = Brand.font(face, size) as CTFont
            let attributes: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
            ]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes) as CFAttributedString)
            return (line, CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)))
        }
        var final = size
        var (words, width) = line(final)
        // Shrink a long name until it fits.
        if width > maxWidth {
            final = size * maxWidth / width
            (words, width) = line(final)
        }
        context.textPosition = CGPoint(x: (CGFloat(page.width) - width) / 2, y: middle - final * 0.35)
        CTLineDraw(words, context)
    }

    private static func makeContext(width: Int, height: Int, isSolid: Bool) -> CGContext? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let info: CGImageAlphaInfo = isSolid ? .noneSkipLast : .premultipliedLast
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: space, bitmapInfo: info.rawValue)
        context?.interpolationQuality = .high
        return context
    }

    private static func image(fromDots dots: [UInt8], width: Int, height: Int) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(dots) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
