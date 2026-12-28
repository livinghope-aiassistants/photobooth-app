import AppKit

/// Shows every group from the session, to look at, reprint or change a sharing answer.
/// The booth keeps running while this is open.
@MainActor
final class BacklogWindowController: NSWindowController, NSCollectionViewDataSource, NSCollectionViewDelegate {

    private let desk: PrintDesk
    private let thumbnails = Thumbnails()

    private(set) var shown: [GroupRecord] = []
    private var groups: [GroupRecord] = []
    private var folder: URL?
    /// Ticked groups, for printing several at once.
    private var ticked: Set<Int> = []
    /// The group in the panel on the right, and which of its pictures. 0 is the page.
    private var selected: Int?
    private var pictureIndex = 0

    private let grid = CardGrid(cardSize: NSSize(width: 150, height: 200))
    private let search = NSSearchField()
    private let filter = NSPopUpButton()
    private let emptyLabel = Make.label("", size: 15, isDim: true)
    private let bigPicture = PictureView()
    private let nameLabel = Make.label("", size: 18, weight: .bold)
    private let infoLabel = Make.label("", isDim: true)
    private let pictures = NSSegmentedControl()
    private let answer = NSSegmentedControl()
    private let copies = Make.copiesMenu()
    private let manyCopies = Make.copiesMenu()
    private let tickedLabel = Make.label("", weight: .semibold)
    private var printButton = NSButton()
    private var printManyButton = NSButton()
    private var selectAllButton = NSButton()
    private var details = NSStackView()

    init(desk: PrintDesk) {
        self.desk = desk
        let window = Make.window("Photo Backlog", width: 1020, height: 680, smallest: NSSize(width: 860, height: 560))
        super.init(window: window)
        buildLayout(in: window)
        window.setContentSize(NSSize(width: 1020, height: 680))
        window.center()
        reload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("BacklogWindowController is only created in code")
    }

    func open() {
        reload()
        window?.makeKeyAndOrderFront(nil)
    }

    // MARK: - Showing groups

    /// Reads the folder again and updates everything, keeping your place.
    func reload() {
        let session = desk.archive.session
        if folder != session.folder {
            folder = session.folder
            ticked = []
            selected = nil
            search.stringValue = ""
            filter.selectItem(at: 0)
            window?.title = "Photo Backlog: \(session.name)"
        }
        groups = desk.archive.groups()
        ticked.formIntersection(groups.map(\.number))
        show()
    }

    private func show() {
        let choice = BacklogFilter(rawValue: filter.indexOfSelectedItem) ?? .all
        shown = GroupArchive.matching(groups, search: search.stringValue, filter: choice)
        if !shown.contains(where: { $0.number == selected }) {
            selected = shown.first?.number
            pictureIndex = 0
        }
        grid.cards.reloadData()
        if let index = shown.firstIndex(where: { $0.number == selected }) {
            grid.cards.selectionIndexPaths = [IndexPath(item: index, section: 0)]
        }
        emptyLabel.stringValue = groups.isEmpty ? "No photos yet. Each group appears here when it's done." : "No groups match"
        emptyLabel.isHidden = !shown.isEmpty
        showDetails()
        showTicks()
    }

    private var current: GroupRecord? { groups.first { $0.number == selected } }

    /// The page first, then each photo.
    private func files(of group: GroupRecord) -> [(title: String, what: String, file: URL)] {
        let page = group.layout.map { [("Page", "layout", $0)] } ?? []
        return page + group.photos.enumerated().map { ("\($0.offset + 1)", "photo \($0.offset + 1)", $0.element) }
    }

