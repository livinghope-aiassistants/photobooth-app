import AppKit

/// Small pieces that the backlog, settings and border windows all use.

/// A button that runs a piece of code when clicked.
final class ActionButton: NSButton {
    private var work: () -> Void = {}

    convenience init(_ title: String, isMain: Bool = false, work: @escaping () -> Void) {
        self.init(frame: .zero)
        self.title = title
        self.work = work
        bezelStyle = .rounded
        controlSize = .large
        target = self
        action = #selector(clicked(_:))
        if isMain { bezelColor = NSColor(srgbRed: 0x2B / 255, green: 0x84 / 255, blue: 0x8E / 255, alpha: 1) }
    }

    @objc private func clicked(_ sender: Any?) { work() }
}

@MainActor
enum Make {
    static func label(_ text: String, size: CGFloat = 13, weight: NSFont.Weight = .regular, isDim: Bool = false) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.isSelectable = false
        label.font = .systemFont(ofSize: size, weight: weight)
        if isDim { label.textColor = .secondaryLabelColor }
        return label
    }

    static func row(_ views: [NSView], spacing: CGFloat = 10) -> NSStackView {
        let row = NSStackView(views: views)
        row.spacing = spacing
        return row
    }

    /// Fills the space between two things in a row, pushing them apart.
    static func spacer() -> NSView {
        let view = NSView()
        view.setContentHuggingPriority(.init(1), for: .horizontal)
        return view
    }

    static func column(_ views: [NSView], spacing: CGFloat = 10) -> NSStackView {
        let column = NSStackView(views: views)
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = spacing
        return column
    }

    static func copiesMenu() -> NSPopUpButton {
        let menu = NSPopUpButton()
        menu.addItems(withTitles: (1...10).map { $0 == 1 ? "1 sheet" : "\($0) sheets" })
        return menu
    }

    static func window(_ title: String, width: CGFloat, height: CGFloat, smallest: NSSize) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        window.contentMinSize = smallest
        // Marks windows where the space bar should not start a group.
        window.identifier = NSUserInterfaceItemIdentifier("tool")
        return window
    }

    static func fill(_ parent: NSView, with view: NSView, gap: CGFloat = 16) {
        view.translatesAutoresizingMaskIntoConstraints = false
        parent.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: parent.topAnchor, constant: gap),
            view.bottomAnchor.constraint(equalTo: parent.bottomAnchor, constant: -gap),
            view.leadingAnchor.constraint(equalTo: parent.leadingAnchor, constant: gap),
            view.trailingAnchor.constraint(equalTo: parent.trailingAnchor, constant: -gap)
        ])
    }

    /// Asks a yes-or-no question. The first button is the yes.
    static func confirm(_ title: String, _ details: String, yes: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = details
        alert.addButton(withTitle: yes)
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    static func tell(_ title: String, _ details: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = details
        alert.runModal()
    }
}

/// Makes small versions of pictures away from the main thread, and remembers them.
@MainActor
final class Thumbnails {
    private let cache = NSCache<NSString, CGImage>()
    private let queue = DispatchQueue(label: "photobooth.thumbnails", qos: .userInitiated)

    func load(_ file: URL, maxPixels: Int, done: @escaping @MainActor (CGImage?) -> Void) {
        let key = "\(maxPixels) \(file.path)" as NSString
        if let ready = cache.object(forKey: key) { return done(ready) }
        queue.async { [weak self] in
            let picture = PhotoPreview.make(from: file, maxPixels: maxPixels)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if let picture { self?.cache.setObject(picture, forKey: key) }
                    done(picture)
                }
            }
        }
    }
}

/// One card in a grid: a picture, a name, a line under it, and maybe a checkbox.
final class CardItem: NSCollectionViewItem {

    static let id = NSUserInterfaceItemIdentifier("card")

    let picture = PictureView()
    let name = NSTextField(labelWithString: "")
    let detail = NSTextField(labelWithString: "")
    let tick = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    var onTick: ((Bool) -> Void)?
    /// Cards are reused as you scroll, so check this before showing a late picture.
    var file: URL?

    override func loadView() {
        view = NSView()
        view.wantsLayer = true
        view.layer?.cornerRadius = 8
        name.font = .systemFont(ofSize: 13, weight: .semibold)
        name.lineBreakMode = .byTruncatingTail
        detail.font = .systemFont(ofSize: 11)
        detail.lineBreakMode = .byTruncatingTail
        tick.target = self
        tick.action = #selector(ticked(_:))
        for item in [picture, name, detail, tick] {
            item.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(item)
        }
        for label in [name, detail] {
            label.alignment = .center
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        NSLayoutConstraint.activate([
            picture.topAnchor.constraint(equalTo: view.topAnchor, constant: 8),
            picture.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            picture.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),
            picture.bottomAnchor.constraint(equalTo: name.topAnchor, constant: -6),
            name.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 6),
            name.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -6),
            detail.topAnchor.constraint(equalTo: name.bottomAnchor, constant: 2),
            detail.leadingAnchor.constraint(equalTo: name.leadingAnchor),
            detail.trailingAnchor.constraint(equalTo: name.trailingAnchor),
            detail.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -8),
            tick.topAnchor.constraint(equalTo: view.topAnchor, constant: 6),
            tick.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4)
        ])
        updateHighlight()
    }

    override var isSelected: Bool {
        didSet { updateHighlight() }
    }

    private func updateHighlight() {
        view.layer?.backgroundColor = NSColor(white: 1, alpha: isSelected ? 0.16 : 0.05).cgColor
        view.layer?.borderWidth = isSelected ? 2 : 0
        view.layer?.borderColor = NSColor(srgbRed: 0x5F / 255, green: 0xC3 / 255, blue: 0xCE / 255, alpha: 1).cgColor
    }

    func show(_ file: URL?, from thumbnails: Thumbnails) {
        self.file = file
        picture.image = nil
        guard let file else { return }
        thumbnails.load(file, maxPixels: 400) { [weak self] image in
            if self?.file == file { self?.picture.image = image }
        }
    }

    @objc private func ticked(_ sender: Any?) { onTick?(tick.state == .on) }
}

/// A scrolling grid of cards.
@MainActor
final class CardGrid: NSScrollView {
    let cards = NSCollectionView()

    init(cardSize: NSSize) {
        super.init(frame: NSRect(x: 0, y: 0, width: 500, height: 400))
        let layout = NSCollectionViewFlowLayout()
        layout.itemSize = cardSize
        layout.minimumInteritemSpacing = 10
        layout.minimumLineSpacing = 10
        layout.sectionInset = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        cards.collectionViewLayout = layout
        cards.isSelectable = true
        cards.backgroundColors = [.clear]
        cards.register(CardItem.self, forItemWithIdentifier: CardItem.id)
        documentView = cards
        hasVerticalScroller = true
        drawsBackground = false
        borderType = .noBorder
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("CardGrid is only created in code")
    }
}
