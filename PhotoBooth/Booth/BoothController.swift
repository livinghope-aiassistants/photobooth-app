import CoreGraphics
import Foundation
import ImageIO

/// What the big picture area on each screen should show.
enum BoothScreen {
    case live
    case photo(CGImage)
    case unavailable
}

/// Runs the booth: it listens to the camera, saves photos, and decides what both
/// screens show. Both windows read from here, so they can't disagree.
@MainActor
final class BoothController {

    struct Message: Equatable {
        let text: String
        let isError: Bool
    }

    struct SavedPhoto {
        let url: URL
        let preview: CGImage?
        let summary: String
    }

    enum ShotResult {
        /// The preview is nil if the photo saved but can't be shown.
        case saved(preview: CGImage?)
        case failed
    }

    /// Called for every live-view frame.
    var onFrame: ((CGImage) -> Void)?
    /// Called when anything else changes.
    var onChange: (() -> Void)?
    /// Called when a photo asked for with `capture(as:)` is saved or has failed.
    var onShot: ((Shot, ShotResult) -> Void)?
    /// Called when the camera connects or drops out.
    var onStatusChange: (() -> Void)?

    /// True while a group is having its photos taken. Photos that nobody asked for,
    /// such as one from the camera's own button, are then saved without interrupting.
    var groupIsRunning = false

    private(set) var status = CameraStatus.disconnected
    private(set) var screen = BoothScreen.unavailable
    private(set) var message = Message(text: "Starting up.", isError: false)
    private(set) var lastPhoto: SavedPhoto?
    private(set) var batteryPercent: Int?

    var isSimulated: Bool { camera.isSimulated }
    var canCapture: Bool { status.isConnected && gate.state == .ready }
    var isCapturing: Bool { gate.state == .capturing }
    var photosFolder: URL { store.folder }
    var framesPerSecond: Double { frameRate.rate(at: now) }

    private var camera: CameraProvider
    private var store: PhotoStore
    /// Extra words shown when the camera connects, such as why it is simulated.
    private var note: String?
    private let reviewSeconds: Double
    private let captureTimeoutSeconds: Double
    private let saveQueue = DispatchQueue(label: "photobooth.save", qos: .userInitiated)

    private var gate = CaptureGate()
    private var frameRate = FrameRateCounter()
    private var captureStarted: TimeInterval?
    /// The group photo we are waiting for, if this capture belongs to a group.
    private var expectedShot: Shot?
    /// Goes up whenever the booth moves on, so an old timer can tell it is out of date.
    private var step = 0

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    init(camera: CameraProvider, store: PhotoStore, note: String? = nil,
         reviewSeconds: Double = 4, captureTimeoutSeconds: Double = 15) {
        self.camera = camera
        self.store = store
        self.note = note
        self.reviewSeconds = reviewSeconds
        self.captureTimeoutSeconds = captureTimeoutSeconds
        camera.onEvent = { [weak self] event in self?.handle(event) }
    }

    // MARK: - Actions

    func connect() {
        camera.connect()
    }

    /// Changes to a different camera while the app is running.
    func use(_ newCamera: CameraProvider, store newStore: PhotoStore, note newNote: String?) {
        camera.disconnect()
        camera.onEvent = nil
        camera = newCamera
        use(newStore)
        note = newNote
        batteryPercent = nil
        newCamera.onEvent = { [weak self] event in self?.handle(event) }
        newCamera.connect()
    }

    /// Changes the folder that photos save into, for a different session.
    func use(_ newStore: PhotoStore) {
        store = newStore
        lastPhoto = nil
        onChange?()
    }

    func nextGroupNumber() -> Int {
        // Let any photo that is still being written finish first, so it is counted.
        saveQueue.sync {}
        return store.nextGroupNumber()
    }

    func shutDown() {
        camera.shutDown()
        // Wait for a photo that is still being written before the app closes.
        saveQueue.sync {}
    }

    /// Fires the camera once. Returns false if it can't take a photo right now.
    ///
    /// With a `shot`, the photo is named after its group, and it stays on screen
    /// until `finishReview` is called, because the group decides what comes next.
    @discardableResult
    func capture(as shot: Shot? = nil) -> Bool {
        guard status.isConnected, gate.beginCapture() else { return false }
        step += 1
        expectedShot = shot
        captureStarted = now
        message = Message(text: "Taking the photo.", isError: false)
        after(captureTimeoutSeconds) { booth in
            booth.finishCapture(error: "The camera did not send a photo. Check it, then try again.")
        }
        onChange?()
        camera.capturePhoto()
        return true
    }

