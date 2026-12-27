import Foundation

/// The ready-made page plans a new border can be built around. Each one says how
/// big the page is and exactly where the photos go.
enum PhotoSpots: Int, CaseIterable {
    case stripOfThree, sidewaysOne, sidewaysFour, uprightTwo

    var title: String {
        switch self {
        case .stripOfThree: return "Photo strip, 3 photos"
        case .sidewaysOne: return "Sideways 4 x 6, 1 photo"
        case .sidewaysFour: return "Sideways 4 x 6, 4 photos"
        case .uprightTwo: return "Upright 4 x 6, 2 photos"
        }
    }

    var page: PageShape {
        switch self {
        case .stripOfThree: return .strip
        case .sidewaysOne, .sidewaysFour: return .sideways
        case .uprightTwo: return .upright
        }
    }

    /// Positions in dots, measured from the top left of the page.
    var windows: [CGRect] {
        switch self {
        case .stripOfThree:
            return (0..<3).map { CGRect(x: 40, y: 40 + $0 * 480, width: 520, height: 450) }
        case .sidewaysOne:
            return [CGRect(x: 60, y: 60, width: 1680, height: 980)]
        case .sidewaysFour:
            return [0, 1].flatMap { row in
                [0, 1].map { column in CGRect(x: 60 + column * 860, y: 50 + row * 520, width: 820, height: 490) }
            }
        case .uprightTwo:
            return (0..<2).map { CGRect(x: 60, y: 60 + $0 * 750, width: 1080, height: 720) }
        }
    }

    /// The size to ask OpenAI for. Its sizes must divide evenly by 16, so these are
    /// a touch bigger than the page and exactly the same shape.
    var requestSize: (width: Int, height: Int) {
        switch page {
        case .strip: return (608, 1824)
        case .upright: return (1216, 1824)
        case .sideways: return (1824, 1216)
        }
    }

    /// The largest space without photos, where words belong.
    fileprivate var wordsPlace: String {
        let bottom = windows.map(\.maxY).max() ?? 0
        return "the \(percent(CGFloat(page.height) - bottom, of: page.height)) of the page at the very bottom, below the last photo area"
    }

    fileprivate func percent(_ part: CGFloat, of whole: Int) -> String {
        "\(Int((part / CGFloat(whole) * 100).rounded()))%"
    }
}

/// Writes the instructions that go to ChatGPT along with your description.
///
/// A "prompt" is what you tell an AI model to do. Yours only has to say how the
/// border should look. This adds the page size and the exact place of every photo.
enum BorderPrompt {

    static func make(look: String, words: String, spots: PhotoSpots) -> String {
        let page = spots.page
        let inches = page == .strip ? "2 x 6 inch photo strip" : page == .upright ? "upright 4 x 6 inch print" : "sideways 6 x 4 inch print"
        let areas = spots.windows.enumerated().map { index, window in
            "- Photo area \(index + 1): starts \(spots.percent(window.minX, of: page.width)) from the left and "
                + "\(spots.percent(window.minY, of: page.height)) from the top. It is "
                + "\(spots.percent(window.width, of: page.width)) of the page wide and "
                + "\(spots.percent(window.height, of: page.height)) of the page tall."
        }.joined(separator: "\n")
        let cleanWords = tidy(words)
        let wordsRule = cleanWords.isEmpty
            ? "Do not put any words, letters or numbers in the design."
            : "Write exactly these words, spelled exactly this way, and no others: \"\(cleanWords)\". "
                + "Put them in \(spots.wordsPlace), large and easy to read."

        return """
        Design a decorative border for a \(inches) from an event photo booth. The image is \
        \(page.width) x \(page.height) pixels in shape (\(shape(page))), flat, straight on and filling the whole canvas.

        The attached image is the layout guide. Its white rectangles are where guests' photos will go. \
        Its gray area is the space you design.

        \(areas)

        Rules:
        - Keep every photo area as an empty, plain white rectangle in exactly the position shown. They will be cut out later.
        - Do not draw people, sample photos or pictures inside the photo areas.
        - Keep the art in the gray area. The space beside and between the photos is narrow, so use a pattern there and save larger details for \(spots.wordsPlace).
        - Do not add extra frames, a mockup, a table, shadows around the page or a margin outside it.
        - Keep important details at least 4% in from every outside edge, because the printer trims a thin strip.
        - \(wordsRule)

        How it should look:
        \(tidy(look))
        """
    }

    private static func shape(_ page: PageShape) -> String {
        switch page {
        case .strip: return "1:3, tall and narrow"
        case .upright: return "2:3, tall"
        case .sideways: return "3:2, wide"
        }
    }

    private static func tidy(_ text: String) -> String {
        String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2000))
    }

    /// A short file name from the description. Example: Gold stars on navy blue
    static func suggestedName(look: String, words: String) -> String {
        let source = tidy(words).isEmpty ? tidy(look) : tidy(words)
        let short = source.split(whereSeparator: \.isWhitespace).prefix(6).joined(separator: " ")
        return short.isEmpty ? "New border" : String(short.prefix(40))
    }
}
