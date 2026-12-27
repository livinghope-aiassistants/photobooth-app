import AppKit

/// The window the guests see. GuestView draws what is inside it.
@MainActor
final class GuestWindowController {

    private let content = GuestView()
    private var window: NSWindow?
    private var windowIsFullScreen = false

    /// Guests tapped the screen.
    var onTap: (() -> Void)? {
        get { content.onTap }
        set { content.onTap = newValue }
    }
    /// Guests tapped "Take it again".
    var onRetake: (() -> Void)? {
        get { content.onRetake }
        set { content.onRetake = newValue }
    }

    /// Guests tapped "Print another copy".
    var onExtraCopy: (() -> Void)? {
        get { content.onExtraCopy }
        set { content.onExtraCopy = newValue }
    }

    func showFrame(_ image: CGImage) {
        content.showFrame(image)
    }

    func show(_ scene: GuestScene) {
        content.show(scene)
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
            // Sit above the menu bar and Dock on the guest screen, so a tap can
            // only ever reach the booth.
            new.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
            new.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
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
