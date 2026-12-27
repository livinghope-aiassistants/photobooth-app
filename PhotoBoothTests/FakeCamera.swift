import Foundation
@testable import PhotoBooth

/// A camera the tests control by hand.
@MainActor
final class FakeCamera: CameraProvider {
    let isSimulated = true
    var onEvent: ((CameraEvent) -> Void)?
    private(set) var captureCount = 0
    /// Answers each capture by itself, like a real camera.
    var answers = false
    var fails = false

    func connect() { onEvent?(.statusChanged(.connected(name: "Fake"))) }
    func disconnect() { onEvent?(.statusChanged(.disconnected)) }
    func shutDown() { disconnect() }
    func capturePhoto() {
        captureCount += 1
        guard answers else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
            MainActor.assumeIsolated {
                if self.fails { self.onEvent?(.captureFailed(message: "No focus.")) } else { self.sendPhoto() }
            }
        }
    }

    func sendPhoto(_ text: String = "photo") {
        onEvent?(.photoCaptured(CapturedPhoto(data: Data(text.utf8), fileExtension: "JPG")))
    }
}
