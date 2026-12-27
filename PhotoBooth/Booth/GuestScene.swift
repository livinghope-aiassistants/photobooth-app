import CoreGraphics

/// Everything the guest screen can show. The guest window only draws these. It
/// makes no decisions, so guests can never see a button that does nothing.
enum GuestScene {
    /// Something needs attention. Guests see a friendly waiting message.
    case waiting
    case welcome(title: String, detail: String, showsStart: Bool)
    /// Live view, with words at the bottom and sometimes a big number.
    case live(caption: String?, number: Int?)
    /// The picture is nil if the photo saved but can't be shown.
    case photo(CGImage?, caption: String?, showsRetake: Bool)
    case finished(photos: [CGImage])
}
