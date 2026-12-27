import AppKit

/// Describe a border, and ChatGPT's picture model draws it.
@MainActor
final class BorderMakerWindowController: NSWindowController, NSWindowDelegate {

    /// Called with a finished border and its name.
    var onKeep: ((Data, String) -> Void)?
    var onNeedKey: (() -> Void)?
    var onAddBorder: (() -> Void)?

    private let keys: KeyKeeper
    private let service: ImageService
    /// The request in progress. Closing the window cancels it.
    private var task: Task<Void, Never>?
    private var border: Data?

    private let plan = NSPopUpButton()
    private let look = NSTextView(frame: NSRect(x: 0, y: 0, width: 330, height: 120))
    private let words = NSTextField()
    private let nameField = NSTextField()
    private let preview = PictureView()
    private let status = Make.label("", isDim: true)
    private let spinner = NSProgressIndicator()
    private var makeButton = NSButton()
    private var keepButton = NSButton()

    init(keys: KeyKeeper = KeyKeeper(), service: ImageService = ImageService()) {
        self.keys = keys
        self.service = service
        let window = Make.window("Make a Border", width: 860, height: 600, smallest: NSSize(width: 780, height: 560))
        super.init(window: window)
        window.delegate = self
        buildLayout(in: window)
        window.setContentSize(NSSize(width: 860, height: 600))
        window.center()
        showPlan()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("BorderMakerWindowController is only created in code")
    }

    func open() {
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(look)
    }

    func windowWillClose(_ notification: Notification) {
        task?.cancel()
        finishWorking()
    }

    private var spots: PhotoSpots { PhotoSpots(rawValue: max(plan.indexOfSelectedItem, 0)) ?? .stripOfThree }
    private var prompt: String { BorderPrompt.make(look: look.string, words: words.stringValue, spots: spots) }

    private var hasDescription: Bool {
        if !look.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        status.stringValue = "First, describe what the border should look like."
        window?.makeFirstResponder(look)
        return false
    }

    /// Shows the empty plan, so you can see where the photos go.
    @objc private func showPlan() {
        border = nil
        keepButton.isEnabled = false
        guard let guide = try? BorderCutter.guidePicture(for: spots), let picture = try? BorderCutter.picture(from: guide),
              let cut = try? BorderCutter.cut(picture, spots: spots), let layout = try? PrintLayout.border(from: cut)
        else { return }
        preview.image = PrintDesk.sample(layout)
        status.stringValue = "The gray is what ChatGPT will design. The people are only examples."
    }

    // MARK: - Making one in the app

    private func make() {
        guard task == nil, hasDescription else { return }
        guard let key = keys.read() else {
            onNeedKey?()
            return
        }
        let spots = self.spots
        let prompt = self.prompt
        makeButton.isEnabled = false
        keepButton.isEnabled = false
        plan.isEnabled = false
        spinner.startAnimation(nil)
        status.stringValue = "ChatGPT is drawing. This can take a couple of minutes."

        task = Task { [weak self, service] in
            do {
                let guide = try BorderCutter.guidePicture(for: spots)
                let art = try await service.makeArt(prompt: prompt, guide: guide, spots: spots, key: key)
                try Task.checkCancellation()
                let border = try BorderCutter.cut(try BorderCutter.picture(from: art), spots: spots)
                self?.show(border)
            } catch is CancellationError {
                // The window was closed.
            } catch {
                self?.status.stringValue = error.localizedDescription
            }
            self?.finishWorking()
        }
    }

    private func finishWorking() {
        task = nil
        spinner.stopAnimation(nil)
        makeButton.isEnabled = true
        plan.isEnabled = true
        keepButton.isEnabled = border != nil
    }

    private func show(_ made: Data) {
        guard let layout = try? PrintLayout.border(from: made) else { return }
        border = made
        preview.image = PrintDesk.sample(layout)
        nameField.stringValue = BorderPrompt.suggestedName(look: look.string, words: words.stringValue)
        makeButton.title = "Try Again"
        status.stringValue = words.stringValue.isEmpty
            ? "Like it? Keep it, or change the description and try again."
            : "Check the spelling before you keep it. AI pictures sometimes get letters wrong."
    }

