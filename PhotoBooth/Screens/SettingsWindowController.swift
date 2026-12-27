import AppKit

/// Settings, in six tabs: your borders, the guest screen, the printer, the camera, ChatGPT and updates.
@MainActor
final class SettingsWindowController: NSWindowController, NSCollectionViewDataSource, NSCollectionViewDelegate {

    var onAddBorder: (() -> Void)?
    var onMakeBorder: (() -> Void)?
    /// Nil means use no border.
    var onUseBorder: ((URL?) -> Void)?
    var onPrinterSetup: (() -> Void)?
    var onTestPage: (() -> Void)?
    var onStripSetup: (() -> Void)?
    var onForgetStripSetup: (() -> Void)?
    /// Asks whether strips have printer settings of their own.
    var hasStripSetup: () -> Bool = { false }

    var onInstallUpdate: (() -> Void)?
    var onChooseCanon: (() -> Void)?
    /// Asks what to say about the camera.
    var cameraStatus: () -> String = { "" }

    /// How the booth runs now, and what to do when you change it here.
    var boothSettings: () -> BoothSettings = { BoothSettings() }
    var onBoothSettings: ((BoothSettings) -> Void)?

    private let updater: Updater
    private let library: BorderLibrary
    private let desk: PrintDesk
    private let keys: KeyKeeper
    private let thumbnails = Thumbnails()

    private var files: [URL] = []
    private var inUse: URL?
    private var selected: URL?

    private let tabs = NSTabView()
    private let grid = CardGrid(cardSize: NSSize(width: 170, height: 180))
    private let emptyLabel = Make.label("No borders yet. Click Add Border to choose a picture, or have ChatGPT make one.",
                                        size: 15, isDim: true)
    private var useButton = NSButton()
    private var trashButton = NSButton()
    private let photoHoldMenu = NSPopUpButton()
    private let groupHoldMenu = NSPopUpButton()
    private let printerLabel = Make.label("", size: 15, weight: .semibold)
    private let stripLabel = Make.label("", weight: .semibold)
    private var forgetStripButton = NSButton()
    private let cameraLabel = Make.label("", size: 15, weight: .semibold)
    private let versionLabel = Make.label("", size: 15, weight: .semibold)
    private let updateLabel = Make.label("")
    private var checkButton = NSButton()
    private var installButton = NSButton()
    private let keyLabel = Make.label("", size: 15, weight: .semibold)
    /// Shows dots instead of letters, like a password box.
    private let keyField = NSSecureTextField()
    private var removeKeyButton = NSButton()

    init(library: BorderLibrary, desk: PrintDesk, updater: Updater, keys: KeyKeeper = KeyKeeper()) {
        self.library = library
        self.desk = desk
        self.updater = updater
        self.keys = keys
        let window = Make.window("Settings", width: 760, height: 560, smallest: NSSize(width: 700, height: 480))
        super.init(window: window)
        if let content = window.contentView { Make.fill(content, with: tabs, gap: 12) }
        addTab("Borders", makeBordersTab())
        addTab("Guest Screen", makeGuestTab())
        addTab("Printer", makePrinterTab())
        addTab("Camera", makeCameraTab())
        addTab("ChatGPT", makeChatTab())
        addTab("Updates", makeUpdatesTab())
        window.setContentSize(NSSize(width: 760, height: 560))
        window.center()
        reload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("SettingsWindowController is only created in code")
    }

    enum Tab: Int { case borders, guestScreen, printer, camera, chatGPT, updates }

    /// Picks a tab without bringing the window to the front.
    func select(_ tab: Tab) { tabs.selectTabViewItem(at: tab.rawValue) }

    func open(_ tab: Tab = .borders) {
        select(tab)
        reload()
        window?.makeKeyAndOrderFront(nil)
    }

    func reload() {
        files = library.all()
        inUse = library.match(for: desk.archive.session.borderFile)
        if selected == nil || !files.contains(where: { $0 == selected }) { selected = inUse }
        grid.cards.reloadData()
        if let selected, let index = files.firstIndex(of: selected) {
            grid.cards.selectionIndexPaths = [IndexPath(item: index, section: 0)]
        }
        emptyLabel.isHidden = !files.isEmpty
        refresh()
    }

