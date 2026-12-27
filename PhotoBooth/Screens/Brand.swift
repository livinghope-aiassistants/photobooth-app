import AppKit
import CoreText

/// Living Hope's colors and fonts, in one place.
///
/// Designers call these "tokens". Everything on the guest screen and the plain
/// print uses these names, so changing a color here changes it everywhere.
enum Brand {
    static let teal = color(0x2B848E)
    static let grey = color(0x3C3E3E)
    static let ivory = color(0xFBF5E5)
    /// Behind the camera's picture, where any color would distract.
    static let dark = color(0x141415)
    /// The panel on the right of your screen, one step lighter.
    static let panel = color(0x19191B)
    static let hairline = NSColor(white: 1, alpha: 0.08)

    /// Montserrat for big words, DM Sans for everything else.
    enum Face: String, CaseIterable {
        case display = "Montserrat-Bold"
        case text = "DMSans-Medium"
    }

    static func font(_ face: Face, _ size: CGFloat) -> NSFont {
        _ = areFontsReady
        return NSFont(name: face.rawValue, size: max(size, 8))
            ?? .systemFont(ofSize: max(size, 8), weight: face == .display ? .bold : .medium)
    }

    /// The fonts travel inside the app, so they work on a Mac that doesn't have them.
    /// Swift runs this once, the first time something asks.
    static let areFontsReady: Bool = Face.allCases.allSatisfy { face in
        guard let file = Bundle.main.url(forResource: face.rawValue, withExtension: "ttf")
            ?? Bundle.main.url(forResource: face.rawValue, withExtension: "ttf", subdirectory: "Fonts") else { return false }
        return CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil)
            || NSFont(name: face.rawValue, size: 12) != nil
    }

    private static func color(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