    private func showDetails() {
        guard let group = current else {
            details.isHidden = true
            bigPicture.image = nil
            return
        }
        details.isHidden = false
        let all = files(of: group)
        pictureIndex = min(pictureIndex, max(all.count - 1, 0))
        nameLabel.stringValue = group.name
        infoLabel.stringValue = "\(BacklogWindowController.clock.string(from: group.time)). \(BacklogWindowController.printed(group))."
        pictures.segmentCount = all.count
        for (index, item) in all.enumerated() { pictures.setLabel(item.title, forSegment: index) }
        answer.selectedSegment = SharingAnswer.allCases.firstIndex(of: group.answer) ?? 0

        guard all.indices.contains(pictureIndex) else { return }
        pictures.selectedSegment = pictureIndex
        let item = all[pictureIndex]
        printButton.title = item.what == "layout" ? "Print Page" : "Print Photo \(item.title)"
        printButton.isEnabled = desk.hasPrinter
        thumbnails.load(item.file, maxPixels: 1000) { [weak self] image in
            guard let self, self.selected == group.number, self.pictureIndex == self.pictures.selectedSegment else { return }
            self.bigPicture.image = image
        }
    }

    private func showTicks() {
        tickedLabel.stringValue = !desk.hasPrinter ? "Choose a printer in Settings to print."
            : ticked.isEmpty ? "Tick groups to print several." : "\(ticked.count) ticked"
        printManyButton.isEnabled = desk.hasPrinter && !ticked.isEmpty
        let allTicked = !shown.isEmpty && shown.allSatisfy { ticked.contains($0.number) }
        selectAllButton.title = allTicked ? "Clear Ticks" : "Tick All"
        selectAllButton.isEnabled = !shown.isEmpty
    }

    private static let clock: DateFormatter = {
        let clock = DateFormatter()
        clock.timeStyle = .short
        clock.dateStyle = .none
        return clock
    }()

    static func printed(_ group: GroupRecord) -> String {
        switch group.copiesSent {
        case 0: return "Not printed yet"
        case 1: return "Printed once"
        default: return "Printed \(group.copiesSent) times"
        }
    }

