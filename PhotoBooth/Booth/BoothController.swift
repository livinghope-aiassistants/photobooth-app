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

    /// Called for every live-view frame.
    var onFrame: ((CGImage) -> Void)?
    /// Called when anything else changes.
    var onChange: (() -> Void)?

    private(set) var status = CameraStatus.disconnected
    private(set) var screen = BoothScreen.unavailable
    private(set) var message = Message(text: "Starting up.", isError: false)
    private(set) var lastPhoto: SavedPhoto?
    private(set) var batteryPercent: Int?

    var isSimulated: Bool { camera.isSimulated }
    var canCapture: Bool { status.isConnected && gate.state == .ready }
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
        store = newStore
        note = newNote
        batteryPercent = nil
        newCamera.onEvent = { [weak self] event in self?.handle(event) }
        newCamera.connect()
    }

    func shutDown() {
        camera.shutDown()
        // Wait for a photo that is still being written before the app closes.
        saveQueue.sync {}
    }

    func capture() {
        guard status.isConnected, gate.beginCapture() else { return }
        step += 1
        captureStarted = now
        message = Message(text: "Taking the photo.", isError: false)
        after(captureTimeoutSeconds) { booth in
            booth.finishCapture(error: "The camera did not send a photo. Check it, then try again.")
        }
        onChange?()
        camera.capturePhoto()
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
        onChange?()
    }

    /// Every photo that arrives is saved, even one we didn't ask for. With the
    /// Canon, that will include photos taken with the camera's own shutter button.
    private func save(_ photo: CapturedPhoto) {
        let started = captureStarted
        let store = self.store
        saveQueue.async { [weak self] in
            let result = Result { try store.save(photo.data, fileExtension: photo.fileExtension) }
            let preview = PhotoPreview.make(from: photo.data, maxPixels: 2048)
            let size = PhotoPreview.pixelSize(of: photo.data)
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    self?.finishedSaving(result, preview: preview, size: size,
                                         byteCount: photo.data.count, started: started)
                }
            }
        }
    }

    private func finishedSaving(_ result: Result<URL, Error>, preview: CGImage?,
                                size: (width: Int, height: Int)?, byteCount: Int,
                                started: TimeInterval?) {
        switch result {
        case .failure(let error):
            finishCapture(error: "The photo could not be saved: \(error.localizedDescription)")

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
            captureStarted = nil

            // If the camera dropped out meanwhile, the photo is safe but both
            // screens should keep showing that the booth is unavailable.
            if status.isConnected {
                step += 1
                gate.beginReview()
                if let preview { screen = .photo(preview) }
                after(reviewSeconds) { booth in booth.returnToLive() }
            }
            onChange?()
        }
    }

    private func finishCapture(error text: String) {
        message = Message(text: text, isError: true)
        captureStarted = nil
        returnToLive()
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
