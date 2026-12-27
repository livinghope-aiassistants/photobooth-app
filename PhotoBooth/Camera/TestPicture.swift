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

        // Work in a 960 x 640 space with y pointing down, then let the context
        // scale everything up for the big photo.
        context.saveGState()
        context.translateBy(x: 0, y: h)
        context.scaleBy(x: w / 960, y: -h / 640)
        drawRoom(in: context)
        drawFamily(seconds: seconds, in: context)
        context.restoreGState()

        // Words, so mirroring is obvious: they read backwards on the guest screen.
        drawText("HELLO", size: h * 0.07, center: CGPoint(x: w * 486 / 960, y: h * 36 / 640),
                 color: CGColor(srgbRed: 0.17, green: 0.52, blue: 0.56, alpha: 1), in: context)
        let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        drawText(caption, size: h * 0.045, center: CGPoint(x: w / 2, y: h * 0.95), color: white, in: context)
        drawText("LEFT", size: h * 0.045, center: CGPoint(x: w * 0.08, y: h * 0.06), color: white, in: context)
        drawText("RIGHT", size: h * 0.045, center: CGPoint(x: w * 0.92, y: h * 0.06), color: white, in: context)

        return context.makeImage()
    }

    // MARK: - The pretend family

    /// A striped wall with a string of lights.
    private static func drawRoom(in context: CGContext) {
        fill(context, 0x1C6470)
        context.fill(CGRect(x: 0, y: 0, width: 960, height: 640))
        for stripe in 0..<9 {
            context.setFillColor(red: 1, green: 1, blue: 1, alpha: stripe % 2 == 0 ? 0.06 : 0.02)
            context.fill(CGRect(x: stripe * 110, y: 0, width: 56, height: 640))
        }
        context.setStrokeColor(red: 0, green: 0, blue: 0, alpha: 0.33)
        context.setLineWidth(3)
        context.move(to: CGPoint(x: 0, y: 40))
        context.addQuadCurve(to: CGPoint(x: 960, y: 40), control: CGPoint(x: 480, y: 150))
        context.strokePath()
        fill(context, 0xFFE3A1)
        for light in 1..<14 {
            let along = CGFloat(light) / 14
            circle(context, x: along * 960, y: 49 + 220 * along * (1 - along), radius: 9)
        }
    }

    /// They change pose every 4 seconds and never quite stop moving, so a frozen
    /// picture is obvious.
    private static func drawFamily(seconds: Double, in context: CGContext) {
        func sway(_ speed: Double, _ amount: Double, _ offset: Double = 0) -> CGFloat {
            CGFloat(sin(seconds * speed + offset) * amount)
        }
        let pose = Int(seconds / 4) % 4
        let armsUp = pose == 1 || pose == 3
        let silly = pose >= 2
        let wave = sway(4, 0.2)

        drawPerson(x: 320, y: 300 + sway(1.3, 4), scale: 1, skin: 0x8D5A3B, hair: 0x2A1C17, shirt: 0x2B848E,
                   tilt: (silly ? -0.16 : -0.04) + sway(0.9, 0.03),
                   arms: armsUp ? [(-1, wave)] : [], isLaughing: silly, in: context)
        drawPerson(x: 650, y: 310 + sway(1.1, 4, 2), scale: 0.98, skin: 0xF0C3A0, hair: 0x7A3D1F, shirt: 0xF2EAD8,
                   tilt: (silly ? 0.17 : 0.05) + sway(0.8, 0.03),
                   arms: silly && !armsUp ? [] : [(1, wave)], isLaughing: armsUp, in: context)
        drawPerson(x: 486, y: (armsUp ? 396 : 420) + sway(1.7, 5, 1), scale: 0.74, skin: 0xC98C62,
                   hair: 0x1F1A18, shirt: 0xF0B340, tilt: sway(1.2, 0.05),
                   arms: armsUp ? [(1, wave), (-1, -wave)] : [], isLaughing: silly || armsUp, in: context)

        // The sign they hold. Its word is drawn later, with the other words.
        fill(context, 0xFFFAF0)
        context.fill(CGRect(x: 361, y: 562, width: 250, height: 84))
    }

    private static func drawPerson(x: CGFloat, y: CGFloat, scale: CGFloat, skin: Int, hair: Int, shirt: Int,
                                   tilt: CGFloat, arms: [(side: CGFloat, angle: CGFloat)], isLaughing: Bool,
                                   in context: CGContext) {
        context.saveGState()
        context.translateBy(x: x, y: y)
        context.scaleBy(x: scale, y: scale)
        context.rotate(by: tilt)
        context.setLineCap(.round)

        for arm in arms {
            context.saveGState()
            context.scaleBy(x: arm.side, y: 1)
            context.translateBy(x: 80, y: 150)
            context.rotate(by: arm.angle)
            stroke(context, shirt, width: 42)
            context.move(to: .zero)
            context.addLine(to: CGPoint(x: 52, y: -92))
            context.strokePath()
            fill(context, skin)
            circle(context, x: 66, y: -122, radius: 24)
            context.restoreGState()
        }

        // Shirt, neck, hair, face, then the front of the hair
        fill(context, shirt)
        context.move(to: CGPoint(x: -105, y: 400))
        context.addCurve(to: CGPoint(x: 0, y: 98), control1: CGPoint(x: -112, y: 130), control2: CGPoint(x: -70, y: 100))
        context.addCurve(to: CGPoint(x: 105, y: 400), control1: CGPoint(x: 70, y: 100), control2: CGPoint(x: 112, y: 130))
        context.fillPath()
        fill(context, skin)
        context.fill(CGRect(x: -21, y: 60, width: 42, height: 52))
        fill(context, hair)
        context.fillEllipse(in: CGRect(x: -78, y: -92, width: 156, height: 172))
        fill(context, skin)
        context.fillEllipse(in: CGRect(x: -62, y: -60, width: 124, height: 144))
        fill(context, hair)
        context.saveGState()
        context.clip(to: CGRect(x: -64, y: -76, width: 128, height: 30))
        context.fillEllipse(in: CGRect(x: -64, y: -76, width: 128, height: 60))
        context.restoreGState()

        fill(context, 0x23211F)
        circle(context, x: -23, y: 8, radius: 6.5)
        circle(context, x: 23, y: 8, radius: 6.5)
        if isLaughing {
            context.fillEllipse(in: CGRect(x: -17, y: 26, width: 34, height: 32))
            fill(context, 0xEF7F86)
            context.fillEllipse(in: CGRect(x: -11, y: 44, width: 22, height: 14))
        } else {
            stroke(context, 0x23211F, width: 5)
            context.addArc(center: CGPoint(x: 0, y: 24), radius: 25,
                           startAngle: 0.35, endAngle: .pi - 0.35, clockwise: false)
            context.strokePath()
        }
        context.restoreGState()
    }

    private static func circle(_ context: CGContext, x: CGFloat, y: CGFloat, radius: CGFloat) {
        context.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
    }

    /// Colors are written the way websites write them: 0x2B848E is #2B848E.
    private static func parts(_ color: Int) -> (red: CGFloat, green: CGFloat, blue: CGFloat) {
        (CGFloat((color >> 16) & 0xFF) / 255, CGFloat((color >> 8) & 0xFF) / 255, CGFloat(color & 0xFF) / 255)
    }

    private static func fill(_ context: CGContext, _ color: Int) {
        let part = parts(color)
        context.setFillColor(red: part.red, green: part.green, blue: part.blue, alpha: 1)
    }

    private static func stroke(_ context: CGContext, _ color: Int, width: CGFloat) {
        let part = parts(color)
        context.setStrokeColor(red: part.red, green: part.green, blue: part.blue, alpha: 1)
        context.setLineWidth(width)
    }

    private static func drawText(_ text: String, size: CGFloat, center: CGPoint, color: CGColor, in context: CGContext) {
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
        ]
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: text, attributes: attributes) as CFAttributedString)
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        context.textPosition = CGPoint(x: center.x - width / 2, y: center.y - size * 0.35)
        CTLineDraw(line, context)
    }
}