    private func keep() {
        guard let border else { return }
        onKeep?(border, nameField.stringValue)
        window?.close()
        look.string = ""
        words.stringValue = ""
        nameField.stringValue = ""
        makeButton.title = "Make Border"
        showPlan()
    }

    // MARK: - Using the ChatGPT website

    /// No key needed. The prompt is copied, and the layout guide is ready to drag in.
    private func useWebsite() {
        guard hasDescription else { return }
        do {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Photo Booth")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("Layout guide.png")
            try BorderCutter.guidePicture(for: spots).write(to: file, options: .atomic)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(prompt, forType: .string)

            guard Make.confirm("Your prompt is copied", """
                1. ChatGPT opens in your browser. Press Command + V to paste.
                2. Drag in "Layout guide.png" from the Finder window that opens, then send.
                3. Save the picture ChatGPT makes.
                4. Come back, click Add Border and choose it. Pick "\(spots.title)" and the app cuts out the photo spots.
                """, yes: "Open ChatGPT") else { return }
            NSWorkspace.shared.activateFileViewerSelecting([file])
            if let address = URL(string: "https://chatgpt.com/") { NSWorkspace.shared.open(address) }
        } catch {
            Make.tell("The layout guide couldn't be made", error.localizedDescription)
        }
    }

    // MARK: - Layout

    private func buildLayout(in window: NSWindow) {
        guard let content = window.contentView else { return }
        plan.addItems(withTitles: PhotoSpots.allCases.map(\.title))
        plan.target = self
        plan.action = #selector(showPlan)
        look.isRichText = false
        look.font = .systemFont(ofSize: 14)
        look.textContainerInset = NSSize(width: 6, height: 8)
        look.isVerticallyResizable = true
        look.autoresizingMask = [.width]
        look.textContainer?.widthTracksTextView = true
        let scroll = NSScrollView()
        scroll.documentView = look
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        words.placeholderString = "Spring Banquet 2027 (leave empty for no words)"
        words.lineBreakMode = .byTruncatingTail
        nameField.placeholderString = "Name for this border"
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        makeButton = ActionButton("Make Border", isMain: true) { [weak self] in self?.make() }
        let website = ActionButton("Use ChatGPT Website") { [weak self] in self?.useWebsite() }
        let add = ActionButton("Add Border") { [weak self] in self?.onAddBorder?() }
        keepButton = ActionButton("Keep Border", isMain: true) { [weak self] in self?.keep() }

        let left = Make.column([
            Make.label("Photo spots", weight: .semibold), plan,
            Make.label("What should it look like?", weight: .semibold), scroll,
            Make.label("Example: watercolor evergreen branches and small gold stars on deep green", size: 11, isDim: true),
            Make.label("What should it say?", weight: .semibold), words,
            Make.row([makeButton, spinner]), status,
            Make.label("No OpenAI key? Use your normal ChatGPT account instead:", size: 11, isDim: true),
            Make.row([website, add])
        ], spacing: 8)
        for index in [1, 4, 6, 8] { left.setCustomSpacing(16, after: left.arrangedSubviews[index]) }
        let keepRow = Make.row([nameField, keepButton])
        for view in [left, preview, keepRow] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        let gap: CGFloat = 18
        NSLayoutConstraint.activate([
            left.topAnchor.constraint(equalTo: content.topAnchor, constant: gap),
            left.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: gap),
            left.widthAnchor.constraint(equalToConstant: 340),
            left.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -gap),
            scroll.widthAnchor.constraint(equalTo: left.widthAnchor),
            scroll.heightAnchor.constraint(equalToConstant: 120),
            words.widthAnchor.constraint(equalTo: left.widthAnchor),
            status.widthAnchor.constraint(equalTo: left.widthAnchor),
            preview.topAnchor.constraint(equalTo: content.topAnchor, constant: gap),
            preview.leadingAnchor.constraint(equalTo: left.trailingAnchor, constant: gap),
            preview.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -gap),
            preview.bottomAnchor.constraint(equalTo: keepRow.topAnchor, constant: -12),
            keepRow.leadingAnchor.constraint(equalTo: preview.leadingAnchor),
            keepRow.trailingAnchor.constraint(equalTo: preview.trailingAnchor),
            keepRow.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -gap)
        ])
    }
}
