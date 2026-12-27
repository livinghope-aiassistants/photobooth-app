import Foundation

/// The three sizes a finished print can be. All are 300 dots per inch, which is
/// sharp enough that you can't see the dots.
enum PageShape: CaseIterable, Equatable {
    /// 2 x 6 inches. Two of them print side by side on one 4 x 6 sheet.
    case strip
    /// 4 x 6 inches, upright
    case upright
    /// 6 x 4 inches, sideways
    case sideways

    var width: Int { self == .strip ? 600 : self == .upright ? 1200 : 1800 }
    var height: Int { self == .sideways ? 1200 : 1800 }

    /// Finds the page with the same shape as a design, allowing 1% for rounding.
    static func matching(width: Int, height: Int) -> PageShape? {
        guard width > 0, height > 0 else { return nil }
        let shape = Double(width) / Double(height)
        return allCases.first { abs(shape / (Double($0.width) / Double($0.height)) - 1) < 0.01 }
    }
}

/// Why a border design can't be used, in words that say how to fix it.
enum BorderProblem: LocalizedError, Equatable {
    case unreadable
    case wrongShape(width: Int, height: Int)
    case tooSmall(width: Int, height: Int)
    case noWindows
    case tooManyWindows(Int)

    var errorDescription: String? {
        switch self {
        case .unreadable:
            return "This file can't be read as a picture. Export the design as a PNG."
        case .wrongShape(let width, let height):
            return "This design is \(width) x \(height) pixels, which doesn't match a print. Use 1800 x 1200 "
                + "(sideways 4 x 6), 1200 x 1800 (upright 4 x 6) or 600 x 1800 (photo strip)."
        case .tooSmall(let width, let height):
            return "This design is only \(width) x \(height) pixels, so it would print blurry. Use 1800 x 1200, "
                + "1200 x 1800 or 600 x 1800."
        case .noWindows:
            return "This design has no see-through areas for the photos. Delete the areas where the photos go, "
                + "then export it as a PNG with a transparent background."
        case .tooManyWindows(let count):
            return "This design has \(count) see-through areas. The booth can fill up to \(PrintMath.maxPhotos)."
        }
    }
}

/// The arithmetic behind borders and pages. It draws nothing, so tests can check
/// it with small made-up pictures.
///
/// "Alpha" is how solid each dot of a PNG is: 0 is see-through and 255 is solid.
enum PrintMath {

    static let maxPhotos = 8

