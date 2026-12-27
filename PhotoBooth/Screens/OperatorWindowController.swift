import AppKit

/// Your screen: live view, camera status, buttons and messages.
@MainActor
final class OperatorWindowController: NSWindowController, NSWindowDelegate {

    /// Asks the app to open another session, or make a new one.
    var onChooseSession: ((BoothSession) -> Void)?
    var onNewSession: (() -> Void)?
    /// Nil means use no border.
    var onUseBorder: ((URL?) -> Void)?
    var onAddBorder: (() -> Void)?
    var onOpenBacklog: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onInstallUpdate: (() -> Void)?

    private let booth: BoothController
    private let sequence: GroupSequence
    private let desk: PrintDesk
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
    private let sessionMenu = NSPopUpButton()
    private let newSessionButton = NSButton()
    private let startButton = NSButton()
    private let pauseButton = NSButton()
    private let photosMenu = NSPopUpButton()
    private let countdownMenu = NSPopUpButton()
    private let guestsStartBox = NSButton(checkboxWithTitle: "Guests can start it themselves", target: nil, action: nil)
    private let numberLabel = NSTextField(labelWithString: "")

    private let copiesMenu = NSPopUpButton()
    private let borderMenu = NSPopUpButton()
    private let backlogButton = NSButton()
    private let settingsButton = NSButton()
    /// Hidden until there is a newer version.
    private let updateButton = NSButton()
    /// The files behind the border menu, in the same order.
    private var borders: [URL] = []
    private var currentBorder: URL?
    /// A "pull-down" menu: it always shows the same words, and choosing a line does it.
    private let printAgainMenu = NSPopUpButton(frame: .zero, pullsDown: true)
    private let groupCopiesLabel = NSTextField(labelWithString: "")
    private let groupCopiesStepper = NSStepper()
    private let printerLabel = NSTextField(labelWithString: "")

    private var sessions: [BoothSession] = []

    /// What each line of the guest screen menu stands for.
    private var guestChoices: [GuestChoice] = []
    private var isLive = false
    private var frameRateTimer: Timer?