    /// Takes a group's photo off the screen and goes back to live view.
    func finishReview() {
        if gate.state == .reviewing { returnToLive() }
    }

    // MARK: - Camera events

    private func handle(_ event: CameraEvent) {
        switch event {
        case .frame(let image):
            frameRate.recordFrame(at: now)
            onFrame?(image)
        case .batteryChanged(let percent):
            batteryPercent = percent
            onChange?()
        case .statusChanged(let newStatus):
            statusChanged(to: newStatus)
        case .photoCaptured(let photo):
            save(photo)
        case .captureFailed(let text):
            finishCapture(error: text)
        }
    }

    private func statusChanged(to newStatus: CameraStatus) {
        status = newStatus
        step += 1
        gate.reset()
        captureStarted = nil
        expectedShot = nil
        frameRate.reset()

        switch newStatus {
        case .connected(let name):
            screen = .live
            message = Message(text: ["\(name) is ready.", note].compactMap { $0 }.joined(separator: " "), isError: false)
        case .connecting:
            screen = .unavailable
            message = Message(text: "Looking for the camera.", isError: false)
        case .disconnected:
            screen = .unavailable
            message = Message(text: "The camera is disconnected. Click Connect to start.", isError: false)
        case .lost(let reason):
            screen = .unavailable
            message = Message(text: reason, isError: true)
        }
        onStatusChange?()
        onChange?()
    }

    /// Every photo that arrives is saved, even one we didn't ask for. With the
    /// Canon, that will include photos taken with the camera's own shutter button.
    private func save(_ photo: CapturedPhoto) {
        let started = captureStarted
        let shot = expectedShot
        expectedShot = nil
        captureStarted = nil
        let store = self.store
        saveQueue.async { [weak self] in
            let result = Result { try store.save(photo.data, fileExtension: photo.fileExtension, as: shot) }
            let preview = PhotoPreview.make(from: photo.data, maxPixels: 2048)
            let size = PhotoPreview.pixelSize(of: photo.data)
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    self?.finishedSaving(result, preview: preview, size: size,
                                         byteCount: photo.data.count, started: started, shot: shot)
                }
            }
        }
    }

    private func finishedSaving(_ result: Result<URL, Error>, preview: CGImage?,
                                size: (width: Int, height: Int)?, byteCount: Int,
                                started: TimeInterval?, shot: Shot?) {
        let isUnexpected = shot == nil && started == nil && (groupIsRunning || gate.state != .ready)

        switch result {
        case .failure(let error) where isUnexpected:
            message = Message(text: "An extra photo could not be saved: \(error.localizedDescription)", isError: true)
            onChange?()

        case .failure(let error):
            finishCapture(error: "The photo could not be saved: \(error.localizedDescription)", shot: shot)

        case .success(let url):
            var facts: [String] = []
            if let size { facts.append("\(size.width) x \(size.height) pixels") }
            facts.append(String(format: "%.1f MB", Double(byteCount) / 1_000_000))
            if let started { facts.append(String(format: "%.1f seconds from click", now - started)) }
            lastPhoto = SavedPhoto(url: url, preview: preview,
                                   summary: facts.joined(separator: "\n"))
            message = Message(text: "Saved \(url.lastPathComponent)", isError: false)
            if !["JPG", "JPEG"].contains(url.pathExtension.uppercased()) {
                message = Message(text: "Saved \(url.lastPathComponent). The camera is set to RAW. "
                    + "Set it to JPEG for faster photos.", isError: false)
            }

            // This photo is safe, and whatever the booth is doing carries on.
            if isUnexpected {
                onChange?()
                return
            }

            // If the camera dropped out meanwhile, the photo is safe but both
            // screens should keep showing that the booth is unavailable.
            if status.isConnected {
                step += 1
                gate.beginReview()
                if let preview { screen = .photo(preview) }
                if shot == nil { after(reviewSeconds) { booth in booth.returnToLive() } }
            }
            if let shot { onShot?(shot, .saved(preview: preview)) }
            onChange?()
        }
    }

    private func finishCapture(error text: String, shot: Shot? = nil) {
        let failed = shot ?? expectedShot
        message = Message(text: text, isError: true)
        captureStarted = nil
        expectedShot = nil
        returnToLive()
        if let failed { onShot?(failed, .failed) }
    }

    private func returnToLive() {
        step += 1
        gate.reset()
        screen = status.isConnected ? .live : .unavailable
        onChange?()
    }

    /// Runs `action` later, unless the booth has moved on by then.
    private func after(_ seconds: Double, _ action: @escaping @MainActor (BoothController) -> Void) {
        let expectedStep = step
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.step == expectedStep else { return }
                action(self)
            }
        }
    }
}