    /// Updates the words and buttons without reading the folder again.
    func refresh() {
        useButton.title = selected != nil && selected == inUse ? "Stop Using It" : "Use for This Session"
        useButton.isEnabled = selected != nil
        trashButton.isEnabled = selected != nil
        if let name = desk.printer.name {
            printerLabel.stringValue = [name, desk.printer.report.problem].compactMap { $0 }.joined(separator: "\n")
        } else {
            printerLabel.stringValue = "No printer chosen yet"
        }
        let booth = boothSettings()
        photoHoldMenu.selectItem(at: BoothSettings.photoHoldChoices.firstIndex(of: booth.photoHold) ?? 0)
        groupHoldMenu.selectItem(at: BoothSettings.groupHoldChoices.firstIndex(of: booth.groupHold) ?? 0)
        refreshUpdates()
        cameraLabel.stringValue = cameraStatus()
        let hasStrips = hasStripSetup()
        stripLabel.stringValue = hasStrips ? "Photo strips: their own settings" : "Photo strips: same settings as everything else"
        forgetStripButton.isEnabled = hasStrips
        let hasKey = keys.hasKey
        keyLabel.stringValue = hasKey ? "A key is saved on this Mac." : "No key saved."
        removeKeyButton.isEnabled = hasKey
    }

