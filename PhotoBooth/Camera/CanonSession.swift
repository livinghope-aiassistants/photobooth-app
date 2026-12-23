import CoreGraphics
import Foundation
import ImageIO

/// One open connection to one Canon camera.
///
/// Every command goes through a single queue, so two commands can never reach the
/// camera at once. That matches how Canon's own sample app works.
final class CanonSession: @unchecked Sendable {

    enum News {
        case opened(battery: Int?)
        case openFailed(String)
        case battery(Int?)
        case frame(CGImage)
        case photo(CapturedPhoto)
        case captureFailed(String)
        case lost(String)
    }

    private let sdk: CanonLibrary
    private let camera: CanonRef
    /// Called on the main thread.
    private let report: @MainActor (News) -> Void

    private let queue = DispatchQueue(label: "photobooth.canon.commands", qos: .userInitiated)
    private let decodeQueue = DispatchQueue(label: "photobooth.canon.decode", qos: .userInteractive)
    private let frameSlot = FrameSlot()

    // Everything below is only touched on `queue`.
    private var isOpen = false
    private var isFinished = false
    private var hasReportedLoss = false
    private var frameTimer: DispatchSourceTimer?
    private var lastUpkeep = 0.0
    private var firstFrameError: Double?
    private var originalSaveTo: UInt32?
    private var isRegisteredWithCanon = false

    /// Takes over ownership of `camera` and releases it when closed.
    init(sdk: CanonLibrary, camera: CanonRef, report: @escaping @MainActor (News) -> Void) {
        self.sdk = sdk
        self.camera = camera
        self.report = report
    }

    // MARK: - Requests from the main thread

    func open() {
        queue.async { self.openNow() }
    }

    func takePhoto() {
        queue.async { self.takePhotoNow() }
    }

    /// Lets go of the camera. `completion` runs on the main thread.
    func close(completion: @escaping @MainActor () -> Void) {
        queue.async {
            self.closeNow()
            DispatchQueue.main.async { MainActor.assumeIsolated { completion() } }
        }
    }

    // MARK: - Opening and closing

    private func openNow() {
        guard !isFinished else { return }

        // Canon's sample waits half a second here so the camera can settle.
        Thread.sleep(forTimeInterval: 0.5)

        // Canon's C code can't hold a Swift object, so it gets a pointer to this
        // one. passRetained keeps the object alive until closeNow balances it.
        let context = Unmanaged.passRetained(self).toOpaque()
        isRegisteredWithCanon = true
        _ = sdk.setObjectEventHandler(camera, CanonCode.allObjectEvents, canonObjectHandler, context)
        _ = sdk.setCameraStateEventHandler(camera, CanonCode.allStateEvents, canonStateHandler, context)

        var error = sdk.openSession(camera)
        if error == CanonProblem.ok {
            isOpen = true
            error = sendPhotosToComputer()
        }
        if error == CanonProblem.ok {
            error = startLiveView()
        }
        guard error == CanonProblem.ok else {
            closeNow()
            tell(.openFailed(CanonProblem.message(for: error)))
            return
        }
        lastUpkeep = now
        tell(.opened(battery: readBattery()))
        startFrameTimer()
    }

    private func closeNow() {
        guard !isFinished else { return }
        isFinished = true
        frameTimer?.cancel()
        frameTimer = nil
        if isOpen {
            if !hasReportedLoss {
                stopLiveView()
                // Put the camera's save setting back the way we found it.
                if let originalSaveTo { _ = set(CanonCode.saveTo, to: originalSaveTo) }
            }
            _ = sdk.closeSession(camera)
            isOpen = false
        }
        _ = sdk.setObjectEventHandler(camera, CanonCode.allObjectEvents, nil, nil)
        _ = sdk.setCameraStateEventHandler(camera, CanonCode.allStateEvents, nil, nil)
        _ = sdk.release(camera)
        // Canon may be in the middle of one last call to us, so let go a little later.
        if isRegisteredWithCanon {
            isRegisteredWithCanon = false
            let context = Unmanaged.passUnretained(self)
            queue.asyncAfter(deadline: .now() + 2) { context.release() }
        }
    }

    private func sendPhotosToComputer() -> CanonError {
        // The memory card keeps a second copy in case a transfer to the Mac fails.
        originalSaveTo = get(CanonCode.saveTo)
        let error = set(CanonCode.saveTo, to: CanonCode.saveToCardAndComputer)
        guard error == CanonProblem.ok else { return error }
        // The camera refuses to shoot if it thinks the computer is full, so it is
        // told there is plenty of room. These numbers are from Canon's sample.
        return sdk.setCapacity(camera, CanonCapacity(freeClusters: 0x7fff_ffff,
                                                     bytesPerSector: 0x1000, reset: 1))
    }

