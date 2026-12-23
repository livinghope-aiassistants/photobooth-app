import AppKit

/// Builds the pieces of the app and connects them to each other.
///
/// Think of it as the stage manager: it does no photography itself, but it makes
/// sure the camera, the two screens and the photo folder are talking.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {

    private var booth: BoothController?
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
        let booth = BoothController(camera: camera, store: makeStore(for: camera), note: note)
        let displays = DisplayManager()
        let operatorWindow = OperatorWindowController(booth: booth, displays: displays)
        let guestWindow = GuestWindowController()

        booth.onFrame = { [weak operatorWindow, weak guestWindow] image in
            operatorWindow?.showFrame(image)
            guestWindow?.showFrame(image)
        }
        booth.onChange = { [weak operatorWindow, weak guestWindow, weak booth] in
            guard let booth else { return }
            operatorWindow?.refresh()
            guestWindow?.show(booth.screen)
        }
        displays.operatorWindow = operatorWindow.window
        displays.onChange = { [weak operatorWindow, weak guestWindow, weak displays] in
            guard let displays else { return }
            guestWindow?.apply(displays.placement, screen: displays.guestScreen)
            operatorWindow?.refresh()
        }

        self.booth = booth
        self.displays = displays
        self.operatorWindow = operatorWindow
        self.guestWindow = guestWindow

        NSApp.mainMenu = makeMenu()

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

    private func makeStore(for camera: CameraProvider) -> PhotoStore {
        PhotoStore(folder: PhotoStore.defaultFolder(simulated: camera.isSimulated),
                   prefix: camera.isSimulated ? "SIM" : "TEST")
    }

    @objc private func useCanon(_ sender: Any?) {
        guard let booth, booth.isSimulated else { return }
        do {
            let camera = CanonCameraProvider(sdk: try canonLibrary())
            simulatedCamera = nil
            booth.use(camera, store: makeStore(for: camera), note: nil)
        } catch {
            let alert = NSAlert()
            alert.messageText = "The Canon camera can't be used yet"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    @objc private func useSimulated(_ sender: Any?) {
        guard let booth, !booth.isSimulated else { return }
        let camera = makeSimulatedCamera()
        booth.use(camera, store: makeStore(for: camera), note: nil)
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