    init(booth: BoothController, sequence: GroupSequence, desk: PrintDesk, displays: DisplayManager) {
        self.booth = booth
        self.sequence = sequence
        self.desk = desk
        self.displays = displays

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Photo Booth"
        window.contentMinSize = NSSize(width: 960, height: 690)
        // A full-screen window can't be moved, which would break Swap Screens.
        window.collectionBehavior = [.fullScreenNone]
        super.init(window: window)

        window.delegate = self
        buildLayout(in: window)
        // Setting up the layout can shrink the window, so set its size afterward.
        window.setContentSize(NSSize(width: 1180, height: 760))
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

    /// Fills the session menu.
    func showSessions(_ all: [BoothSession], current: BoothSession) {
        sessions = all
        sessionMenu.removeAllItems()
        for session in all {
            sessionMenu.menu?.addItem(NSMenuItem(title: session.folderName, action: nil, keyEquivalent: ""))
        }
        if let index = all.firstIndex(of: current) { sessionMenu.selectItem(at: index) }
        window?.title = "Photo Booth: \(current.name)"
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
        // When a group is done, show the finished page.
        if sequence.stage == .finished, let page = sequence.page {
            isLive = false
            picture.image = page
        }
        switch sequence.scene {
        case .live(_, _, let guide), .photo(_, _, _, let guide): picture.guide = guide
        default: picture.guide = nil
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
        // An error matters most. Otherwise, say what the group is doing.
        if booth.message.isError {
            let help = sequence.needsHelp ? sequence.operatorText : nil
            messageLabel.stringValue = [booth.message.text, help].compactMap { $0 }.joined(separator: " ")
            messageLabel.textColor = .systemRed
        } else if let problem = desk.problem ?? (desk.hasPrinter ? desk.printer.report.problem : nil) {
            messageLabel.stringValue = [problem, sequence.operatorText].compactMap { $0 }.joined(separator: " ")
            messageLabel.textColor = .systemOrange
        } else {
            messageLabel.stringValue = sequence.operatorText ?? booth.message.text
            messageLabel.textColor = .labelColor
        }
        if case .counting(_, let left) = sequence.stage, case .live = sequence.scene {
            numberLabel.stringValue = "\(left)"
        } else {
            numberLabel.stringValue = ""
        }

        // The same button starts a group and ends one early.
        startButton.title = sequence.isRunning ? "Start Over" : "Start Photos"
        startButton.isEnabled = sequence.isRunning || sequence.canStart
        pauseButton.title = sequence.isPaused ? "Resume Booth" : "Pause Booth"
        captureButton.isEnabled = booth.canCapture && !sequence.isRunning
        let canChangeSession = !sequence.isRunning && !booth.isCapturing
        sessionMenu.isEnabled = canChangeSession
        newSessionButton.isEnabled = canChangeSession
        let settings = sequence.settings
        refreshPrinting(canChange: canChangeSession)
        countdownMenu.selectItem(at: BoothSettings.countdownChoices.firstIndex(of: settings.countdown) ?? 0)
        guestsStartBox.state = settings.guestsCanStart ? .on : .off
        connectButton.isEnabled = !booth.status.isConnected && booth.status != .connecting
        swapButton.isEnabled = displays.canSwap
        guestButton.title = displays.isGuestTurnedOn ? "Hide Guest Screen" : "Show Guest Screen"

        if let photo = booth.lastPhoto {
            lastPhotoView.image = photo.preview
            photoLabel.stringValue = "\(photo.url.lastPathComponent)\n\(photo.summary)"
        } else {
            lastPhotoView.image = nil
            photoLabel.stringValue = "No photos yet."
        }

        refreshGuestMenu()
        updateFrameRate()
    }

    private func refreshPrinting(canChange: Bool) {
        // A border decides how many photos there are, so the menu just reports it.
        let hasBorder = desk.border != nil
        let count = sequence.photoCount
        let titles = hasBorder ? [count == 1 ? "1 photo (border)" : "\(count) photos (border)"]
            : BoothSettings.photoChoices.map { $0 == 1 ? "1 photo" : "\($0) photos" }
        if photosMenu.itemTitles != titles {
            photosMenu.removeAllItems()
            photosMenu.addItems(withTitles: titles)
        }
        photosMenu.isEnabled = !hasBorder && canChange
        if !hasBorder {
            photosMenu.selectItem(at: BoothSettings.photoChoices.firstIndex(of: sequence.settings.photos) ?? 0)
        }

        let isStrip = sequence.printsStrips
        let copyTitles = BoothSettings.copyChoices.map {
            $0 == 0 ? "Don't print" : "Print " + PrintWords.amount(sheets: $0, isStrip: isStrip)
        }
        if copiesMenu.itemTitles != copyTitles {
            copiesMenu.removeAllItems()
            copiesMenu.addItems(withTitles: copyTitles)
        }
        copiesMenu.selectItem(at: BoothSettings.copyChoices.firstIndex(of: sequence.settings.copies) ?? 0)
        borderMenu.isEnabled = canChange
        let sheets = sequence.copiesForGroup
        groupCopiesLabel.stringValue = "This group: "
            + (sheets == 0 ? "no prints" : PrintWords.amount(sheets: sheets, isStrip: isStrip))
        groupCopiesStepper.integerValue = sheets
        groupCopiesStepper.isEnabled = sequence.canChangeCopies

        let againTitles = ["Print Last Again"] + (1...10).map { PrintWords.amount(sheets: $0, isStrip: desk.lastIsStrip) }
        if printAgainMenu.itemTitles != againTitles {
            printAgainMenu.removeAllItems()
            printAgainMenu.addItems(withTitles: againTitles)
        }
        printAgainMenu.isEnabled = desk.lastPage != nil && desk.hasPrinter

        let report = desk.printer.report
        if let name = desk.printer.name {
            var words = report.problem == nil ? name : "\(name): needs attention"
            if report.waiting > 0 { words += ", \(report.waiting) in line" }
            printerLabel.stringValue = words
        } else {
            printerLabel.stringValue = "No printer chosen"
        }
        printerLabel.toolTip = printerLabel.stringValue
        printerLabel.textColor = report.problem == nil && desk.hasPrinter ? .secondaryLabelColor : .systemOrange
    }

    func showUpdate(_ release: Release?) {
        updateButton.isHidden = release == nil
    }

    /// Fills the border menu: no border, everything in the library, then Add Border.
    func showBorders(_ files: [URL], current: URL?) {
        borders = files
        currentBorder = current
        borderMenu.removeAllItems()
        var titles = ["No border"] + files.map(BorderLibrary.name)
        // A border that was removed from the library still belongs to its session.
        let isOwn = desk.border != nil && current == nil
        if isOwn { titles.append("This session's border") }
        for title in titles { borderMenu.menu?.addItem(NSMenuItem(title: title, action: nil, keyEquivalent: "")) }
        borderMenu.menu?.addItem(.separator())
        borderMenu.menu?.addItem(NSMenuItem(title: "Add Border...", action: nil, keyEquivalent: ""))
        selectCurrentBorder()
    }

    private func selectCurrentBorder() {
        if let currentBorder, let index = borders.firstIndex(of: currentBorder) {
            borderMenu.selectItem(at: index + 1)
        } else {
            borderMenu.selectItem(at: desk.border == nil ? 0 : borders.count + 1)
        }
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

    @objc private func startClicked(_ sender: Any?) {
        if sequence.isRunning { sequence.startOver() } else { sequence.start() }
    }

    @objc private func pauseClicked(_ sender: Any?) {
        if sequence.isPaused { sequence.resume() } else { sequence.pause() }
    }

    @objc private func settingsChanged(_ sender: Any?) {
        sequence.settings = BoothSettings(
            // With a border, the menu isn't a choice, so keep the last real one.
            photos: desk.border != nil ? sequence.settings.photos
                : BoothSettings.photoChoices[max(photosMenu.indexOfSelectedItem, 0)],
            countdown: BoothSettings.countdownChoices[max(countdownMenu.indexOfSelectedItem, 0)],
            guestsCanStart: guestsStartBox.state == .on,
            copies: BoothSettings.copyChoices[max(copiesMenu.indexOfSelectedItem, 0)])
        sequence.settings.save(to: .standard)
    }

    @objc private func sessionMenuChanged(_ sender: Any?) {
        let index = sessionMenu.indexOfSelectedItem
        guard sessions.indices.contains(index) else { return }
        onChooseSession?(sessions[index])
    }

    @objc private func borderMenuChanged(_ sender: Any?) {
        let index = borderMenu.indexOfSelectedItem
        let isAdd = index == borderMenu.numberOfItems - 1
        // Show what is really in use until the change has worked.
        selectCurrentBorder()
        if isAdd {
            onAddBorder?()
        } else if index == 0 {
            onUseBorder?(nil)
        } else if borders.indices.contains(index - 1) {
            onUseBorder?(borders[index - 1])
        }
    }

    @objc private func backlogClicked(_ sender: Any?) {
        onOpenBacklog?()
    }

    @objc private func updateClicked(_ sender: Any?) {
        onInstallUpdate?()
    }

    @objc private func settingsClicked(_ sender: Any?) {
        onOpenSettings?()
    }

    @objc private func printAgainClicked(_ sender: Any?) {
        // Line 0 is the menu's own name, so line 1 means 1 sheet.
        let sheets = printAgainMenu.indexOfSelectedItem
        if sheets > 0 { desk.printLast(copies: sheets) }
    }

    @objc private func groupCopiesChanged(_ sender: Any?) {
        sequence.setCopiesForGroup(groupCopiesStepper.integerValue)
    }

    @objc private func newSessionClicked(_ sender: Any?) {
        onNewSession?()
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
        set(up: newSessionButton, title: "New Session", action: #selector(newSessionClicked(_:)))
        set(up: startButton, title: "Start Photos", action: #selector(startClicked(_:)))
        set(up: pauseButton, title: "Pause Booth", action: #selector(pauseClicked(_:)))
        for button in [startButton, pauseButton, captureButton] {
            button.controlSize = .large
            button.font = .systemFont(ofSize: 16, weight: .semibold)
        }
        startButton.bezelColor = NSColor(srgbRed: 0x2B / 255, green: 0x84 / 255, blue: 0x8E / 255, alpha: 1)

        borderMenu.target = self
        borderMenu.action = #selector(borderMenuChanged(_:))
        borderMenu.widthAnchor.constraint(equalToConstant: 190).isActive = true
        set(up: backlogButton, title: "Photo Backlog", action: #selector(backlogClicked(_:)))
        set(up: updateButton, title: "Update Available", action: #selector(updateClicked(_:)))
        updateButton.isHidden = true
        set(up: settingsButton, title: "Settings", action: #selector(settingsClicked(_:)))
        printAgainMenu.target = self
        printAgainMenu.action = #selector(printAgainClicked(_:))
        groupCopiesStepper.minValue = 0
        groupCopiesStepper.maxValue = Double(BoothSettings.copyChoices.last ?? 10)
        groupCopiesStepper.valueWraps = false
        groupCopiesStepper.target = self
        groupCopiesStepper.action = #selector(groupCopiesChanged(_:))
        groupCopiesStepper.setAccessibilityLabel("Prints for this group")
        groupCopiesLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        countdownMenu.addItems(withTitles: BoothSettings.countdownChoices.map { "\($0) second countdown" })
        for menu in [photosMenu, countdownMenu, copiesMenu] {
            menu.target = self
            menu.action = #selector(settingsChanged(_:))
        }
        guestsStartBox.target = self
        guestsStartBox.action = #selector(settingsChanged(_:))
        sessionMenu.target = self
        sessionMenu.action = #selector(sessionMenuChanged(_:))
        sessionMenu.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        numberLabel.font = .monospacedDigitSystemFont(ofSize: 120, weight: .bold)
        numberLabel.textColor = .white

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
        let sessionRow = NSStackView(views: [heading("Session"), sessionMenu, newSessionButton, folderButton, updateButton])
        sessionRow.spacing = 10
        // A long printer name is shortened with dots. Hover over it to read it all.
        printerLabel.lineBreakMode = .byTruncatingTail
        printerLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let printRow = NSStackView(views: [heading("Prints"), copiesMenu, borderMenu, printAgainMenu,
                                           backlogButton, settingsButton, printerLabel])
        printRow.spacing = 10
        let settingsRow = NSStackView(views: [photosMenu, countdownMenu, guestsStartBox])
        settingsRow.spacing = 12
        let buttonRow = NSStackView(views: [pauseButton, captureButton, startButton])
        buttonRow.spacing = 10
        // Keep the row only as wide as its buttons, so it stays on the right.
        buttonRow.setHuggingPriority(.required, for: .horizontal)
        let groupCopiesRow = NSStackView(views: [groupCopiesLabel, groupCopiesStepper])
        groupCopiesRow.spacing = 8

        let sidebar = NSStackView(views: [
            heading("Camera"), connectButton,
            heading("Guest screen"), guestMenu, guestLabel, swapButton, guestButton,
            heading("Last photo"), lastPhotoView, photoLabel
        ])
        sidebar.orientation = .vertical
        sidebar.alignment = .leading
        sidebar.spacing = 8
        sidebar.setCustomSpacing(20, after: connectButton)
        sidebar.setCustomSpacing(20, after: guestButton)

        for view in [sessionRow, printRow, top, picture, numberLabel, sidebar, settingsRow, messageLabel, groupCopiesRow, buttonRow] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        for view in [connectButton, guestMenu, guestLabel, swapButton, guestButton,
                     lastPhotoView, photoLabel] {
            view.widthAnchor.constraint(equalTo: sidebar.widthAnchor).isActive = true
        }

        // On a short window, the last photo shrinks before anything gets cut off.
        let lastPhotoHeight = lastPhotoView.heightAnchor.constraint(equalToConstant: 140)
        lastPhotoHeight.priority = .defaultLow

        let gap: CGFloat = 16
        NSLayoutConstraint.activate([
            sessionRow.topAnchor.constraint(equalTo: content.topAnchor, constant: gap),
            sessionRow.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: gap),
            sessionRow.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -gap),
            printRow.topAnchor.constraint(equalTo: sessionRow.bottomAnchor, constant: 10),
            printRow.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: gap),
            printRow.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -gap),
            top.topAnchor.constraint(equalTo: printRow.bottomAnchor, constant: gap),
            top.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: gap),
            top.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -gap),

            sidebar.topAnchor.constraint(equalTo: top.bottomAnchor, constant: gap),
            sidebar.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -gap),
            sidebar.widthAnchor.constraint(equalToConstant: 250),
            sidebar.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -gap),
            lastPhotoHeight,
            lastPhotoView.heightAnchor.constraint(greaterThanOrEqualToConstant: 70),

            picture.topAnchor.constraint(equalTo: top.bottomAnchor, constant: gap),
            picture.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: gap),
            picture.trailingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: -gap),
            picture.bottomAnchor.constraint(equalTo: messageLabel.topAnchor, constant: -10),
            numberLabel.centerXAnchor.constraint(equalTo: picture.centerXAnchor),
            numberLabel.centerYAnchor.constraint(equalTo: picture.centerYAnchor),

            settingsRow.leadingAnchor.constraint(equalTo: picture.leadingAnchor),
            settingsRow.trailingAnchor.constraint(lessThanOrEqualTo: picture.trailingAnchor),
            settingsRow.bottomAnchor.constraint(equalTo: buttonRow.topAnchor, constant: -gap),

            messageLabel.leadingAnchor.constraint(equalTo: picture.leadingAnchor),
            messageLabel.trailingAnchor.constraint(equalTo: picture.trailingAnchor),
            messageLabel.bottomAnchor.constraint(equalTo: settingsRow.topAnchor, constant: -10),
            // Room for two lines, so the picture doesn't jump when the words change.
            messageLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 38),

            groupCopiesRow.leadingAnchor.constraint(equalTo: picture.leadingAnchor),
            groupCopiesRow.centerYAnchor.constraint(equalTo: buttonRow.centerYAnchor),
            groupCopiesRow.trailingAnchor.constraint(lessThanOrEqualTo: buttonRow.leadingAnchor, constant: -gap),

            buttonRow.trailingAnchor.constraint(equalTo: picture.trailingAnchor),
            buttonRow.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -gap),
            buttonRow.heightAnchor.constraint(equalToConstant: 48),
            startButton.widthAnchor.constraint(equalToConstant: 140),
            pauseButton.widthAnchor.constraint(equalToConstant: 136),
            captureButton.widthAnchor.constraint(equalToConstant: 100),
            startButton.heightAnchor.constraint(equalToConstant: 48),
            pauseButton.heightAnchor.constraint(equalToConstant: 48),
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
