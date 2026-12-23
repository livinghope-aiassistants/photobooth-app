import AppKit

/// The screen the guests see. It has no buttons and never shows a technical error.
@MainActor
final class GuestWindowController {

    private let content = GuestView()
    private var window: NSWindow?
    private var windowIsFullScreen = false

    func showFrame(_ image: CGImage) {
        content.showFrame(image)
    }

    func show(_ screen: BoothScreen) {
        content.show(screen)
    }

    /// Moves, shows or hides the guest window.
    func apply(_ placement: GuestPlacement, screen: NSScreen?) {
        switch placement {
        case .hidden:
            window?.orderOut(nil)

        case .previewWindow:
            let isNew = window == nil || windowIsFullScreen
            let window = makeWindow(fullScreen: false)
            if isNew { window.center() }
            // orderFront shows the window without taking the keyboard away from
            // the operator.
            window.orderFront(nil)

        case .fullScreen:
            guard let screen else {
                window?.orderOut(nil)
                return
            }
            let window = makeWindow(fullScreen: true)
            window.setFrame(screen.frame, display: true)
            window.orderFrontRegardless()
        }
    }

    private func makeWindow(fullScreen: Bool) -> NSWindow {
        if let window, windowIsFullScreen == fullScreen { return window }
        window?.orderOut(nil)
        window?.contentView = nil

        let size = NSRect(x: 0, y: 0, width: 800, height: 450)
        let new = NSWindow(contentRect: size,
                           styleMask: fullScreen ? [.borderless] : [.titled, .resizable, .miniaturizable],
                           backing: .buffered, defer: false)
        new.isReleasedWhenClosed = false
        new.title = "Guest Screen Preview"
        new.backgroundColor = .black
        new.contentView = content
        if fullScreen {
            // Sit above the menu bar and Dock on the guest screen, and ignore the
            // mouse so nothing there can be clicked by accident.
            new.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
            new.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            new.ignoresMouseEvents = true
            new.hasShadow = false
        } else {
            new.setContentSize(size.size)
            new.contentMinSize = NSSize(width: 320, height: 180)
        }
        window = new
        windowIsFullScreen = fullScreen
        return new
    }
}

/// The picture and the friendly waiting message.
@MainActor
private final class GuestView: NSView {

    private let picture = PictureView()
    private let waiting = NSTextField(wrappingLabelWithString:
        "One moment, please.\nWe're getting everything ready for your photo.")
    private var isLive = false

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 450))
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor

        waiting.alignment = .center
        waiting.textColor = .white
        waiting.isSelectable = false

        for view in [picture, waiting] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            picture.topAnchor.constraint(equalTo: topAnchor),
            picture.bottomAnchor.constraint(equalTo: bottomAnchor),
            picture.leadingAnchor.constraint(equalTo: leadingAnchor),
            picture.trailingAnchor.constraint(equalTo: trailingAnchor),
            waiting.centerXAnchor.constraint(equalTo: centerXAnchor),
            waiting.centerYAnchor.constraint(equalTo: centerYAnchor),
            waiting.widthAnchor.constraint(equalTo: widthAnchor, multiplier: 0.8)
        ])
        show(.unavailable)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("GuestView is only created in code")
    }

    override func layout() {
        // Scale the words to the screen, so they can be read from across a room.
        // Only change the font when the size is new, because changing it asks
        // for another layout.
        let size = max(18, (bounds.height * 0.055).rounded())
        if waiting.font?.pointSize != size {
            waiting.font = .systemFont(ofSize: size, weight: .semibold)
        }
        super.layout()
    }

    func showFrame(_ image: CGImage) {
        if isLive { picture.image = image }
    }

    func show(_ screen: BoothScreen) {
        switch screen {
        case .live:
            // Guests expect a mirror while they pose.
            picture.isMirrored = true
            if !isLive { picture.image = nil }
            isLive = true
        case .photo(let image):
            // The finished photo is shown the right way round.
            isLive = false
            picture.isMirrored = false
            picture.image = image
        case .unavailable:
            isLive = false
            picture.image = nil
        }
        if case .unavailable = screen { waiting.isHidden = false } else { waiting.isHidden = true }
    }
}