    // MARK: - The grid

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { shown.count }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: CardItem.id, for: indexPath)
        guard let card = item as? CardItem, shown.indices.contains(indexPath.item) else { return item }
        let group = shown[indexPath.item]
        card.name.stringValue = group.name
        card.detail.stringValue = BacklogWindowController.printed(group) + (group.answer == .yes ? ", OK to post" : group.answer == .no ? ", said no" : "")
        card.detail.textColor = .secondaryLabelColor
        card.tick.state = ticked.contains(group.number) ? .on : .off
        card.tick.setAccessibilityLabel("Tick \(group.name)")
        card.onTick = { [weak self] isOn in
            if isOn { self?.ticked.insert(group.number) } else { self?.ticked.remove(group.number) }
            self?.showTicks()
        }
        card.show(group.layout ?? group.photos.first, from: thumbnails)
        return card
    }

    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        guard let index = indexPaths.first?.item, shown.indices.contains(index) else { return }
        selected = shown[index].number
        pictureIndex = 0
        showDetails()
    }

    // MARK: - Buttons

    @objc private func searchChanged(_ sender: Any?) { show() }

    @objc private func pictureChanged(_ sender: Any?) {
        pictureIndex = max(pictures.selectedSegment, 0)
        showDetails()
    }

    @objc private func answerChanged(_ sender: Any?) {
        guard let group = current else { return }
        do {
            try desk.setAnswer(SharingAnswer.allCases[max(answer.selectedSegment, 0)], group: group.number)
        } catch {
            Make.tell("That answer couldn't be saved", error.localizedDescription)
            reload()
        }
    }

    private func printOne() {
        guard let group = current else { return }
        let all = files(of: group)
        guard all.indices.contains(pictureIndex) else { return }
        let item = all[pictureIndex]
        desk.print(item.file, group: group.number, what: item.what, copies: copies.indexOfSelectedItem + 1) { worked in
            if !worked { Make.tell("That didn't print", "Check the printer in Settings, then try again.") }
        }
    }

    private func printTicked() {
        // Oldest first, so the stack comes out in order.
        let chosen = groups.filter { ticked.contains($0.number) && $0.layout != nil }.reversed()
        let each = manyCopies.indexOfSelectedItem + 1
        let total = chosen.count * each
        guard total > 0 else {
            Make.tell("Nothing to print", "These groups ended before their page was made. Print their photos one at a time.")
            return
        }
        if total > 10, !Make.confirm("Print \(total) sheets?", "That is \(chosen.count) groups, \(each) each.",
                                     yes: "Print \(total) Sheets") { return }
        for group in chosen {
            guard let page = group.layout else { continue }
            desk.print(page, group: group.number, what: "layout", copies: each) { _ in }
        }
        ticked = []
        show()
    }

    private func tickAll() {
        let numbers = shown.map(\.number)
        if numbers.allSatisfy(ticked.contains) { ticked.subtract(numbers) } else { ticked.formUnion(numbers) }
        show()
    }

    // MARK: - Layout

    private func buildLayout(in window: NSWindow) {
        guard let content = window.contentView else { return }
        search.placeholderString = "Group number"
        search.target = self
        search.action = #selector(searchChanged(_:))
        search.sendsSearchStringImmediately = true
        filter.addItems(withTitles: BacklogFilter.allCases.map(\.title))
        filter.target = self
        filter.action = #selector(searchChanged(_:))
        pictures.trackingMode = .selectOne
        pictures.target = self
        pictures.action = #selector(pictureChanged(_:))
        answer.trackingMode = .selectOne
        answer.segmentCount = SharingAnswer.allCases.count
        for (index, choice) in SharingAnswer.allCases.enumerated() { answer.setLabel(choice.rawValue, forSegment: index) }
        answer.setAccessibilityLabel("OK for social media and advertising")
        answer.target = self
        answer.action = #selector(answerChanged(_:))
        printButton = ActionButton("Print Page", isMain: true) { [weak self] in self?.printOne() }
        printManyButton = ActionButton("Print Ticked", isMain: true) { [weak self] in self?.printTicked() }
        selectAllButton = ActionButton("Tick All") { [weak self] in self?.tickAll() }
        let folderButton = ActionButton("Open Folder") { [weak self] in
            guard let self else { return }
            NSWorkspace.shared.open(self.desk.archive.session.folder)
        }
        grid.cards.dataSource = self
        grid.cards.delegate = self
        emptyLabel.alignment = .center

        let top = Make.row([search, filter, Make.spacer(), folderButton])
        let bottom = Make.row([selectAllButton, tickedLabel, Make.spacer(), manyCopies, printManyButton])
        let question = Make.label("OK for social media and advertising?", weight: .semibold)
        let agreed = Make.label("Yes means everyone agreed, with a parent answering for a child. The answer is saved inside "
                                + "each photo, and a yes also puts copies in the \"OK to post\" folder.", size: 11, isDim: true)
        details = Make.column([nameLabel, infoLabel, pictures, Make.row([copies, printButton]), question, answer, agreed])
        details.setCustomSpacing(18, after: details.arrangedSubviews[3])

        for view in [top, grid, emptyLabel, bigPicture, details, bottom] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        let gap: CGFloat = 16
        NSLayoutConstraint.activate([
            search.widthAnchor.constraint(equalToConstant: 180),
            top.topAnchor.constraint(equalTo: content.topAnchor, constant: gap),
            top.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: gap),
            top.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -gap),
            grid.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 10),
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 6),
            grid.trailingAnchor.constraint(equalTo: bigPicture.leadingAnchor, constant: -gap),
            grid.bottomAnchor.constraint(equalTo: bottom.topAnchor, constant: -10),
            emptyLabel.centerXAnchor.constraint(equalTo: grid.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: grid.centerYAnchor),
            emptyLabel.widthAnchor.constraint(lessThanOrEqualTo: grid.widthAnchor, constant: -40),
            bigPicture.topAnchor.constraint(equalTo: grid.topAnchor),
            bigPicture.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -gap),
            bigPicture.widthAnchor.constraint(equalToConstant: 320),
            bigPicture.bottomAnchor.constraint(equalTo: details.topAnchor, constant: -12),
            details.leadingAnchor.constraint(equalTo: bigPicture.leadingAnchor),
            details.widthAnchor.constraint(equalTo: bigPicture.widthAnchor),
            details.bottomAnchor.constraint(equalTo: bottom.topAnchor, constant: -gap),
            bottom.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: gap),
            bottom.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -gap),
            bottom.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -gap)
        ])
    }
}
