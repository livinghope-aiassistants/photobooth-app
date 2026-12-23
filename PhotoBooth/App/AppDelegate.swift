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
    private var stayAwake: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Automated tests start the app in the background. They don't need windows.
        if NSClassFromString("XCTestCase") != nil { return }

        NSApp.appearance = NSAppearance(named: .darkAqua)

        // Milestone 2 will create the real Canon camera here instead.
        let camera = SimulatedCameraProvider()
        let store = PhotoStore(folder: PhotoStore.defaultFolder(simulated: camera.isSimulated),
                               prefix: camera.isSimulated ? "SIM" : "TEST")
        let booth = BoothController(camera: camera, store: store)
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

        self.simulatedCamera = camera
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
