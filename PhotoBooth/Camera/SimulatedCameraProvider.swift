import CoreGraphics
import Foundation

/// A pretend camera. It draws a moving picture instead of reading a real lens,
/// so the screens can be tested without a Canon.
@MainActor
final class SimulatedCameraProvider: CameraProvider {

    let isSimulated = true
    var onEvent: ((CameraEvent) -> Void)?

    private let name = "Simulated Camera"
    private let framesPerSecond = 30.0

    /// Drawing happens on background queues. A queue is a to-do list that is
    /// worked through away from the main thread, so buttons stay responsive.
    private let frameQueue = DispatchQueue(label: "photobooth.simulated.frames", qos: .userInteractive)
    private let photoQueue = DispatchQueue(label: "photobooth.simulated.photo", qos: .userInitiated)
    private let frameSlot = FrameSlot()

    private var timer: DispatchSourceTimer?
    private var isPluggedIn = true
    private var status = CameraStatus.disconnected

    /// Goes up each time the connection starts or stops. Work that finishes late
    /// compares its number with this one and is ignored if they differ.
    private var connection = 0

    // MARK: - CameraProvider

    func connect() {
        guard !status.isConnected, status != .connecting else { return }
        guard isPluggedIn else {
            setStatus(.lost(reason: "The simulated camera is unplugged. Choose Testing > Plug Simulated Camera Back In."))
            return
        }
        connection += 1
        let thisConnection = connection
        setStatus(.connecting)

        // A real camera takes a moment to answer, so this one does too.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.connection == thisConnection else { return }
                self.setStatus(.connected(name: self.name))
                self.startFrames()
            }
        }
    }

    func disconnect() {
        connection += 1
        stopFrames()
        setStatus(.disconnected)
    }

    func shutDown() {
        disconnect()
    }

    func capturePhoto() {
        guard status.isConnected else {
            onEvent?(.captureFailed(message: "The camera is not connected."))
            return
        }
        let thisConnection = connection

        // Real live view pauses while the shutter fires. Copy that behavior.
        stopFrames()

        photoQueue.async { [weak self] in
            let data = TestPicture.makePhoto()
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.connection == thisConnection else { return }
                    self.startFrames()
                    if let data {
                        self.onEvent?(.photoCaptured(CapturedPhoto(data: data, fileExtension: "JPG")))
                    } else {
                        self.onEvent?(.captureFailed(message: "The test photo could not be made."))
                    }
                }
            }
        }
    }

    // MARK: - Pretend cable, used by the Testing menu

    func simulateUnplug() {
        guard isPluggedIn else { return }
        isPluggedIn = false
        connection += 1
        stopFrames()
        setStatus(.lost(reason: "The simulated camera was unplugged. Choose Testing > Plug Simulated Camera Back In."))
    }

    func simulatePlugIn() {
        guard !isPluggedIn else { return }
        isPluggedIn = true
        connect()
    }

    // MARK: - Private

    private func setStatus(_ newStatus: CameraStatus) {
        status = newStatus
        onEvent?(.statusChanged(newStatus))
    }

    private func startFrames() {
        guard timer == nil else { return }
        let thisConnection = connection
        let slot = frameSlot
        let timer = DispatchSource.makeTimerSource(queue: frameQueue)
        timer.schedule(deadline: .now(), repeating: 1.0 / framesPerSecond, leeway: .milliseconds(3))
        timer.setEventHandler { @Sendable [weak self] in
            // If the last frame is still waiting to be shown, skip this one. That
            // keeps the picture live instead of falling further and further behind.
            guard slot.reserve() else { return }
            guard let image = TestPicture.makeFrame(seconds: ProcessInfo.processInfo.systemUptime) else {
                slot.release()
                return
            }
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    slot.release()
                    guard let self, self.connection == thisConnection, self.timer != nil else { return }
                    self.onEvent?(.frame(image))
                }
            }
        }
        self.timer = timer
        timer.resume()
    }

    private func stopFrames() {
        timer?.cancel()
        timer = nil
    }
}
