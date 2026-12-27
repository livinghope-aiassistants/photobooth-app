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
            alert.messageText = "Photo Booth can't make its photo folder"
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
        desk.onChange = redraw
        sequence.onGroupStart = { [weak self] in
            guard let self, let session = self.session else { return }
            self.library?.markInUse(session)
        }
        guestWindow.onTap = { [weak sequence] in sequence?.guestTapped() }
        guestWindow.onRetake = { [weak sequence] in sequence?.retake() }
        guestWindow.onExtraCopy = { [weak sequence] in sequence?.printExtra() }
        operatorWindow.onChooseBorder = { [weak self] in self?.chooseBorder() }
        operatorWindow.onRemoveBorder = { [weak self] in self?.removeBorder() }
        operatorWindow.onPrinterSetup = { [weak self] in
            self?.whilePaused { self?.printer?.setUp() }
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
        sequence?.sessionChanged(title: newSession.name == SessionLibrary.testName ? "Photo Booth" : newSession.name)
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

    // MARK: - Borders and printing

    private func chooseBorder() {
        guard let desk, let session, sequence?.isRunning == false else { return }
        whilePaused {
            let panel = NSOpenPanel()
            panel.message = "Choose a PNG with see-through areas where the photos go."
            panel.prompt = "Use This Border"
            panel.allowedContentTypes = [.png]
            guard panel.runModal() == .OK, let file = panel.url else { return }
            do {
                try desk.chooseBorder(file, for: session)
            } catch {
                showProblem("That border can't be used", error)
            }
        }
    }

    private func removeBorder() {
        guard let desk, let session, sequence?.isRunning == false else { return }
        do {
            try desk.removeBorder(for: session)
        } catch {
            showProblem("The border can't be removed", error)
        }
    }

    @objc private func printTestPage(_ sender: Any?) {
        guard let desk, let sequence, !desk.printTestPage(chosen: sequence.settings.photos) else { return }
        let alert = NSAlert()
        alert.messageText = "The test page didn't print"
        alert.informativeText = "Click Printer Setup and choose a printer first."
        alert.runModal()
    }

    // MARK: - A physical start button

    /// Many USB buttons and presenter remotes act like a keyboard and type a space.
    /// So the space bar starts a group, unless someone is typing.
    private func listenForStartKey() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let isPlainSpace = event.charactersIgnoringModifiers == " "
                && event.modifierFlags.intersection([.command, .option, .control]).isEmpty
            let isTyping = NSApp.modalWindow != nil || event.window?.firstResponder is NSText
            guard isPlainSpace, !isTyping else { return event }
            if !event.isARepeat { MainActor.assumeIsolated { self?.sequence?.start() } }
            // Returning nil stops the space from also pressing a button on screen.
            return nil
        }
    }

    // MARK: - Menus

    private func makeMenu() -> NSMenu {
        let bar = NSMenu()

        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Hide Photo Booth",
                        action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Quit Photo Booth",
                        action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem()
        appItem.submenu = appMenu
        bar.addItem(appItem)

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
