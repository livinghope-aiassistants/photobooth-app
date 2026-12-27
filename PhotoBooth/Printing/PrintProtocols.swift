import CoreGraphics
import Foundation

/// Anything that can put a picture on paper. The app uses MacPrinter. Tests use a
/// pretend one, so they don't waste paper.
@MainActor
protocol PhotoPrinter: AnyObject {
    /// The printer's name, or nil if none has been chosen.
    var name: String? { get }
    var report: PrinterReport { get }
    var onChange: (() -> Void)? { get set }
    /// Sends a 4 x 6 sheet. Returns false if the Mac would not accept it.
    /// Strips can have printer settings of their own, so the printer cuts only them.
    func send(_ sheet: CGImage, copies: Int, title: String, isStrip: Bool) -> Bool
}

/// What GroupSequence needs from whoever makes the prints.
@MainActor
protocol PrintMaker: AnyObject {
    /// How many photos the next group needs, given the operator's setting.
    func photoCount(chosen: Int) -> Int
    /// True if the next group's page is a strip, which prints two to a sheet.
    func isStrip(chosen: Int) -> Bool
    /// Fixes the layout for a new group.
    func begin(chosen: Int)
    /// The picture that marks where the border falls, for one photo of this group.
    func guide(forPhoto photo: Int) -> CGImage?
    /// The empty page, for guests to see before they start.
    func preview(chosen: Int) -> PagePreview?
    /// Makes and saves the finished page. Nil means it could not be made.
    func finish(group: Int, photos: [CGImage?], done: @escaping @MainActor (CGImage?) -> Void)
    /// True if a printer has been chosen, even if it needs attention.
    var hasPrinter: Bool { get }
    /// True if a print would come out now.
    var canPrint: Bool { get }
    @discardableResult func printLast(copies: Int) -> Bool
}
