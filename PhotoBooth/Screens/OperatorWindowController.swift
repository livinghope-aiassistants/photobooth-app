import AppKit

/// Your screen: live view, camera status, buttons and messages.
@MainActor
final class OperatorWindowController: NSWindowController, NSWindowDelegate {

    private let booth: BoothController
    private let displays: DisplayManager

    private let picture = PictureView()
    private let lastPhotoView = PictureView()
    private let statusLabel = NSTextField(labelWithString: "")
    private let frameRateLabel = NSTextField(labelWithString: "")
    private let simulatedLabel = NSTextField(labelWithString: "SIMULATED CAMERA")
    private let messageLabel = NSTextField(wrappingLabelWithString: "")
    private let guestLabel = NSTextField(wrappingLabelWithString: "")
    private let photoLabel = NSTextField(wrappingLabelWithString: "")
    private let guestMenu = NSPopUpButton()
    private let captureButton = NSButton()
    private let connectButton = NSButton()
    private let swapButton = NSButton()
    private let guestButton = NSButton()
    private let folderButton = NSButton()

    /// What each line of the guest screen menu stands for.
    private var guestChoices: [GuestChoice] = []
    private var isLive = false
    private var frameRateTimer: Timer?

    init(booth: BoothController, displays: DisplayManager) {
        self.booth = booth
        self.displays = displays

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 720),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Photo Booth"
        window.contentMinSize = NSSize(width: 900, height: 600)
        // A full-screen window can't be moved, which would break Swap Screens.
        window.collectionBehavior = [.fullScreenNone]
        super.init(window: window)

