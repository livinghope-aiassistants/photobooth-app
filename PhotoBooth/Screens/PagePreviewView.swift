import AppKit

/// Shows the page with something in its photo spots: guests live from the camera
/// before they start, and their real photos while the page is being made.
@MainActor
final class PagePreviewView: NSView {

    private var shownPage: CGImage?
    private var windows: [CGRect] = []
    private var spots: [PictureView] = []
    private let pageLayer = CALayer()
    private let cover = NSView()
    private(set) var pageSize = CGSize(width: 1, height: 1)

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Brand.grey.cgColor
        cover.wantsLayer = true
        cover.layer?.addSublayer(pageLayer)
        addSubview(cover)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("PagePreviewView is only created in code")
    }

    override var isFlipped: Bool { true }

    func show(_ page: PagePreview) {
        // Nothing to do if this page is already up. This is called often.
        guard shownPage !== page.image else { return }
        shownPage = page.image
        pageSize = CGSize(width: page.image.width, height: page.image.height)
        windows = page.windows
        spots.forEach { $0.removeFromSuperview() }
        spots = windows.map { _ in
            let spot = PictureView()
            spot.fillsSpace = true
            addSubview(spot, positioned: .below, relativeTo: cover)
            return spot
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pageLayer.contents = page.image
        CATransaction.commit()
        needsLayout = true
    }

    /// The same live picture in every spot, like a mirror.
    func showFrame(_ image: CGImage) {
        for spot in spots {
            spot.isMirrored = true
            spot.image = image
        }
    }

    func showPhotos(_ photos: [CGImage?]) {
        for (spot, photo) in zip(spots, photos) {
            spot.isMirrored = false
            spot.image = photo
        }
    }

    override func layout() {
        super.layout()
        let scale = bounds.width / pageSize.width
        for (window, spot) in zip(windows, spots) {
            spot.frame = NSRect(x: window.minX * scale, y: window.minY * scale,
                                width: window.width * scale, height: window.height * scale)
        }
        cover.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pageLayer.frame = cover.bounds
        CATransaction.commit()
    }
}