    // MARK: - Live view

    private func startLiveView() -> CanonError {
        // Some cameras need live view switched on first. Mirrorless ones may not
        // have this setting, so an error here is fine.
        if get(CanonCode.liveViewMode) == 0 { _ = set(CanonCode.liveViewMode, to: 1) }

        // Add the computer as a second destination and keep the camera's own screen.
        let current = get(CanonCode.liveViewOutput) ?? 0
        return set(CanonCode.liveViewOutput, to: current | CanonCode.liveViewToComputer)
    }

    private func stopLiveView() {
        guard let current = get(CanonCode.liveViewOutput) else { return }
        _ = set(CanonCode.liveViewOutput, to: current & ~CanonCode.liveViewToComputer)
    }

    private func startFrameTimer() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.2, repeating: 1.0 / 30, leeway: .milliseconds(3))
        timer.setEventHandler { [weak self] in self?.frameTick() }
        frameTimer = timer
        timer.resume()
    }

    private func frameTick() {
        guard isOpen, !hasReportedLoss else { return }
        doUpkeep()
        // Skip this frame if the last one is still on its way to the screen.
        guard frameSlot.reserve() else { return }

        switch downloadFrame() {
        case .success(let jpeg):
            firstFrameError = nil
            let slot = frameSlot
            let report = self.report
            decodeQueue.async {
                let image = CanonSession.decode(jpeg)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        slot.release()
                        if let image { report(.frame(image)) }
                    }
                }
            }
        case .failure(let problem):
            frameSlot.release()
            frameFailed(problem.code)
        }
    }

    private struct FrameProblem: Error { let code: CanonError }

    private func downloadFrame() -> Result<Data, FrameProblem> {
        var stream: CanonRef?
        var image: CanonRef?
        defer {
            if let image { _ = sdk.release(image) }
            if let stream { _ = sdk.release(stream) }
        }
        var error = sdk.createMemoryStream(2 * 1024 * 1024, &stream)
        if error == CanonProblem.ok { error = sdk.createEvfImageRef(stream, &image) }
        if error == CanonProblem.ok { error = sdk.downloadEvfImage(camera, image) }
        guard error == CanonProblem.ok, let stream else { return .failure(FrameProblem(code: error)) }
        guard let data = contents(of: stream) else {
            return .failure(FrameProblem(code: CanonProblem.notReady))
        }
        return .success(data)
    }

    private func frameFailed(_ code: CanonError) {
        // Both are normal for a moment while live view starts or a photo is taken.
        if code == CanonProblem.notReady || code == CanonProblem.busy {
            let started = firstFrameError ?? now
            firstFrameError = started
            // Ten seconds without a picture is not normal, so start over.
            if now - started > 10 { lose("Live view stopped. Reconnecting to the camera.") }
            return
        }
        if CanonProblem.meansDisconnected(code) {
            lose(CanonProblem.message(for: code))
            return
        }
        let started = firstFrameError ?? now
        firstFrameError = started
        if now - started > 5 { lose(CanonProblem.message(for: code)) }
    }

    private static func decode(_ jpeg: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil) else { return nil }
        // Unpack the picture now, on this background queue. Otherwise it would
        // happen later on the main thread and slow down the buttons.
        let options: [CFString: Any] = [kCGImageSourceShouldCacheImmediately: true]
        return CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary)
    }

    /// Once a minute: stop the camera from going to sleep, and check the battery.
    private func doUpkeep() {
        guard now - lastUpkeep > 60 else { return }
        lastUpkeep = now
        _ = sdk.sendCommand(camera, CanonCode.stayAwake, 0)
        tell(.battery(readBattery()))
    }

    // MARK: - Taking photos

    private func takePhotoNow() {
        guard isOpen, !hasReportedLoss else {
            tell(.captureFailed("The camera is not connected."))
            return
        }
        let error = sdk.sendCommand(camera, CanonCode.pressShutter, CanonCode.shutterFullyPressed)
        // Always let go of the button, even after an error. Otherwise the camera
        // behaves as if a finger is still holding it down.
        _ = sdk.sendCommand(camera, CanonCode.pressShutter, CanonCode.shutterReleased)
        // We never press again by ourselves, because the photo may have been taken.
        if error != CanonProblem.ok {
            tell(.captureFailed(CanonProblem.message(for: error)))
        }
    }

    /// Copies a finished photo from the camera. Canon asks us to do this for photos
    /// taken with the camera's own shutter button too.
    fileprivate func photoIsReady(_ file: CanonRef) {
        queue.async {
            defer { _ = self.sdk.release(file) }
            guard self.isOpen else { return }

            var info = CanonFileInfo()
            var stream: CanonRef?
            defer { if let stream { _ = self.sdk.release(stream) } }

            var error = self.sdk.getDirectoryItemInfo(file, &info)
            if error == CanonProblem.ok { error = self.sdk.createMemoryStream(info.size, &stream) }
            if error == CanonProblem.ok { error = self.sdk.download(file, info.size, stream) }

            guard error == CanonProblem.ok, let stream, let data = self.contents(of: stream) else {
                _ = self.sdk.downloadCancel(file)
                self.tell(.captureFailed("The photo did not reach the Mac, so please take it again. "
                    + CanonProblem.message(for: error)))
                return
            }
            // Tells the camera it can clear the photo from its memory. We already
            // have our own copy in `data`.
            _ = self.sdk.downloadComplete(file)

            let name = withUnsafeBytes(of: info.fileName) { bytes in
                String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
            }
            let ending = (name as NSString).pathExtension.uppercased()
            self.tell(.photo(CapturedPhoto(data: data, fileExtension: ending.isEmpty ? "JPG" : ending)))
        }
    }

    fileprivate func stateChanged(_ event: UInt32, _ parameter: UInt32) {
        queue.async {
            switch event {
            case CanonCode.cameraGone:
                self.lose("The camera was turned off or unplugged. It will reconnect when it is back.")
            case CanonCode.aboutToSleep:
                if self.isOpen { _ = self.sdk.sendCommand(self.camera, CanonCode.stayAwake, 0) }
            case CanonCode.captureError:
                self.tell(.captureFailed(CanonProblem.message(for: parameter)))
            default:
                break
            }
        }
    }

    fileprivate func releaseUnused(_ object: CanonRef) {
        _ = sdk.release(object)
    }

    // MARK: - Small helpers

    private var now: Double { ProcessInfo.processInfo.systemUptime }

    private func lose(_ reason: String) {
        guard isOpen, !hasReportedLoss else { return }
        hasReportedLoss = true
        tell(.lost(reason))
    }

    private func tell(_ news: News) {
        let report = self.report
        DispatchQueue.main.async { MainActor.assumeIsolated { report(news) } }
    }

    private func get(_ property: UInt32) -> UInt32? {
        var value: UInt32 = 0
        let error = sdk.getPropertyData(camera, property, 0, 4, &value)
        return error == CanonProblem.ok ? value : nil
    }

    private func set(_ property: UInt32, to newValue: UInt32) -> CanonError {
        var value = newValue
        return sdk.setPropertyData(camera, property, 0, 4, &value)
    }

    /// Percent left, or nil if unknown or running on mains power.
    private func readBattery() -> Int? {
        guard let level = get(CanonCode.batteryLevel), level != CanonCode.batteryIsMainsPower,
              level <= 100 else { return nil }
        return Int(level)
    }

    private func contents(of stream: CanonRef) -> Data? {
        var pointer: UnsafeMutableRawPointer?
        var length: UInt64 = 0
        guard sdk.getPointer(stream, &pointer) == CanonProblem.ok,
              sdk.getLength(stream, &length) == CanonProblem.ok,
              let pointer, length > 0 else { return nil }
        return Data(bytes: pointer, count: Int(length))
    }
}

// Canon's C code calls these two functions. They find the right CanonSession from
// the pointer it was given and pass the news along.

private let canonObjectHandler: CanonObjectHandler = { event, object, context in
    guard let object else { return CanonProblem.ok }
    guard let context else { return CanonProblem.ok }
    let session = Unmanaged<CanonSession>.fromOpaque(context).takeUnretainedValue()
    if event == CanonCode.photoReady {
        session.photoIsReady(object)
    } else {
        session.releaseUnused(object)
    }
    return CanonProblem.ok
}

private let canonStateHandler: CanonStateHandler = { event, parameter, context in
    guard let context else { return CanonProblem.ok }
    Unmanaged<CanonSession>.fromOpaque(context).takeUnretainedValue().stateChanged(event, parameter)
    return CanonProblem.ok
}
