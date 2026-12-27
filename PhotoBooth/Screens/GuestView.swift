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

    /// The camera's picture. Nothing covers it except the countdown, in a corner.
    private let picture = PictureView()
    /// Solid color behind the words under the picture
    private let band = BandView()
    private let page = PagePreviewView()
    private let title = GuestView.label()
    private let detail = GuestView.label()
    private let caption = GuestView.label()
    private let number = BlockView(text: "", fill: Brand.teal, ink: .white)
    private let startButton = BlockView(text: "Tap to start", fill: Brand.ivory, ink: Brand.grey)
    private let retakeButton = BlockView(text: "Take it again", fill: Brand.ivory, ink: Brand.grey)
    private let extraButton = BlockView(text: "", fill: Brand.ivory, ink: Brand.grey)
    /// These two are only shown when the booth waits for a tap.
    private let nextButton = BlockView(text: "", fill: Brand.teal, ink: .white)
    private let nextGroupButton = BlockView(text: "", fill: Brand.grey, ink: .white)
    /// Finished pictures, or one small frame for each photo in the group.
    private var thumbnails: [PictureView] = []
    private var frames: [PictureView] = []
    private var scene = GuestScene.waiting

    private var fixedViews: [NSView] {
        [picture, band, page, title, detail, caption, number, startButton, retakeButton, extraButton,
         nextButton, nextGroupButton]
    }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 450))
        wantsLayer = true
        // Later ones sit on top of earlier ones.
        for view in fixedViews { addSubview(view) }
        show(.waiting)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("GuestView is only created in code")
    }

    // MARK: - Showing things

    func showFrame(_ image: CGImage) {
        switch scene {
        case .live: picture.image = image
        case .welcome: page.showFrame(image)
        default: break
        }
    }

    func show(_ newScene: GuestScene) {
        let wasLive: Bool
        if case .live = scene { wasLive = true } else { wasLive = false }
        scene = newScene

        for view in fixedViews { view.isHidden = true }
        var finished: [CGImage] = []
        var progress: GroupProgress?
        var isCamera = false

        switch newScene {
        case .waiting:
            showWords("One moment, please", "We're getting everything ready for your photo")

        case .welcome(let name, let words, let showsStart, let preview):
            showWords(name, words)
            startButton.isHidden = !showsStart
            showPage(preview)

        case .live(let words, let count, let guide, let group):
            isCamera = true
            progress = group
            // Guests expect a mirror while they pose.
            picture.isMirrored = true
            if !wasLive { picture.image = nil }
            picture.guide = guide
            caption.stringValue = words ?? ""
            number.text = count.map(String.init) ?? ""
            number.isHidden = count == nil

        case .photo(let image, let words, let showsRetake, let guide, let group, let next):
            isCamera = true
            progress = group
            // The finished photo is shown the right way round.
            picture.isMirrored = false
            picture.image = image
            picture.guide = image == nil ? nil : guide
            caption.stringValue = words ?? ""
            retakeButton.isHidden = !showsRetake
            nextButton.text = next ?? ""
            nextButton.isHidden = next == nil

        case .making(let preview, let photos):
            showWords("Making your page", "Just a few seconds")
            showPage(preview)
            page.showPhotos(photos)

        case .finished(let images, let heading, let words, let extra, let next):
            showWords(heading, words)
            extraButton.text = extra ?? ""
            extraButton.isHidden = extra == nil
            nextGroupButton.text = next ?? ""
            nextGroupButton.isHidden = next == nil
            finished = images
        }

        picture.isHidden = !isCamera
        caption.isHidden = !isCamera || caption.stringValue.isEmpty
        layer?.backgroundColor = (isCamera ? Brand.dark : Brand.teal).cgColor
        band.isHidden = !isCamera

        thumbnails = replace(thumbnails, with: finished)
        showFrames(progress)
        needsLayout = true
    }

    private func showWords(_ heading: String, _ words: String) {
        title.stringValue = heading
        detail.stringValue = words
        title.isHidden = false
        detail.isHidden = false
    }

    private func showPage(_ preview: PagePreview?) {
        guard let preview else { return }
        page.show(preview)
        page.isHidden = false
    }

    private func replace(_ old: [PictureView], with images: [CGImage]) -> [PictureView] {
        old.forEach { $0.removeFromSuperview() }
        return images.map { image in
            let view = PictureView()
            view.image = image
            addSubview(view)
            return view
        }
    }

    /// Small frames that fill up as photos are taken, so guests can see how many
    /// are left without reading.
    private func showFrames(_ progress: GroupProgress?) {
        let count = progress?.photos.count ?? 0
        if frames.count != count {
            frames.forEach { $0.removeFromSuperview() }
            frames = (0..<count).map { _ in
                let frame = PictureView()
                frame.fillsSpace = true
                frame.layer?.backgroundColor = Brand.grey.cgColor
                addSubview(frame)
                return frame
            }
        }
        guard let progress else { return }
        for (index, frame) in frames.enumerated() {
            let isCurrent = index + 1 == progress.current
            frame.image = progress.photos[index]
            frame.layer?.borderColor = (isCurrent ? Brand.ivory : NSColor(white: 1, alpha: 0.35)).cgColor
            frame.layer?.borderWidth = isCurrent ? 4 : progress.photos[index] == nil ? 2 : 0
        }
    }

    // MARK: - Arranging things

    /// Measure from the top down, the way you read a page.
    override var isFlipped: Bool { true }

    /// Every size is a share of the screen, so it looks the same on a small
    /// touchscreen and a big TV.
    override func layout() {
        super.layout()
        let unit = min(bounds.height, bounds.width * 0.7)
        arrangeCamera(unit: unit)
        arrangeWords(unit: unit)
    }

    private func arrangeCamera(unit: CGFloat) {
        let width = bounds.width
        let isTall = bounds.height > width
        let margin = unit * 0.06
        let row = unit * 0.16
        // On an upright screen, the frames get a row of their own.
        let bandHeight = isTall && !frames.isEmpty ? row * 2 : row
        let bandTop = bounds.height - bandHeight
        picture.frame = NSRect(x: 0, y: 0, width: width, height: bandTop)
        band.frame = NSRect(x: 0, y: bandTop, width: width, height: bandHeight)

        caption.font = Brand.font(.text, unit * 0.055)
        let words = caption.sizeThatFits(NSSize(width: width, height: 10_000))
        caption.frame = NSRect(x: margin, y: bandTop + (row - words.height) / 2, width: words.width + 4, height: words.height)
        // Words first, then whichever buttons are showing, from left to right.
        var right = caption.isHidden ? 0 : caption.frame.maxX
        for button in [retakeButton, nextButton] where !button.isHidden {
            let size = button.size(fontSize: unit * 0.045)
            button.frame = NSRect(x: right == 0 ? margin : right + unit * 0.04, y: bandTop + (row - size.height) / 2,
                                  width: size.width, height: size.height)
            right = button.frame.maxX
        }

        let count = CGFloat(frames.count)
        let gap = unit * 0.02
        let start = isTall ? margin : max(width * 0.55, right + margin)
        let widest = (width - margin - start - gap * (count - 1)) / max(count, 1)
        let frameWidth = min(unit * 0.13, widest)
        let frameHeight = frameWidth / 1.5
        for (index, frame) in frames.enumerated() {
            let fromRight = CGFloat(frames.count - 1 - index) * (frameWidth + gap)
            frame.frame = NSRect(x: isTall ? margin + CGFloat(index) * (frameWidth + gap) : width - margin - frameWidth - fromRight,
                                 y: bounds.height - row + (row - frameHeight) / 2, width: frameWidth, height: frameHeight)
        }

        let side = unit * 0.34
        let digits = number.size(fontSize: side * 0.8).width
        number.frame = NSRect(x: 0, y: bandTop - side, width: max(side, digits), height: side)
    }

    /// Words on the left and the page on the right. On an upright screen, the page
    /// goes above the words.
    private func arrangeWords(unit: CGFloat) {
        let width = bounds.width
        let height = bounds.height
        let gap = unit * 0.04
        let buttons = [startButton, extraButton, nextGroupButton].filter { !$0.isHidden }
        let hasPage = !page.isHidden || thumbnails.count == 1
        let shape = page.isHidden
            ? thumbnails.first?.image.map { CGFloat($0.width) / CGFloat($0.height) } ?? 1.5
            : page.pageSize.width / page.pageSize.height
        let isBeside = hasPage && width > height
        let left = width * 0.07
        let room = isBeside ? width * 0.43 : width * 0.86

        title.font = fittingFont(for: title.stringValue, size: unit * 0.12, width: room, height: height * 0.38)
        detail.font = Brand.font(.text, unit * 0.05)
        let titleHeight = title.sizeThatFits(NSSize(width: room, height: 10_000)).height
        let detailHeight = detail.sizeThatFits(NSSize(width: room, height: 10_000)).height
        let sizes = buttons.map { $0.size(fontSize: unit * (hasPage && startButton.isHidden ? 0.05 : 0.065)) }
        // Two buttons share a line if there is room. Otherwise they stack.
        let isRow = sizes.map(\.width).reduce(0, +) + gap * CGFloat(max(sizes.count - 1, 0)) <= room
        let buttonsHeight = isRow ? sizes.map(\.height).max() ?? 0
            : sizes.map(\.height).reduce(0, +) + gap * 0.7 * CGFloat(sizes.count - 1)
        var words = titleHeight + gap * 0.6 + detailHeight
        if !buttons.isEmpty { words += gap * 1.6 + buttonsHeight }

        var y = (height - words) / 2
        if isBeside {
            // Center the page in the right half.
            let pageHeight = min(height * 0.86, width * 0.38 / shape)
            let frame = NSRect(x: width * 0.745 - pageHeight * shape / 2, y: (height - pageHeight) / 2,
                               width: pageHeight * shape, height: pageHeight)
            page.frame = frame
            thumbnails.first?.frame = frame
        } else if hasPage || !thumbnails.isEmpty {
            let count = CGFloat(max(thumbnails.count, 1))
            let between = unit * 0.02
            let pictureHeight = min((room - between * (count - 1)) / count / shape, height * 0.9 - words - gap * 1.6)
            y = (height - words - pictureHeight - gap * 1.6) / 2
            let pictureWidth = pictureHeight * shape
            page.frame = NSRect(x: left, y: y, width: pictureWidth, height: pictureHeight)
            for (index, view) in thumbnails.enumerated() {
                view.frame = NSRect(x: left + CGFloat(index) * (pictureWidth + between), y: y, width: pictureWidth, height: pictureHeight)
            }
            y += pictureHeight + gap * 1.6
        }

        title.frame = NSRect(x: left, y: y, width: room, height: titleHeight)
        y += titleHeight + gap * 0.6
        detail.frame = NSRect(x: left, y: y, width: room, height: detailHeight)
        y += detailHeight + gap * 1.6
        var x = left
        for (button, size) in zip(buttons, sizes) {
            button.frame = NSRect(x: x, y: y, width: size.width, height: size.height)
            if isRow { x += size.width + gap } else { y += size.height + gap * 0.7 }
        }
    }

    /// Shrinks a long event name until it fits, without ever splitting a word.
    private func fittingFont(for text: String, size: CGFloat, width: CGFloat, height: CGFloat) -> NSFont {
        var size = size
        let words = text.split(separator: " ").map(String.init)
        while size > 12 {
            let font = Brand.font(.display, size)
            let widest = words.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
            title.font = font
            if widest <= width - 6, title.sizeThatFits(NSSize(width: width, height: 10_000)).height <= height { break }
            size *= 0.92
        }
        return Brand.font(.display, size)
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
        // A little extra room around each button makes it easier to hit. A tap right
        // on a button always wins over the extra room of the one beside it.
        let buttons = [extraButton, retakeButton, nextButton, nextGroupButton].filter { !$0.isHidden }
        let hit = buttons.first { $0.frame.contains(point) }
            ?? buttons.first { $0.frame.insetBy(dx: -20, dy: -20).contains(point) }
        if hit === extraButton { onExtraCopy?(); return }
        if hit === retakeButton { onRetake?(); return }
        // While guests can still take it again, a near miss must not decide for them.
        if hit == nil, !retakeButton.isHidden { return }
        onTap?()
    }

    // MARK: - Helpers

    private static func label() -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: "")
        label.textColor = .white
        label.isSelectable = false
        return label
    }
}

/// A plain block of the brand's grey.
@MainActor
final class BandView: NSView {
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Brand.grey.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("BandView is only created in code")
    }
}

/// Words on a solid block of color, with square corners like the rest of the brand.
@MainActor
final class BlockView: NSView {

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
        fatalError("BlockView is only created in code")
    }

    /// Sets the size of the words and returns the room the whole block needs.
    func size(fontSize: CGFloat) -> NSSize {
        label.font = Brand.font(.display, fontSize.rounded())
        let words = label.intrinsicContentSize
        needsLayout = true
        return NSSize(width: ceil(words.width + fontSize * 1.8), height: ceil(words.height + fontSize * 0.9))
    }

    override func layout() {
        super.layout()
        let height = label.intrinsicContentSize.height
        label.frame = NSRect(x: 0, y: (bounds.height - height) / 2, width: bounds.width, height: height)
    }
}
