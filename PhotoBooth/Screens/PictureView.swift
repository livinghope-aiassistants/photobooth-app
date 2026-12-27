import AppKit
import QuartzCore

/// Shows a picture as large as possible without stretching it.
///
/// It uses a CALayer, a drawing surface the graphics chip handles directly. That
/// is much faster than redrawing the picture 30 times a second ourselves.
@MainActor
final class PictureView: NSView {

    private let pictureLayer = CALayer()
    /// Sits inside the picture's layer, so it is mirrored along with the picture.
    private let guideLayer = CALayer()

    /// Fills the whole view and trims what sticks out, instead of leaving gaps.
    var fillsSpace = false {
        didSet { pictureLayer.contentsGravity = fillsSpace ? .resizeAspectFill : .resizeAspect }
    }

    /// Flips the picture left to right, like a mirror.
    var isMirrored = false {
        didSet { if isMirrored != oldValue { arrangePicture() } }
    }

    var image: CGImage? {
        didSet {
            withoutAnimation { pictureLayer.contents = image }
        }
    }

    /// Marks where the border of the print falls. It has the same shape as the
    /// camera's pictures, so the two line up at any size.
    var guide: CGImage? {
        didSet {
            if guide !== oldValue { withoutAnimation { guideLayer.contents = guide } }
        }
    }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Brand.dark.cgColor
        layer?.masksToBounds = true
        pictureLayer.contentsGravity = .resizeAspect
        guideLayer.contentsGravity = .resizeAspect
        pictureLayer.addSublayer(guideLayer)
        layer?.addSublayer(pictureLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("PictureView is only created in code")
    }

    override func layout() {
        super.layout()
        arrangePicture()
    }

    private func arrangePicture() {
        withoutAnimation {
            pictureLayer.bounds = CGRect(origin: .zero, size: bounds.size)
            pictureLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
            guideLayer.frame = pictureLayer.bounds
            pictureLayer.transform = isMirrored
                ? CATransform3DMakeScale(-1, 1, 1)
                : CATransform3DIdentity
        }
    }

    /// Layers fade between pictures by default, which would blur live view.
    private func withoutAnimation(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}
