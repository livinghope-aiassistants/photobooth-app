import Foundation

/// A real Canon camera on a USB cable.
///
/// This part finds the camera and keeps trying if it disappears. CanonSession does
/// the talking once a camera has been found.
@MainActor
final class CanonCameraProvider: CameraProvider {

    let isSimulated = false
    var onEvent: ((CameraEvent) -> Void)?

    private let sdk: CanonLibrary
    private let searchInterval: Double
    private var isInitialized = false
    private var session: CanonSession?
    private var status = CameraStatus.disconnected
    private var cameraName = "Canon camera"
    private var unsuccessfulSearches = 0

    /// Goes up when we start over, so late answers from before can be ignored.
    private var attempt = 0
    private var wantsConnection = false

    init(sdk: CanonLibrary, searchInterval: Double = 1) {
        self.sdk = sdk
        self.searchInterval = searchInterval
    }

    // MARK: - CameraProvider

    func connect() {
        guard !status.isConnected, status != .connecting else { return }
        wantsConnection = true
        attempt += 1
        unsuccessfulSearches = 0
        setStatus(.connecting)

        if !isInitialized {
            let error = sdk.initializeSDK()
            guard error == CanonProblem.ok else {
                setStatus(.lost(reason: "Canon's SDK did not start. \(CanonProblem.message(for: error))"))
                return
            }
            isInitialized = true
        }
        // Canon's manual warns that a Mac may see no cameras until the app has been
        // idle for a moment, so the first search waits.
        searchLater()
    }

    func disconnect() {
        wantsConnection = false
        attempt += 1
        closeSession {}
        setStatus(.disconnected)
    }

    func capturePhoto() {
        guard status.isConnected, let session else {
            onEvent?(.captureFailed(message: "The camera is not connected."))
            return
        }
        session.takePhoto()
    }

    /// Used when the app quits. Waits briefly for the camera to be released, so it
    /// isn't left locked.
    func shutDown() {
        wantsConnection = false
        attempt += 1
        var isClosed = false
        closeSession { isClosed = true }
        // Keep the main thread ticking while we wait, because Canon's code may need it.
        let deadline = Date().addingTimeInterval(3)
        while !isClosed && Date() < deadline {
            _ = RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        if isInitialized && isClosed { _ = sdk.terminateSDK() }
        isInitialized = false
    }

    // MARK: - Finding the camera

    private func searchLater() {
        let thisAttempt = attempt
        DispatchQueue.main.asyncAfter(deadline: .now() + searchInterval) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.attempt == thisAttempt, self.wantsConnection else { return }
                self.search()
            }
        }
    }

    private func search() {
        guard session == nil else { return }
        guard let camera = firstCamera() else {
            unsuccessfulSearches += 1
            // Say so after a few tries, but keep looking quietly.
            if unsuccessfulSearches == 5 {
                setStatus(.lost(reason: "No Canon camera found. Turn it on and check the USB cable. "
                    + "The app will keep looking."))
            }
            searchLater()
            return
        }

        if status != .connecting { setStatus(.connecting) }
        let thisAttempt = attempt
        let session = CanonSession(sdk: sdk, camera: camera) { [weak self] news in
            guard let self, self.attempt == thisAttempt else { return }
            self.handle(news)
        }
        self.session = session
        session.open()
    }

    private func firstCamera() -> CanonRef? {
        var list: CanonRef?
        guard sdk.getCameraList(&list) == CanonProblem.ok, let list else { return nil }
        defer { _ = sdk.release(list) }

        var count: UInt32 = 0
        guard sdk.getChildCount(list, &count) == CanonProblem.ok, count > 0 else { return nil }
        var camera: CanonRef?
        guard sdk.getChildAtIndex(list, 0, &camera) == CanonProblem.ok, let camera else { return nil }

        var info = CanonDeviceInfo()
        if sdk.getDeviceInfo(camera, &info) == CanonProblem.ok {
            let name = withUnsafeBytes(of: info.deviceDescription) { bytes in
                String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
            }
            if !name.isEmpty { cameraName = name }
        }
        return camera
    }

    // MARK: - News from the session

    private func handle(_ news: CanonSession.News) {
        switch news {
        case .opened(let battery):
            setStatus(.connected(name: cameraName))
            onEvent?(.batteryChanged(percent: battery))
        case .battery(let percent):
            onEvent?(.batteryChanged(percent: percent))
        case .frame(let image):
            onEvent?(.frame(image))
        case .photo(let photo):
            onEvent?(.photoCaptured(photo))
        case .captureFailed(let message):
            onEvent?(.captureFailed(message: message))
        case .openFailed(let message), .lost(let message):
            startOver(after: message)
        }
    }

    /// Lets go of the camera, then looks for it again.
    private func startOver(after message: String) {
        attempt += 1
        unsuccessfulSearches = 5
        setStatus(.lost(reason: message))
        let thisAttempt = attempt
        closeSession { [weak self] in
            guard let self, self.attempt == thisAttempt, self.wantsConnection else { return }
            self.searchLater()
        }
    }

    private func closeSession(completion: @escaping @MainActor () -> Void) {
        guard let session else {
            completion()
            return
        }
        self.session = nil
        session.close(completion: completion)
    }

    private func setStatus(_ newStatus: CameraStatus) {
        guard newStatus != status else { return }
        status = newStatus
        onEvent?(.statusChanged(newStatus))
    }
}
