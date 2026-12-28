import AppKit
import UniformTypeIdentifiers

/// Builds the pieces of the app and connects them to each other.
///
/// Think of it as the stage manager: it does no photography itself, but it makes
/// sure the camera, the two screens and the photo folder are talking.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {

    private var booth: BoothController?
    private var sequence: GroupSequence?
    private var printer: MacPrinter?
    private var desk: PrintDesk?
    private var backlog: BacklogWindowController?
    private var settingsWindow: SettingsWindowController?
    private let updater = Updater()
    private var borderMaker: BorderMakerWindowController?
    /// Real and pretend sessions share one set of borders.
    private let borders = BorderLibrary(folder: SessionLibrary.defaultRoot(simulated: false).appendingPathComponent("Borders"))
    private var library: SessionLibrary?
    private var session: BoothSession?
    private var keyMonitor: Any?
    private var displays: DisplayManager?
    private var operatorWindow: OperatorWindowController?
    private var guestWindow: GuestWindowController?
    private var simulatedCamera: SimulatedCameraProvider?
    private var loadedLibrary: CanonLibrary?
    private var stayAwake: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Automated tests start the app in the background. They don't need windows.
        if NSClassFromString("XCTestCase") != nil { return }

        // Older versions were called PhotoBooth. After updating from one, give the
        // app its new name in Applications, then open it again from there.
        if AppSwapper.takeNewName(Bundle.main.bundleURL) { return Updater.reopen(AppSwapper.named(Bundle.main.bundleURL)) }

        NSApp.appearance = NSAppearance(named: .darkAqua)

        // Use the real camera if Canon's SDK is on this Mac. If it isn't, use the
        // simulated one and say why, so nobody mistakes it for the real thing.
        let camera: CameraProvider
        var note: String?
        do {
            camera = CanonCameraProvider(sdk: try canonLibrary())
        } catch {
            camera = makeSimulatedCamera()
            note = error.localizedDescription
        }
        let library = SessionLibrary(root: SessionLibrary.defaultRoot(simulated: camera.isSimulated))
        let session: BoothSession
        do {
            session = try library.openLastOrTest()
        } catch {
            // Without a folder there is nowhere to keep photos, so don't pretend.
            let alert = NSAlert()
            alert.messageText = "OnThree can't make its photo folder"
            alert.informativeText = "\(library.root.path)\n\n\(error.localizedDescription)"
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        let booth = BoothController(camera: camera, store: PhotoStore(folder: session.photosFolder), note: note)
        let printer = MacPrinter()
        let desk = PrintDesk(printer: printer, session: session)
        let sequence = GroupSequence(booth: booth, settings: BoothSettings(from: .standard), printMaker: desk)
        let displays = DisplayManager()
        let operatorWindow = OperatorWindowController(booth: booth, sequence: sequence, desk: desk, displays: displays)
        let guestWindow = GuestWindowController()

        booth.onFrame = { [weak operatorWindow, weak guestWindow] image in
            operatorWindow?.showFrame(image)
            guestWindow?.showFrame(image)
        }
        let redraw = { [weak operatorWindow, weak guestWindow, weak sequence] in
            guard let sequence else { return }
            operatorWindow?.refresh()
            guestWindow?.show(sequence.scene)
        }
        booth.onChange = redraw
        sequence.onChange = redraw
        desk.onChange = { [weak self] in
            redraw()
            self?.settingsWindow?.refresh()
        }
        desk.onArchiveChange = { [weak self] in self?.backlog?.reload() }
        sequence.onGroupStart = { [weak self] in
            guard let self, let session = self.session else { return }
            self.library?.markInUse(session)
        }
        sequence.onGroupEnd = { [weak desk] group in desk?.applyAnswer(group: group) }
        desk.groupInProgress = { [weak sequence] in sequence?.groupInProgress }
        guestWindow.onTap = { [weak sequence] in sequence?.guestTapped() }
        guestWindow.onRetake = { [weak sequence] in sequence?.retake() }
        guestWindow.onExtraCopy = { [weak sequence] in sequence?.printExtra() }
        operatorWindow.onUseBorder = { [weak self] file in self?.useBorder(file) }
        operatorWindow.onAddBorder = { [weak self] in self?.addBorders() }
        operatorWindow.onOpenBacklog = { [weak self] in self?.openBacklog(nil) }
        operatorWindow.onOpenSettings = { [weak self] in self?.openSettings(nil) }
        operatorWindow.onInstallUpdate = { [weak self] in self?.installUpdate() }
        updater.onChange = { [weak self] in
            guard let self else { return }
            self.operatorWindow?.showUpdate(self.updater.available)
            self.settingsWindow?.refresh()
        }
        operatorWindow.onChooseSession = { [weak self] chosen in self?.open(named: chosen.folderName) }
        operatorWindow.onNewSession = { [weak self] in self?.askForNewSession() }
        displays.operatorWindow = operatorWindow.window
        displays.onChange = { [weak operatorWindow, weak guestWindow, weak displays] in
            guard let displays else { return }
            guestWindow?.apply(displays.placement, screen: displays.guestScreen)
            operatorWindow?.refresh()
        }

        self.booth = booth
        self.sequence = sequence
        self.library = library
        self.printer = printer
        self.desk = desk
        self.displays = displays
        self.operatorWindow = operatorWindow
        self.guestWindow = guestWindow

        NSApp.mainMenu = makeMenu()
        show(session)
        listenForStartKey()

        // Stop the Mac and its screens from going to sleep while the booth is open.
        stayAwake = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleDisplaySleepDisabled],
            reason: "The photo booth is open")

        operatorWindow.showWindow(nil)
        displays.start()
        booth.connect()
        updater.startChecking()
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        booth?.shutDown()
        if let stayAwake { ProcessInfo.processInfo.endActivity(stayAwake) }
    }

    // MARK: - Choosing a camera

    /// Canon's SDK is only loaded once, even if you switch cameras back and forth.
    private func canonLibrary() throws -> CanonLibrary {
        if let loadedLibrary { return loadedLibrary }
        let library = try CanonLibrary.load()
        loadedLibrary = library
        return library
    }

    private func makeSimulatedCamera() -> SimulatedCameraProvider {
        let camera = SimulatedCameraProvider()
        simulatedCamera = camera
        return camera
    }

    /// Switches cameras. The session keeps its name, but pretend photos and real
    /// photos live in different places, so it needs a folder in the other one.
    private func switchTo(_ camera: CameraProvider) throws {
        guard let booth, let session else { return }
        let newLibrary = SessionLibrary(root: SessionLibrary.defaultRoot(simulated: camera.isSimulated))
        let newSession = try newLibrary.open(folderNamed: session.folderName)
        library = newLibrary
        sequence?.startOver()
        booth.use(camera, store: PhotoStore(folder: newSession.photosFolder), note: nil)
        show(newSession)
    }

    private func showProblem(_ title: String, _ error: Error) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }

    @objc private func useCanon(_ sender: Any?) {
        guard let booth, booth.isSimulated else { return }
        do {
            try switchTo(CanonCameraProvider(sdk: try canonLibrary()))
            simulatedCamera = nil
        } catch {
            showProblem("The Canon camera can't be used yet", error)
        }
    }

    /// Lets you point to Canon's SDK in any of the forms it comes in, then switches
    /// to the Canon right away.
    private func chooseCanon() {
        guard sequence?.isRunning == false else {
            Make.tell("A group is having photos taken", "Wait for them to finish, then try again.")
            return
        }
        let panel = NSOpenPanel()
        panel.message = "Choose Canon's zip file, the Macintosh disk image or the EDSDK folder."
        panel.prompt = "Choose"
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        guard panel.runModal() == .OK, let choice = panel.url else { return }
        Task {
            do {
                // Opening the disk image takes a few seconds, so don't freeze the screens.
                try await Task.detached { try CanonInstaller.install(from: choice) }.value
            } catch {
                showProblem("That isn't Canon's SDK", error)
                return
            }
            if loadedLibrary != nil {
                Make.tell("Canon's SDK was replaced", "Quit OnThree and open it again to use the new copy.")
            } else if sequence?.isRunning == false {
                useCanon(nil)
                if booth?.isSimulated == false {
                    Make.tell("The Canon is set up", "Connect the camera by USB and turn it on. The app finds it by itself.")
                }
            }
            settingsWindow?.refresh()
        }
    }

    @objc private func useSimulated(_ sender: Any?) {
        guard let booth, !booth.isSimulated else { return }
        do {
            try switchTo(makeSimulatedCamera())
        } catch {
            simulatedCamera = nil
            showProblem("The simulated camera can't be used", error)
        }
    }

    // MARK: - Sessions

    /// Points everything at a session: the folder, the group numbers and both screens.
    private func show(_ newSession: BoothSession) {
        guard let library else { return }
        session = newSession
        desk?.use(newSession)
        operatorWindow?.showSessions(library.all(), current: newSession)
        refreshBorders()
        sequence?.sessionChanged(title: newSession.name == SessionLibrary.testName ? "OnThree" : newSession.name)
    }

    private func open(named folderName: String) {
        guard let library, let booth else { return }
        do {
            let opened = try library.open(folderNamed: folderName)
            booth.use(PhotoStore(folder: opened.photosFolder))
            show(opened)
        } catch {
            showProblem("That session can't be opened", error)
            // Put the menu back to the session that is still open.
            if let session { operatorWindow?.showSessions(library.all(), current: session) }
        }
    }

    private func askForNewSession() {
        guard sequence?.isRunning == false else { return }
        whilePaused { makeNewSession() }
    }

    /// Keeps guests from starting a group while you are in the middle of something.
    private func whilePaused(_ work: () -> Void) {
        let wasPaused = sequence?.isPaused ?? false
        sequence?.pause()
        work()
        if !wasPaused { sequence?.resume() }
    }

    private func makeNewSession() {
        guard let library else { return }
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.placeholderString = "Spring Banquet"
        let alert = NSAlert()
        alert.messageText = "New session"
        alert.informativeText = "Guests will see this name. Photos will save in Pictures > "
            + "\(library.root.lastPathComponent), in a folder with today's date and this name."
        alert.accessoryView = field
        alert.addButton(withTitle: "Create Session")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        do {
            open(named: try library.create(name: name).folderName)
        } catch {
            showProblem("The session folder can't be made", error)
        }
    }

    // MARK: - The other windows

    @objc private func openBacklog(_ sender: Any?) {
        guard let desk else { return }
        let window = backlog ?? BacklogWindowController(desk: desk)
        backlog = window
        window.open()
    }

    @objc private func openSettings(_ sender: Any?) {
        settings()?.open()
    }

    private func settings() -> SettingsWindowController? {
        guard let desk else { return nil }
        if let settingsWindow { return settingsWindow }
        let window = SettingsWindowController(library: borders, desk: desk, updater: updater)
        window.onInstallUpdate = { [weak self] in self?.installUpdate() }
        window.onAddBorder = { [weak self] in self?.addBorders() }
        window.onMakeBorder = { [weak self] in self?.openBorderMaker() }
        window.onUseBorder = { [weak self] file in self?.useBorder(file) }
        window.onPrinterSetup = { [weak self] in self?.whilePaused { self?.printer?.setUp() } }
        window.boothSettings = { [weak self] in self?.sequence?.settings ?? BoothSettings() }
        window.onBoothSettings = { [weak self] settings in
            self?.sequence?.settings = settings
            settings.save(to: .standard)
        }
        window.onChooseCanon = { [weak self] in self?.chooseCanon() }
        window.cameraStatus = { [weak self] in
            guard let booth = self?.booth else { return "" }
            if !booth.isSimulated { return "Using the Canon." }
            return CanonLibrary.isInstalled ? "Canon's SDK is here, but the simulated camera is on."
                : "Canon's SDK isn't set up yet, so the simulated camera is on."
        }
        window.onStripSetup = { [weak self] in self?.whilePaused { self?.printer?.setUp(forStrips: true) } }
        window.onForgetStripSetup = { [weak self] in self?.printer?.forgetStripSettings() }
        window.hasStripSetup = { [weak self] in self?.printer?.hasStripSettings ?? false }
        window.refresh()
        window.onTestPage = { [weak self] in self?.printTestPage(nil) }
        settingsWindow = window
        return window
    }

    private func openBorderMaker() {
        let window = borderMaker ?? BorderMakerWindowController()
        window.onNeedKey = { [weak self] in
            Make.tell("Making borders in the app needs an OpenAI key",
                      "Add one in Settings > ChatGPT. Or click Use ChatGPT Website to use your normal ChatGPT account.")
            self?.settings()?.open(.chatGPT)
        }
        window.onAddBorder = { [weak self] in self?.addBorders() }
        window.onKeep = { [weak self] border, name in self?.keepBorder(border, name: name) }
        borderMaker = window
        window.open()
    }

    // MARK: - Updates

    @objc private func checkForUpdates(_ sender: Any?) {
        settings()?.open(.updates)
        Task { await updater.check() }
    }

    private func installUpdate() {
        guard let release = updater.available, let sequence else { return }
        guard !sequence.isRunning else {
            Make.tell("A group is having photos taken", "Wait for them to finish, then update.")
            return
        }
        let notes = release.notes.isEmpty ? "" : "What's new: \(release.notes.prefix(400))\n\n"
        guard Make.confirm("Install version \(release.number)?",
                           notes + "The booth pauses, closes and opens again by itself. Your photos and settings stay as they are.",
                           yes: "Install and Reopen") else { return }
        // A guest could have started a group while the question was open.
        guard !sequence.isRunning else { return installUpdate() }
        let wasPaused = sequence.isPaused
        sequence.pause()
        Task {
            do {
                try await updater.install(release)
                Updater.reopen()
            } catch {
                if !wasPaused { sequence.resume() }
                showProblem("The update didn't install", error)
            }
        }
    }

    // MARK: - Borders

    private func refreshBorders() {
        guard let session else { return }
        operatorWindow?.showBorders(borders.all(), current: borders.match(for: session.borderFile))
        settingsWindow?.reload()
    }

    /// Uses a border for this session. Nil means none.
    private func useBorder(_ file: URL?) {
        guard let desk, let session else { return }
        guard sequence?.isRunning == false else {
            Make.tell("A group is having photos taken", "Wait for them to finish, then choose the border again.")
            return
        }
        do {
            if let file { try desk.chooseBorder(file, for: session) } else { try desk.removeBorder(for: session) }
        } catch {
            showProblem("That border can't be used", error)
        }
        refreshBorders()
    }

    /// Adds one or more pictures to the library. The last one goes to work right away.
    private func addBorders() {
        let panel = NSOpenPanel()
        panel.message = "Choose a border. If it has no see-through photo spots, the app will cut them for you."
        panel.prompt = "Add"
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for file in panel.urls {
            do {
                let data = try Data(contentsOf: file)
                guard let border = try readyBorder(from: data, name: file.lastPathComponent) else { continue }
                keepBorder(border, name: BorderLibrary.name(of: file))
            } catch {
                showProblem("\(file.lastPathComponent) can't be used as a border", error)
            }
        }
    }

    /// Returns a border that is ready to use, cutting photo spots if it needs them.
    /// Nil means you clicked Cancel.
    private func readyBorder(from data: Data, name: String) throws -> Data? {
        do {
            _ = try PrintLayout.border(from: data)
            return data
        } catch BorderProblem.noWindows, BorderProblem.wrongShape {
            let picture = try BorderCutter.picture(from: data)
            guard let spots = askForSpots(picture, name: name) else { return nil }
            return try BorderCutter.cut(picture, spots: spots)
        }
    }

    private func askForSpots(_ picture: CGImage, name: String) -> PhotoSpots? {
        let menu = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 280, height: 26))
        menu.addItems(withTitles: PhotoSpots.allCases.map(\.title))
        // Suggest the plan whose page is closest to the picture's shape.
        let shape = Double(picture.width) / Double(picture.height)
        func difference(_ spots: PhotoSpots) -> Double { abs(log(Double(spots.page.width) / Double(spots.page.height) / shape)) }
        let closest = PhotoSpots.allCases.min { difference($0) < difference($1) } ?? .stripOfThree
        menu.selectItem(at: closest.rawValue)

        let alert = NSAlert()
        alert.messageText = "Where should the photos go?"
        alert.informativeText = "\(name) doesn't have photo spots the app can use as it is. Choose a plan, and the app "
            + "will fit the picture to the page and cut the spots out. Your original file won't change."
        alert.accessoryView = menu
        alert.addButton(withTitle: "Cut Out Photo Spots")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return PhotoSpots(rawValue: menu.indexOfSelectedItem)
    }

    private func keepBorder(_ border: Data, name: String) {
        do {
            let file = try borders.add(border, name: name)
            // During a group, only add it. You can choose it from the menu afterward.
            if sequence?.isRunning == false { useBorder(file) } else { refreshBorders() }
        } catch {
            showProblem("The border couldn't be saved", error)
        }
    }

    @objc private func printTestPage(_ sender: Any?) {
        guard let desk, let sequence, !desk.printTestPage(chosen: sequence.settings.photos) else { return }
        Make.tell("The test page didn't print", "Choose a printer in Settings > Printer first.")
    }

    // MARK: - A physical start button

    /// Many USB buttons and presenter remotes act like a keyboard and type a space.
    /// So the space bar starts a group, unless someone is typing.
    private func listenForStartKey() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let isPlainSpace = event.charactersIgnoringModifiers == " "
                && event.modifierFlags.intersection([.command, .option, .control]).isEmpty
            let isTyping = NSApp.modalWindow != nil || event.window?.firstResponder is NSText
            // In the backlog and settings, the space bar should work the normal way.
            let isToolWindow = event.window?.identifier?.rawValue == "tool"
            guard isPlainSpace, !isTyping, !isToolWindow else { return event }
            if !event.isARepeat { MainActor.assumeIsolated { self?.sequence?.startKeyPressed() } }
            // Returning nil stops the space from also pressing a button on screen.
            return nil
        }
    }

    // MARK: - Menus

    private func makeMenu() -> NSMenu {
        let bar = NSMenu()

        let appMenu = NSMenu()
        let settingsItem = appMenu.addItem(withTitle: "Settings...", action: #selector(openSettings(_:)), keyEquivalent: ",")
        settingsItem.target = self
        let updateItem = appMenu.addItem(withTitle: "Check for Updates...", action: #selector(checkForUpdates(_:)), keyEquivalent: "")
        updateItem.target = self
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Hide OnThree",
                        action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Quit OnThree",
                        action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem()
        appItem.submenu = appMenu
        bar.addItem(appItem)

        // Without this menu, Command + V and its friends would do nothing.
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let editItem = NSMenuItem()
        editItem.submenu = editMenu
        bar.addItem(editItem)

        let photosMenu = NSMenu(title: "Photos")
        let backlogItem = photosMenu.addItem(withTitle: "Photo Backlog", action: #selector(openBacklog(_:)), keyEquivalent: "b")
        backlogItem.target = self
        let photosItem = NSMenuItem()
        photosItem.submenu = photosMenu
        bar.addItem(photosItem)

        let cameraMenu = NSMenu(title: "Camera")
        let canon = cameraMenu.addItem(withTitle: "Use Canon Camera",
                                       action: #selector(useCanon(_:)), keyEquivalent: "")
        canon.target = self
        let simulated = cameraMenu.addItem(withTitle: "Use Simulated Camera",
                                           action: #selector(useSimulated(_:)), keyEquivalent: "")
        simulated.target = self
        let cameraItem = NSMenuItem()
        cameraItem.submenu = cameraMenu
        bar.addItem(cameraItem)

        // This menu pretends to pull out the cable, so recovery can be tested
        // without a camera.
        let testMenu = NSMenu(title: "Testing")
        let unplug = testMenu.addItem(withTitle: "Unplug Simulated Camera",
                                      action: #selector(unplugCamera(_:)), keyEquivalent: "")
        unplug.target = self
        let plugIn = testMenu.addItem(withTitle: "Plug Simulated Camera Back In",
                                      action: #selector(plugInCamera(_:)), keyEquivalent: "")
        plugIn.target = self
        let page = testMenu.addItem(withTitle: "Print Test Page",
                                    action: #selector(printTestPage(_:)), keyEquivalent: "")
        page.target = self
        let testItem = NSMenuItem()
        testItem.submenu = testMenu
        bar.addItem(testItem)

        return bar
    }

    @objc private func unplugCamera(_ sender: Any?) {
        simulatedCamera?.simulateUnplug()
    }

    @objc private func plugInCamera(_ sender: Any?) {
        simulatedCamera?.simulatePlugIn()
    }
}