    // MARK: - Borders

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { files.count }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: CardItem.id, for: indexPath)
        guard let card = item as? CardItem, files.indices.contains(indexPath.item) else { return item }
        let file = files[indexPath.item]
        card.name.stringValue = BorderLibrary.name(of: file)
        card.detail.stringValue = file == inUse ? "In use for this session" : " "
        card.detail.textColor = .labelColor
        card.tick.isHidden = true
        card.show(file, from: thumbnails)
        return card
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        guard let index = indexPaths.first?.item, files.indices.contains(index) else { return }
        selected = files[index]
        refresh()
    }

    func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) {
        guard collectionView.selectionIndexPaths.isEmpty else { return }
        selected = nil
        refresh()
    }

    private func trashSelected() {
        guard let selected, Make.confirm("Move \"\(BorderLibrary.name(of: selected))\" to the Trash?",
            "Sessions that already use it keep their own copy.", yes: "Move to Trash") else { return }
        do {
            try FileManager.default.trashItem(at: selected, resultingItemURL: nil)
        } catch {
            Make.tell("That border couldn't be moved", error.localizedDescription)
        }
        reload()
    }

    private func makeBordersTab() -> NSView {
        let add = ActionButton("Add Border", isMain: true) { [weak self] in self?.onAddBorder?() }
        let make = ActionButton("Make One with ChatGPT") { [weak self] in self?.onMakeBorder?() }
        let folder = ActionButton("Open Borders Folder") { [weak self] in
            guard let self else { return }
            try? FileManager.default.createDirectory(at: self.library.folder, withIntermediateDirectories: true)
            NSWorkspace.shared.open(self.library.folder)
        }
        useButton = ActionButton("Use for This Session", isMain: true) { [weak self] in
            guard let self else { return }
            self.onUseBorder?(self.selected == self.inUse ? nil : self.selected)
        }
        trashButton = ActionButton("Move to Trash") { [weak self] in self?.trashSelected() }
        grid.cards.dataSource = self
        grid.cards.delegate = self
        emptyLabel.alignment = .center

        let tab = NSView()
        let top = Make.row([add, make, Make.spacer(), folder])
        let bottom = Make.row([useButton, Make.spacer(), trashButton])
        for view in [top, grid, emptyLabel, bottom] {
            view.translatesAutoresizingMaskIntoConstraints = false
            tab.addSubview(view)
        }
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: tab.topAnchor, constant: 14),
            top.leadingAnchor.constraint(equalTo: tab.leadingAnchor, constant: 14),
            top.trailingAnchor.constraint(equalTo: tab.trailingAnchor, constant: -14),
            grid.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 8),
            grid.leadingAnchor.constraint(equalTo: tab.leadingAnchor, constant: 4),
            grid.trailingAnchor.constraint(equalTo: tab.trailingAnchor, constant: -4),
            grid.bottomAnchor.constraint(equalTo: bottom.topAnchor, constant: -8),
            emptyLabel.centerXAnchor.constraint(equalTo: grid.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: grid.centerYAnchor),
            emptyLabel.widthAnchor.constraint(equalToConstant: 380),
            bottom.leadingAnchor.constraint(equalTo: top.leadingAnchor),
            bottom.trailingAnchor.constraint(equalTo: top.trailingAnchor),
            bottom.bottomAnchor.constraint(equalTo: tab.bottomAnchor, constant: -14)
        ])
        return tab
    }

    // MARK: - Guest screen

    private func makeGuestTab() -> NSView {
        for (menu, choices) in [(photoHoldMenu, BoothSettings.photoHoldChoices), (groupHoldMenu, BoothSettings.groupHoldChoices)] {
            menu.addItems(withTitles: choices.map(SettingsWindowController.holdTitle))
            menu.target = self
            menu.action = #selector(holdChanged(_:))
        }
        photoHoldMenu.setAccessibilityLabel("After each photo")
        groupHoldMenu.setAccessibilityLabel("After each group")
        return topAligned([
            Make.label("After each photo", size: 15, weight: .semibold), photoHoldMenu,
            Make.label("How long guests see the photo they just took. If the booth waits, they tap Next photo to go on.",
                       isDim: true),
            Make.label("After each group", size: 15, weight: .semibold), groupHoldMenu,
            Make.label("How long the finished page stays up. If the booth waits, it stays until someone taps Next group. "
                + "With a time, a tap still moves on early.", isDim: true),
            Make.label("Waiting for a tap suits a booth with a helper. If nobody is there, choose a time, so a group that "
                + "walks away doesn't hold up the line.", isDim: true)
        ])
    }

    static func holdTitle(_ seconds: Int) -> String {
        if seconds == 0 { return "Wait for a tap" }
        if seconds < 60 { return "Move on after \(seconds) seconds" }
        return "Move on after " + (seconds == 60 ? "1 minute" : "\(seconds / 60) minutes")
    }

    @objc private func holdChanged(_ sender: Any?) {
        var settings = boothSettings()
        settings.photoHold = BoothSettings.photoHoldChoices[max(photoHoldMenu.indexOfSelectedItem, 0)]
        settings.groupHold = BoothSettings.groupHoldChoices[max(groupHoldMenu.indexOfSelectedItem, 0)]
        onBoothSettings?(settings)
    }

    // MARK: - Printer and ChatGPT

    private func makePrinterTab() -> NSView {
        let setUp = ActionButton("Printer Setup", isMain: true) { [weak self] in
            self?.onPrinterSetup?()
            self?.refresh()
        }
        let test = ActionButton("Print Test Page") { [weak self] in self?.onTestPage?() }
        let strips = ActionButton("Strip Setup") { [weak self] in
            self?.onStripSetup?()
            self?.refresh()
        }
        forgetStripButton = ActionButton("Use the Same Settings") { [weak self] in
            self?.onForgetStripSetup?()
            self?.refresh()
        }
        return topAligned([
            printerLabel, Make.row([setUp, test]),
            Make.label("Printer Setup opens the normal Mac print window. Choose the printer, 4 x 6 paper and borderless "
                + "if it's offered. The app remembers it all, so no window appears during an event.", isDim: true),
            stripLabel, Make.row([strips, forgetStripButton]),
            Make.label("Two strips print side by side on one 4 x 6 sheet. If your printer can cut them apart, click Strip "
                + "Setup and turn on its 2 inch cut there. Leave it off in Printer Setup, or it will cut 4 x 6 prints "
                + "in half too.", isDim: true)
        ])
    }

    private func makeCameraTab() -> NSView {
        let choose = ActionButton("Choose Canon SDK", isMain: true) { [weak self] in self?.onChooseCanon?() }
        return topAligned([
            cameraLabel, choose,
            Make.label("Canon's SDK is the software that lets this app talk to the camera. Choose any one of these, and the "
                + "app finds the right piece and keeps its own copy:", isDim: true),
            Make.label("\u{2022} The zip file you got from Canon. Its name starts with EDSDK.\n"
                + "\u{2022} The Macintosh disk image inside it\n\u{2022} The EDSDK folder, or EDSDK.framework", isDim: true),
            Make.label("You only do this once on each Mac. Updates don't touch it.", isDim: true)
        ])
    }

    private func makeChatTab() -> NSView {
        keyField.placeholderString = "Paste your OpenAI API key"
        let save = ActionButton("Save Key", isMain: true) { [weak self] in self?.saveKey() }
        removeKeyButton = ActionButton("Remove Key") { [weak self] in
            self?.keys.remove()
            self?.refresh()
        }
        let page = ActionButton("Get a Key from OpenAI") {
            if let address = URL(string: "https://platform.openai.com/api-keys") { NSWorkspace.shared.open(address) }
        }
        keyField.widthAnchor.constraint(equalToConstant: 340).isActive = true
        return topAligned([
            keyLabel, Make.row([keyField, save]), Make.row([page, removeKeyButton]),
            Make.label("With a key, the app makes borders for you without leaving the app. An API key is like a password "
                + "for one program. It's kept in this Mac's Keychain.", isDim: true),
            Make.label("OpenAI charges for this separately from a ChatGPT subscription, per picture. Set a monthly limit "
                + "in OpenAI's billing settings.", isDim: true),
            Make.label("No key? You can still make borders with your normal ChatGPT account. Go to Borders > Make One with "
                + "ChatGPT, then click Use ChatGPT Website.", isDim: true)
        ])
    }

    private func makeUpdatesTab() -> NSView {
        checkButton = ActionButton("Check for Updates") { [weak self] in
            guard let updater = self?.updater else { return }
            Task { await updater.check() }
        }
        installButton = ActionButton("Install and Reopen", isMain: true) { [weak self] in self?.onInstallUpdate?() }
        let page = ActionButton("See All Versions on GitHub") {
            if let address = URL(string: "https://github.com/livinghope-aiassistants/photobooth-app/releases") {
                NSWorkspace.shared.open(address)
            }
        }
        return topAligned([
            versionLabel, updateLabel, Make.row([checkButton, installButton, page]),
            Make.label("The app checks GitHub when it opens and every 6 hours. It never installs anything until you click, "
                + "so it can't change in the middle of an event.", isDim: true),
            Make.label("Your photos, sessions, borders and settings stay as they are. The version you had before is kept in "
                + "your Library folder, under Application Support > Photo Booth > Previous version.", isDim: true)
        ])
    }

    private func refreshUpdates() {
        versionLabel.stringValue = "This is version \(Updater.currentNumber)"
        switch updater.state {
        case .idle: updateLabel.stringValue = "Not checked yet."
        case .checking: updateLabel.stringValue = "Checking GitHub..."
        case .upToDate: updateLabel.stringValue = "You have the newest version."
        case .installing: updateLabel.stringValue = "Downloading and checking the new version..."
        case .available(let release):
            updateLabel.stringValue = "Version \(release.number) is ready." + (release.notes.isEmpty ? "" : "\n\(release.notes.prefix(400))")
        case .failed(let words): updateLabel.stringValue = words
        }
        let isBusy = updater.state == .checking || updater.state == .installing
        checkButton.isEnabled = !isBusy
        installButton.isEnabled = updater.available != nil
    }

    private func saveKey() {
        let key = keyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        keyField.stringValue = ""
        if !keys.save(key) { Make.tell("The key couldn't be saved", "The Mac's Keychain refused it. Try again.") }
        refresh()
    }

    private func topAligned(_ views: [NSView]) -> NSView {
        let tab = NSView()
        let column = Make.column(views, spacing: 16)
        column.translatesAutoresizingMaskIntoConstraints = false
        tab.addSubview(column)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: tab.topAnchor, constant: 22),
            column.leadingAnchor.constraint(equalTo: tab.leadingAnchor, constant: 22),
            column.widthAnchor.constraint(lessThanOrEqualToConstant: 540),
            column.trailingAnchor.constraint(lessThanOrEqualTo: tab.trailingAnchor, constant: -22)
        ])
        return tab
    }

    private func addTab(_ title: String, _ view: NSView) {
        let item = NSTabViewItem()
        item.label = title
        item.view = view
        tabs.addTabViewItem(item)
    }
}
