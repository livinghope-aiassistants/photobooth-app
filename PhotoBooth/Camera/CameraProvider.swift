import CoreGraphics
import Foundation

/// What the camera is doing right now.
enum CameraStatus: Equatable {
    case disconnected
    case connecting
    case connected(name: String)
    case lost(reason: String)

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}

/// A finished photo, exactly as the camera made it.
struct CapturedPhoto {
    let data: Data
    let fileExtension: String
}

/// Messages a camera sends to the rest of the app.
enum CameraEvent {
    case statusChanged(CameraStatus)
    case frame(CGImage)
    /// Nil means the level is unknown.
    case batteryChanged(percent: Int?)
    case photoCaptured(CapturedPhoto)
    case captureFailed(message: String)
}

/// A protocol is a list of abilities that a type promises to have.
///
/// Any camera that keeps these promises can be used by the app. There are two:
/// CanonCameraProvider and SimulatedCameraProvider. The windows, buttons and photo
/// saving work the same with either one.
@MainActor
protocol CameraProvider: AnyObject {
    /// True for a pretend camera, so the app can label it clearly.
    var isSimulated: Bool { get }

    /// Called on the main thread each time the camera has something to report.
    var onEvent: ((CameraEvent) -> Void)? { get set }

    func connect()
    func disconnect()

    /// Lets go of the camera before the app quits.
    func shutDown()

    /// Fires the shutter once. The answer arrives later through `onEvent`, as
    /// either `photoCaptured` or `captureFailed`.
    func capturePhoto()
}
