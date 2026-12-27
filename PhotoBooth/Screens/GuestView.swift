import AppKit

/// Draws the guest screen and reports touches. It never shows a technical error.
///
/// A touchscreen sends taps to the Mac as mouse clicks, so one piece of code
/// handles both.
@MainActor
final class GuestView: NSView {

    var onTap: (() -> Void)?
    var onRetake: (() -> Void)?
    var onExtraCopy: (() -> Void)?

    private let background = CAGradientLayer()
    private let picture = PictureView()
    private let title = GuestView.label(design: .rounded, weight: .heavy)
    private let detail = GuestView.label(design: .default, weight: .semibold)
    private let number = GuestView.label(design: .rounded, weight: .heavy)
    private let startButton = PillView(text: "Tap to start", fill: GuestView.gold, ink: GuestView.deepTeal)
    private let retakeButton = PillView(text: "Take it again", fill: GuestView.gold, ink: GuestView.deepTeal)
    private let extraButton = PillView(text: "", fill: GuestView.gold, ink: GuestView.deepTeal)
    private let caption = PillView(text: "", fill: GuestView.deepTeal, ink: .white)
    private var thumbnails: [PictureView] = []
    private var scene = GuestScene.waiting

    private static let deepTeal = NSColor(srgbRed: 0x10 / 255, green: 0x38 / 255, blue: 0x3E / 255, alpha: 1)
    private static let teal = NSColor(srgbRed: 0x2B / 255, green: 0x84 / 255, blue: 0x8E / 255, alpha: 1)
    private static let gold = NSColor(srgbRed: 0xFF / 255, green: 0xD9 / 255, blue: 0x8A / 255, alpha: 1)

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 450))
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        background.colors = [GuestView.deepTeal.cgColor, GuestView.teal.cgColor]
        layer?.addSublayer(background)

        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.7)
        shadow.shadowBlurRadius = 24
        number.wantsLayer = true
        number.shadow = shadow

        for view in [picture, title, detail, number, startButton, caption, retakeButton, extraButton] { addSubview(view) }
        show(.waiting)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("GuestView is only created in code")
    }

    // MARK: - Showing things

    func showFrame(_ image: CGImage) {
        if case .live = scene { picture.image = image }
    }

    func show(_ newScene: GuestScene) {
        let wasLive: Bool
        if case .live = scene { wasLive = true } else { wasLive = false }
        scene = newScene

        for view in [picture, title, detail, number, startButton, caption, retakeButton, extraButton] {
            view.isHidden = true
        }
        var photos: [CGImage] = []

        switch newScene {
        case .waiting:
            title.stringValue = "One moment, please"
            detail.stringValue = "We're getting everything ready for your photo."
            title.isHidden = false
            detail.isHidden = false

        case .welcome(let name, let words, let showsStart):
            title.stringValue = name
            detail.stringValue = words
            title.isHidden = false
            detail.isHidden = false
            startButton.isHidden = !showsStart

        case .live(let words, let count, let guide):
            // Guests expect a mirror while they pose.
            picture.isMirrored = true
            if !wasLive { picture.image = nil }
            picture.guide = guide
            picture.isHidden = false
            setCaption(words)
            number.stringValue = count.map(String.init) ?? ""
            number.isHidden = count == nil

        case .photo(let image, let words, let showsRetake, let guide):
            // The finished photo is shown the right way round.
            picture.isMirrored = false
            picture.image = image
            picture.guide = image == nil ? nil : guide
            picture.isHidden = false
            setCaption(words)
            retakeButton.isHidden = !showsRetake

        case .making:
            title.stringValue = "Making your photo"
            detail.stringValue = "Just a few seconds"
            title.isHidden = false
            detail.isHidden = false

        case .finished(let images, let heading, let words, let extra):
            title.stringValue = heading
            detail.stringValue = words
            title.isHidden = false
            detail.isHidden = false
            extraButton.text = extra ?? ""
            extraButton.isHidden = extra == nil
            photos = images
        }

        thumbnails.forEach { $0.removeFromSuperview() }
        thumbnails = photos.map { image in
            let view = PictureView()
            view.image = image
            addSubview(view)
            return view
        }
        needsLayout = true
    }

    private func setCaption(_ words: String?) {
        caption.text = words ?? ""
        caption.isHidden = words == nil
    }

    // MARK: - Arranging things

    /// Measure from the top down, the way you read a page.
    override var isFlipped: Bool { true }

    /// Every size is a share of the screen, so it looks the same on a small
    /// touchscreen and a big TV.
    override func layout() {
        super.layout()
        let width = bounds.width
        let height = bounds.height
        let unit = min(height, width * 0.7)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        background.frame = bounds
        CATransaction.commit()
        picture.frame = bounds

        arrangeWords(unit: unit)

        number.font = GuestView.font(unit * 0.55, .rounded, .heavy)
        let numberHeight = number.sizeThatFits(NSSize(width: width, height: 10_000)).height
        number.frame = NSRect(x: 0, y: (height - numberHeight) / 2, width: width, height: numberHeight)

        // The caption and the retake button share the bottom of the screen.
        let captionSize = caption.size(fontSize: unit * 0.055)
        let retakeSize = retakeButton.size(fontSize: unit * 0.055)
        let bottom = height - unit * 0.05
        let buttonGap = unit * 0.03
        let pair = captionSize.width + (retakeButton.isHidden ? 0 : buttonGap + retakeSize.width)
        caption.frame = NSRect(x: (width - pair) / 2, y: bottom - captionSize.height,
                               width: captionSize.width, height: captionSize.height)
        retakeButton.frame = NSRect(x: caption.frame.maxX + buttonGap, y: bottom - retakeSize.height,
                                    width: retakeSize.width, height: retakeSize.height)
    }

    /// Stacks the title, the line under it and a button, with any finished pictures.
    private func arrangeWords(unit: CGFloat) {
        let width = bounds.width
        let height = bounds.height
        let hasPictures = !thumbnails.isEmpty
        let gap = unit * 0.05
        let button = extraButton.isHidden ? startButton : extraButton
        let buttonSize = button.size(fontSize: unit * (hasPictures ? 0.055 : 0.075))

        // The shape of the first picture. A photo is 1.5 times as wide as it is tall.
        let shape = thumbnails.first?.image.map { CGFloat($0.width) / CGFloat($0.height) } ?? 1.5
        // A tall page on a wide screen goes beside the words, so it can be bigger.
        let isBeside = thumbnails.count == 1 && shape < 1.2 && width > height
        var column = NSRect(x: width * 0.07, y: 0, width: width * 0.86, height: height)
        if isBeside {
            let pageHeight = height * 0.88
            let pageWidth = min(pageHeight * shape, width * 0.42)
            let left = (width * 0.5 - pageWidth) / 2
            thumbnails[0].frame = NSRect(x: left, y: (height - pageHeight) / 2, width: pageWidth, height: pageHeight)
            column = NSRect(x: width * 0.5, y: 0, width: width * 0.45, height: height)
        }

        title.font = GuestView.font(unit * (hasPictures ? 0.10 : 0.13), .rounded, .heavy)
        detail.font = GuestView.font(unit * 0.055, .default, .semibold)
        // Shrink a long session name instead of letting it run off the screen.
        let room = NSSize(width: column.width, height: 10_000)
        while title.sizeThatFits(room).height > height * 0.34, let font = title.font, font.pointSize > 12 {
            title.font = GuestView.font(font.pointSize * 0.9, .rounded, .heavy)
        }
        let titleHeight = title.sizeThatFits(room).height
        let detailHeight = detail.sizeThatFits(room).height

        var total = titleHeight + gap * 0.6 + detailHeight
        if !button.isHidden { total += gap * 1.4 + buttonSize.height }

        // Pictures above the words share whatever height the words leave.
        let count = CGFloat(max(thumbnails.count, 1))
        let pictureGap = unit * 0.03
        var pictureHeight: CGFloat = 0
        if hasPictures && !isBeside {
            let widest = (width * 0.88 - pictureGap * (count - 1)) / count
            pictureHeight = min(widest / shape, height * 0.92 - total - gap)
            total += pictureHeight + gap
        }
        var y = (height - total) / 2
        if hasPictures && !isBeside {
            let pictureWidth = pictureHeight * shape
            let row = pictureWidth * count + pictureGap * (count - 1)
            for (index, view) in thumbnails.enumerated() {
                view.frame = NSRect(x: (width - row) / 2 + CGFloat(index) * (pictureWidth + pictureGap), y: y,
                                    width: pictureWidth, height: pictureHeight)
            }
            y += pictureHeight + gap
        }
        title.frame = NSRect(x: column.minX, y: y, width: column.width, height: titleHeight)
        y += titleHeight + gap * 0.6
        detail.frame = NSRect(x: column.minX, y: y, width: column.width, height: detailHeight)
        y += detailHeight + gap * 1.4
        button.frame = NSRect(x: column.midX - buttonSize.width / 2, y: y,
                              width: buttonSize.width, height: buttonSize.height)
    }

    // MARK: - Touches

    /// Without this, the first tap would only wake the window up and do nothing.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Send every touch here, instead of to the words or picture under the finger.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func mouseDown(with event: NSEvent) {
        touched(at: convert(event.locationInWindow, from: nil))
    }

    func touched(at point: NSPoint) {
        if !extraButton.isHidden, extraButton.frame.insetBy(dx: -20, dy: -20).contains(point) {
            onExtraCopy?()
            return
        }
        if !retakeButton.isHidden {
            // A little extra room around the button makes it easier to hit.
            if retakeButton.frame.insetBy(dx: -20, dy: -20).contains(point) { onRetake?() }
            return
        }
        onTap?()
    }

    // MARK: - Helpers

    private static func label(design: NSFontDescriptor.SystemDesign, weight: NSFont.Weight) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: "")
        label.alignment = .center
        label.textColor = .white
        label.isSelectable = false
        label.font = font(20, design, weight)
        return label
    }

    fileprivate static func font(_ size: CGFloat, _ design: NSFontDescriptor.SystemDesign,
                                 _ weight: NSFont.Weight) -> NSFont {
        let base = NSFont.systemFont(ofSize: max(size, 8), weight: weight)
        guard let descriptor = base.fontDescriptor.withDesign(design) else { return base }
        return NSFont(descriptor: descriptor, size: base.pointSize) ?? base
    }
}

/// Words on a rounded background.
@MainActor
final class PillView: NSView {

    private let label = NSTextField(labelWithString: "")

    var text: String {
        get { label.stringValue }
        set { label.stringValue = newValue }
    }

    init(text: String, fill: NSColor, ink: NSColor) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = fill.cgColor
        label.stringValue = text
        label.textColor = ink
        label.alignment = .center
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("PillView is only created in code")
    }

    /// Sets the size of the words and returns the room the whole pill needs.
    func size(fontSize: CGFloat) -> NSSize {
        label.font = .systemFont(ofSize: max(fontSize.rounded(), 8), weight: .bold)
        let words = label.intrinsicContentSize
        return NSSize(width: ceil(words.width + fontSize * 2.2), height: ceil(words.height + fontSize * 1.1))
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
        let height = label.intrinsicContentSize.height
        label.frame = NSRect(x: 0, y: (bounds.height - height) / 2, width: bounds.width, height: height)
    }
}
