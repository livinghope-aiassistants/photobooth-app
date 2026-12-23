import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Draws the pretend camera's pictures.
enum TestPicture {

    /// A small picture for live view.
    static func makeFrame(seconds: Double) -> CGImage? {
        draw(width: 960, height: 640, seconds: seconds, caption: "SIMULATED LIVE VIEW")
    }

    /// A large JPEG, 6000 x 4000 pixels. That is 24 megapixels, close to the size
    /// of a photo from an EOS R6 Mark II, so saving is tested at a realistic size.
    static func makePhoto() -> Data? {
        let now = ProcessInfo.processInfo.systemUptime
        guard let image = draw(width: 6000, height: 4000, seconds: now, caption: "SIMULATED PHOTO") else {
            return nil
        }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        let options = [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary
        CGImageDestinationAddImage(destination, image, options)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    private static func draw(width: Int, height: Int, seconds: Double, caption: String) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }

        let w = CGFloat(width)
        let h = CGFloat(height)

        // Background
        context.setFillColor(red: 0.10, green: 0.16, blue: 0.19, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))

        // Grid. If the picture were ever stretched, these squares would look
        // like rectangles.
        context.setStrokeColor(red: 0.26, green: 0.38, blue: 0.42, alpha: 1)
        context.setLineWidth(w / 640)
        let step = w / 12
        for column in 1..<12 {
            let x = CGFloat(column) * step
            context.move(to: CGPoint(x: x, y: 0))
            context.addLine(to: CGPoint(x: x, y: h))
        }
        for row in 1..<8 {
            let y = CGFloat(row) * step
            context.move(to: CGPoint(x: 0, y: y))
            context.addLine(to: CGPoint(x: w, y: y))
        }
        context.strokePath()

        // A circle that swings from side to side, so a frozen picture is obvious.
        let radius = h * 0.12
        let swing = CGFloat(sin(seconds * 1.6))
        let center = CGPoint(x: w / 2 + swing * w * 0.32, y: h * 0.5)
        context.setFillColor(red: 0.17, green: 0.52, blue: 0.56, alpha: 1)
        context.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius,
                                       width: radius * 2, height: radius * 2))

        // Words, so mirroring is obvious: they read backwards on the guest screen.
        drawText(caption, size: h * 0.075, center: CGPoint(x: w / 2, y: h * 0.80), in: context)
        drawText("LEFT", size: h * 0.055, center: CGPoint(x: w * 0.10, y: h * 0.18), in: context)
        drawText("RIGHT", size: h * 0.055, center: CGPoint(x: w * 0.90, y: h * 0.18), in: context)

        return context.makeImage()
    }

    private static func drawText(_ text: String, size: CGFloat, center: CGPoint, in context: CGContext) {
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
        let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): white
        ]
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: text, attributes: attributes) as CFAttributedString)
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        context.textPosition = CGPoint(x: center.x - width / 2, y: center.y - size * 0.35)
        CTLineDraw(line, context)
    }
}
