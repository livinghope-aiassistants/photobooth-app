import CoreGraphics

/// The page a group will get, with see-through spots where their photos go.
struct PagePreview {
    let image: CGImage
    /// Measured in the image's dots, from its top left.
    let windows: [CGRect]
}

/// Which photos a group has so far. The guest screen shows these as small frames.
struct GroupProgress {
    /// One for each photo. Nil until it has been taken.
    let photos: [CGImage?]
    /// The photo being taken now, counting from 1.
    let current: Int
}

/// Everything the guest screen can show. The guest window only draws these. It
/// makes no decisions, so guests can never see a button that does nothing.
enum GuestScene {
    /// Something needs attention. Guests see a friendly waiting message.
    case waiting
    /// The page shows guests live in the photo spots, so they see what they'll get.
    case welcome(title: String, detail: String, showsStart: Bool, page: PagePreview?)
    /// Live view, with words at the bottom and sometimes a big number.
    /// The guide marks where the border falls. See PrintMath.guide.
    case live(caption: String?, number: Int?, guide: CGImage?, progress: GroupProgress?)
    /// The next button is only there when the booth waits for a tap.
    /// The picture is nil if the photo saved but can't be shown.
    case photo(CGImage?, caption: String?, showsRetake: Bool, guide: CGImage?, progress: GroupProgress?,
               nextButton: String? = nil)
    case making(page: PagePreview?, photos: [CGImage?])
    /// Shows the finished page, or the separate photos if there is no page.
    case finished(pictures: [CGImage], title: String, detail: String, extraButton: String?, nextButton: String? = nil)
}