    /// Finds the see-through areas of a design, in reading order: top to bottom,
    /// then left to right. Each becomes the place for one photo.
    ///
    /// It works like the paint bucket in a drawing app. Pour paint into a
    /// see-through dot, and it spreads until it reaches something solid.
    static func windows(alpha: [UInt8], width: Int, height: Int) -> [CGRect] {
        guard width > 0, height > 0, alpha.count == width * height else { return [] }
        var seen = [Bool](repeating: false, count: alpha.count)
        var found: [CGRect] = []
        // Tiny gaps, such as the inside of a letter O, are not photo windows.
        let smallest = alpha.count * 15 / 1000
        var paint: [Int] = []

        for start in 0..<alpha.count where alpha[start] < 128 && !seen[start] {
            var left = width, right = 0, top = height, bottom = 0, area = 0
            seen[start] = true
            paint.append(start)
            while let dot = paint.popLast() {
                let x = dot % width
                let y = dot / width
                area += 1
                left = min(left, x); right = max(right, x)
                top = min(top, y); bottom = max(bottom, y)
                func spread(to next: Int) {
                    if alpha[next] < 128 && !seen[next] {
                        seen[next] = true
                        paint.append(next)
                    }
                }
                if x > 0 { spread(to: dot - 1) }
                if x < width - 1 { spread(to: dot + 1) }
                if y > 0 { spread(to: dot - width) }
                if y < height - 1 { spread(to: dot + width) }
            }
            if area >= smallest {
                found.append(CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1))
            }
        }
        return readingOrder(found)
    }

    /// Windows whose middles are at about the same height count as one row.
    static func readingOrder(_ windows: [CGRect]) -> [CGRect] {
        var rows: [[CGRect]] = []
        for window in windows.sorted(by: { $0.midY < $1.midY }) {
            if let first = rows.last?.first, window.midY - first.midY < first.height / 2 {
                rows[rows.count - 1].append(window)
            } else {
                rows.append([window])
            }
        }
        return rows.flatMap { $0.sorted { $0.midX < $1.midX } }
    }

    /// The part of a photo that shows through a window. The photo is made just big
    /// enough to fill the window, and the overlap is cut equally from both sides.
    static func visiblePart(ofPhoto photo: CGSize, in window: CGSize) -> CGRect {
        let scale = max(window.width / photo.width, window.height / photo.height)
        let size = CGSize(width: window.width / scale, height: window.height / scale)
        return CGRect(x: (photo.width - size.width) / 2, y: (photo.height - size.height) / 2,
                      width: size.width, height: size.height)
    }

    /// Makes the guide that guests see over live view: solid gray where the border
    /// or the edge of the print will hide them, and a white line where that starts.
    /// The result is 4 bytes per dot: red, green, blue and alpha.
    static func guide(width: Int, height: Int, window: CGRect,
                      alpha: [UInt8]?, pageWidth: Int, pageHeight: Int) -> [UInt8] {
        let part = visiblePart(ofPhoto: CGSize(width: width, height: height), in: window.size)
        let scale = window.width / part.width
        var hidden = [Bool](repeating: true, count: width * height)
        for y in 0..<height {
            let pageY = Int(window.minY + (CGFloat(y) + 0.5 - part.minY) * scale)
            guard pageY >= Int(window.minY), pageY < Int(window.maxY), pageY >= 0, pageY < pageHeight else { continue }
            for x in 0..<width {
                let pageX = Int(window.minX + (CGFloat(x) + 0.5 - part.minX) * scale)
                guard pageX >= Int(window.minX), pageX < Int(window.maxX), pageX >= 0, pageX < pageWidth else { continue }
                hidden[y * width + x] = (alpha?[pageY * pageWidth + pageX] ?? 0) >= 128
            }
        }

        // A dot is on the line if it is visible but close to something hidden.
        // The edge of the picture counts as hidden, so the line always closes.
        let reach = max(2, width / 220)
        var dots = [UInt8](repeating: 0, count: width * height * 4)
        func paint(_ index: Int, _ shade: UInt8) {
            dots[index * 4] = shade
            dots[index * 4 + 1] = shade
            dots[index * 4 + 2] = shade
            dots[index * 4 + 3] = 255
        }
        for y in 0..<height {
            for x in 0..<width {
                let index = y * width + x
                if hidden[index] { paint(index, 118); continue }
                if x < reach || y < reach || x >= width - reach || y >= height - reach
                    || hidden[index - reach] || hidden[index + reach]
                    || hidden[index - reach * width] || hidden[index + reach * width] {
                    paint(index, 255)
                }
            }
        }
        return dots
    }

    /// Where to draw the sheet on the paper, and whether to turn it sideways first.
    /// Sizes are in points. There are 72 points in an inch.
    static func placement(sheet: CGSize, paper: CGSize) -> (rect: CGRect, isTurned: Bool) {
        let isTurned = (sheet.width > sheet.height) != (paper.width > paper.height)
        let size = isTurned ? CGSize(width: sheet.height, height: sheet.width) : sheet
        let sides = [paper.width / size.width, paper.height / size.height]
        let scale: CGFloat
        if sides.allSatisfy({ abs($0 - 1) < 0.12 }) {
            // Photo paper sold as 4 x 6 is often a hair off. Fill it to the edges.
            scale = max(sides[0], sides[1])
        } else {
            // On bigger paper, such as Letter, print at true size in the middle.
            scale = min(1, sides[0], sides[1])
        }
        let final = CGSize(width: size.width * scale, height: size.height * scale)
        return (CGRect(x: (paper.width - final.width) / 2, y: (paper.height - final.height) / 2,
                       width: final.width, height: final.height), isTurned)
    }
}

/// Says how many prints a number of sheets makes. Strips always come in pairs,
/// because two of them share each 4 x 6 sheet.
enum PrintWords {
    static func amount(sheets: Int, isStrip: Bool) -> String {
        if isStrip { return "\(sheets * 2) strips" }
        return sheets == 1 ? "1 print" : "\(sheets) prints"
    }
}

/// What the Mac's printing system says about a printer.
struct PrinterReport: Equatable {
    var problem: String?
    var waiting = 0

    /// Reads the text from two built-in Mac commands: `lpoptions`, which describes a
    /// printer, and `lpstat`, which lists the prints still waiting.
    init(options: String = "", jobs: String = "") {
        waiting = jobs.split(separator: "\n").count
        let words = options.split(separator: " ")
        func value(_ name: String) -> String {
            words.first { $0.hasPrefix(name + "=") }.map { String($0.dropFirst(name.count + 1)) } ?? ""
        }
        let reasons = value("printer-state-reasons")
        let known: [(String, String)] = [
            ("media-empty", "The printer is out of paper."), ("media-needed", "The printer is out of paper."),
            ("media-jam", "The printer has a paper jam."), ("cover-open", "The printer's cover is open."),
            ("door-open", "The printer's door is open."),
            ("marker-supply-empty", "The printer is out of ink or ribbon."),
            ("toner-empty", "The printer is out of toner."),
            ("input-tray-missing", "The printer's paper tray is missing."),
            ("offline", "The printer is off or not connected."),
            ("timed-out", "The printer is off or not connected.")
        ]
        if let match = known.first(where: { reasons.contains($0.0) }) {
            problem = match.1
        } else if value("printer-state") == "5" {
            problem = "The Mac has paused this printer. Open System Settings > Printers & Scanners to resume it."
        }
    }
}