        window.delegate = self
        buildLayout(in: window)
        // Setting up the layout can shrink the window, so set its size afterward.
        window.setContentSize(NSSize(width: 1180, height: 720))
        window.center()
        refresh()

        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateFrameRate() }
        }
        RunLoop.main.add(timer, forMode: .common)
        frameRateTimer = timer
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("OperatorWindowController is only created in code")
    }

    /// Closing this window quits the app. Otherwise the guest screen would stay
    /// covered with no way to control it.
    func windowWillClose(_ notification: Notification) {
        NSApp.terminate(nil)
    }

    // MARK: - Updates

    func showFrame(_ image: CGImage) {
        if isLive { picture.image = image }
    }

    /// Makes everything on screen match the current state.
    func refresh() {
        switch booth.screen {
        case .live:
            if !isLive { picture.image = nil }
            isLive = true
        case .photo(let image):
            isLive = false
            picture.image = image
        case .unavailable:
            isLive = false
            picture.image = nil
        }

        switch booth.status {
        case .connected(let name):
            let battery = booth.batteryPercent.map { "  (battery \($0)%)" } ?? ""
            setStatus("Connected: \(name)\(battery)", color: .systemGreen)
        case .connecting: setStatus("Connecting", color: .systemYellow)
        case .disconnected: setStatus("Not connected", color: .secondaryLabelColor)
        case .lost: setStatus("Camera lost", color: .systemRed)
        }

        simulatedLabel.isHidden = !booth.isSimulated
        messageLabel.stringValue = booth.message.text
        messageLabel.textColor = booth.message.isError ? .systemRed : .labelColor

        captureButton.isEnabled = booth.canCapture
        connectButton.isEnabled = !booth.status.isConnected && booth.status != .connecting
        swapButton.isEnabled = displays.canSwap
        guestButton.title = displays.isGuestTurnedOn ? "Hide Guest Screen" : "Show Guest Screen"

        if let photo = booth.lastPhoto {
            lastPhotoView.image = photo.preview
            photoLabel.stringValue = "\(photo.url.lastPathComponent)\n\(photo.summary)"
        } else {
            photoLabel.stringValue = "No photos yet."
        }

        refreshGuestMenu()
        updateFrameRate()
    }

    private func setStatus(_ text: String, color: NSColor) {
        statusLabel.stringValue = "● \(text)"
        statusLabel.textColor = color
    }

    private func updateFrameRate() {
        frameRateLabel.stringValue = String(format: "%.0f frames per second", booth.framesPerSecond)
    }

    private func refreshGuestMenu() {
        var titles: [String] = []
        var choices: [GuestChoice] = []
        for (index, display) in displays.displays.enumerated() {
            titles.append("\(index + 1). \(display.name)")
            choices.append(.display(id: display.id))
        }
        if case .display(let id) = displays.choice, !displays.displays.contains(where: { $0.id == id }) {
            titles.append("Saved screen (not connected)")
            choices.append(displays.choice)
        }
        titles.append("Preview window")
        choices.append(.previewWindow)

        if choices != guestChoices || titles != guestMenu.itemTitles {
            guestMenu.removeAllItems()
            // Items are added one by one because addItems(withTitles:) would drop
            // a screen whose name matches another one.
            for title in titles {
                guestMenu.menu?.addItem(NSMenuItem(title: title, action: nil, keyEquivalent: ""))
            }
            guestChoices = choices
        }
        let current = displays.choice == .automatic ? .previewWindow : displays.choice
        if let index = choices.firstIndex(of: current) { guestMenu.selectItem(at: index) }

        switch displays.placement {
        case .fullScreen(let id):
            let name = displays.displays.first { $0.id == id }?.name ?? "the second screen"
            guestLabel.stringValue = "Showing on \(name)."
            guestLabel.textColor = .secondaryLabelColor
        case .previewWindow:
            guestLabel.stringValue = "Showing in a window for testing."
            guestLabel.textColor = .secondaryLabelColor
        case .hidden(let reason):
            guestLabel.stringValue = reason
            guestLabel.textColor = .systemOrange
        }
    }

    // MARK: - Buttons

    @objc private func captureClicked(_ sender: Any?) {
        booth.capture()
    }

    @objc private func connectClicked(_ sender: Any?) {
        booth.connect()
    }

    @objc private func swapClicked(_ sender: Any?) {
        displays.swap()
    }

    @objc private func guestClicked(_ sender: Any?) {
        displays.toggleGuest()
    }

    @objc private func guestMenuChanged(_ sender: Any?) {
        let index = guestMenu.indexOfSelectedItem
        guard guestChoices.indices.contains(index) else { return }
        displays.choose(guestChoices[index])
    }

    @objc private func folderClicked(_ sender: Any?) {
        try? FileManager.default.createDirectory(at: booth.photosFolder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(booth.photosFolder)
    }

    // MARK: - Layout

    private func buildLayout(in window: NSWindow) {
        guard let content = window.contentView else { return }

        set(up: captureButton, title: "Capture", action: #selector(captureClicked(_:)))
        set(up: connectButton, title: "Connect Camera", action: #selector(connectClicked(_:)))
        set(up: swapButton, title: "Swap Screens", action: #selector(swapClicked(_:)))
        set(up: guestButton, title: "Hide Guest Screen", action: #selector(guestClicked(_:)))
        set(up: folderButton, title: "Open Photos Folder", action: #selector(folderClicked(_:)))
        captureButton.controlSize = .large
        captureButton.font = .systemFont(ofSize: 20, weight: .semibold)
        captureButton.bezelColor = NSColor(srgbRed: 0x2B / 255, green: 0x84 / 255, blue: 0x8E / 255, alpha: 1)

        guestMenu.target = self
        guestMenu.action = #selector(guestMenuChanged(_:))
        // A long screen name must not push the sidebar wider.
        guestMenu.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        statusLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        simulatedLabel.font = .systemFont(ofSize: 13, weight: .bold)
        simulatedLabel.textColor = .systemOrange
        frameRateLabel.textColor = .secondaryLabelColor
        messageLabel.font = .systemFont(ofSize: 15)
        photoLabel.textColor = .secondaryLabelColor

        // A stack view lines its contents up in a row or a column.
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let top = NSStackView(views: [statusLabel, simulatedLabel, spacer, frameRateLabel])
        top.spacing = 16

        let sidebar = NSStackView(views: [
            heading("Camera"), connectButton,
            heading("Guest screen"), guestMenu, guestLabel, swapButton, guestButton,
            heading("Last photo"), lastPhotoView, photoLabel, folderButton
        ])
        sidebar.orientation = .vertical
        sidebar.alignment = .leading
        sidebar.spacing = 8
        sidebar.setCustomSpacing(20, after: connectButton)
        sidebar.setCustomSpacing(20, after: guestButton)

        for view in [top, picture, sidebar, messageLabel, captureButton] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        for view in [connectButton, guestMenu, guestLabel, swapButton, guestButton,
                     lastPhotoView, photoLabel, folderButton] {
            view.widthAnchor.constraint(equalTo: sidebar.widthAnchor).isActive = true
        }

        let gap: CGFloat = 16
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: content.topAnchor, constant: gap),
            top.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: gap),
            top.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -gap),

            sidebar.topAnchor.constraint(equalTo: top.bottomAnchor, constant: gap),
            sidebar.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -gap),
            sidebar.widthAnchor.constraint(equalToConstant: 250),
            sidebar.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -gap),
            lastPhotoView.heightAnchor.constraint(equalToConstant: 140),

            picture.topAnchor.constraint(equalTo: top.bottomAnchor, constant: gap),
            picture.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: gap),
            picture.trailingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: -gap),
            picture.bottomAnchor.constraint(equalTo: captureButton.topAnchor, constant: -gap),

            messageLabel.leadingAnchor.constraint(equalTo: picture.leadingAnchor),
            messageLabel.trailingAnchor.constraint(equalTo: captureButton.leadingAnchor, constant: -gap),
            messageLabel.centerYAnchor.constraint(equalTo: captureButton.centerYAnchor),

            captureButton.trailingAnchor.constraint(equalTo: picture.trailingAnchor),
            captureButton.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -gap),
            captureButton.widthAnchor.constraint(equalToConstant: 200),
            captureButton.heightAnchor.constraint(equalToConstant: 48)
        ])
    }

    private func set(up button: NSButton, title: String, action: Selector) {
        button.title = title
        button.bezelStyle = .regularSquare
        button.target = self
        button.action = action
    }

    private func heading(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        return label
    }
}
