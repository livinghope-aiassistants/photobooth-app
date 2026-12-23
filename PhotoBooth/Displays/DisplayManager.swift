import AppKit
import ColorSync

/// Keeps track of the connected screens and which one belongs to the guests.
@MainActor
final class DisplayManager {

    /// Called when the guest window may need to move, appear or hide.
    var onChange: (() -> Void)?
    weak var operatorWindow: NSWindow?

    private(set) var displays: [DisplayInfo] = []
    private(set) var placement = GuestPlacement.hidden(reason: "Checking screens.")
    private(set) var choice: GuestChoice
    private(set) var isGuestTurnedOn = true

    private let settings = UserDefaults.standard
    private let settingsKey = "guestDisplay"
    private let previewValue = "preview-window"
    private var observer: NSObjectProtocol?
    private var pendingUpdate: DispatchWorkItem?

    init() {
        // UserDefaults is a small notebook macOS keeps for each app, so the
        // choice is still there next time.
        switch settings.string(forKey: settingsKey) {
        case nil: choice = .automatic
        case previewValue: choice = .previewWindow
        case let id?: choice = .display(id: id)
        }
    }

    /// The screen the guest window should fill, if there is one.
    var guestScreen: NSScreen? {
        guard case .fullScreen(let id) = placement else { return nil }
        return screen(withID: id)
    }

    var canSwap: Bool {
        guestScreen != nil && operatorWindow?.screen != nil
    }

    func start() {
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.screensChanged() }
            }
        update()
    }

    func choose(_ newChoice: GuestChoice) {
        choice = newChoice
        saveChoice()
        isGuestTurnedOn = true
        update()
    }

    func toggleGuest() {
        isGuestTurnedOn.toggle()
        update()
    }

    /// The operator and the guests trade screens.
    func swap() {
        guard let oldGuestScreen = guestScreen,
              let operatorWindow,
              let operatorScreen = operatorWindow.screen else { return }
        choice = .display(id: DisplayManager.stableID(of: operatorScreen))
        saveChoice()
        move(operatorWindow, to: oldGuestScreen)
        update()
    }

    // MARK: - Private

    /// macOS sends several messages while a screen is being plugged in, so wait
    /// for them to settle and then react once.
    private func screensChanged() {
        pendingUpdate?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.update() }
        }
        pendingUpdate = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    private func update() {
        displays = NSScreen.screens.map {
            DisplayInfo(id: DisplayManager.stableID(of: $0), name: $0.localizedName)
        }
        placement = GuestPlacementRules.placement(
            displays: displays, isMirrored: DisplayManager.areScreensMirrored(),
            choice: choice, isTurnedOn: isGuestTurnedOn)

        // Remember a screen that was picked automatically. Otherwise, unplugging it
        // would open a guest window on top of the operator's controls.
        if choice == .automatic, case .fullScreen(let id) = placement {
            choice = .display(id: id)
            saveChoice()
        }

        keepOperatorOffGuestScreen()
        onChange?()
    }

    private func keepOperatorOffGuestScreen() {
        guard let guestScreen, let operatorWindow, let current = operatorWindow.screen,
              DisplayManager.stableID(of: current) == DisplayManager.stableID(of: guestScreen),
              let other = NSScreen.screens.first(where: {
                  DisplayManager.stableID(of: $0) != DisplayManager.stableID(of: guestScreen)
              })
        else { return }
        move(operatorWindow, to: other)
    }

    private func move(_ window: NSWindow, to screen: NSScreen) {
        let area = screen.visibleFrame
        let size = NSSize(width: min(window.frame.width, area.width),
                          height: min(window.frame.height, area.height))
        let origin = NSPoint(x: area.midX - size.width / 2, y: area.midY - size.height / 2)
        window.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    private func saveChoice() {
        switch choice {
        case .automatic: settings.removeObject(forKey: settingsKey)
        case .previewWindow: settings.set(previewValue, forKey: settingsKey)
        case .display(let id): settings.set(id, forKey: settingsKey)
        }
    }

    private func screen(withID id: String) -> NSScreen? {
        NSScreen.screens.first { DisplayManager.stableID(of: $0) == id }
    }

    private static func displayNumber(of screen: NSScreen) -> CGDirectDisplayID {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        return (screen.deviceDescription[key] as? NSNumber)?.uint32Value ?? 0
    }

    /// The display number can change when a cable is replugged, so ask macOS for
    /// the screen's permanent ID instead.
    private static func stableID(of screen: NSScreen) -> String {
        let number = displayNumber(of: screen)
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue(),
              let text = CFUUIDCreateString(nil, uuid) else {
            return "display-\(number)"
        }
        return text as String
    }

    private static func areScreensMirrored() -> Bool {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count) == .success else { return false }
        return ids.prefix(Int(count)).contains { CGDisplayIsInMirrorSet($0) != 0 }
    }
}
