import XCTest
@testable import PhotoBooth

/// A camera the tests control by hand.
@MainActor
private final class FakeCamera: CameraProvider {
    let isSimulated = true
    var onEvent: ((CameraEvent) -> Void)?
    private(set) var captureCount = 0

    func connect() { onEvent?(.statusChanged(.connected(name: "Fake"))) }
    func disconnect() { onEvent?(.statusChanged(.disconnected)) }
    func shutDown() { disconnect() }
    func capturePhoto() { captureCount += 1 }

    func sendPhoto() {
        onEvent?(.photoCaptured(CapturedPhoto(data: Data("photo".utf8), fileExtension: "JPG")))
    }
}

final class BoothControllerTests: XCTestCase {

    @MainActor
    private func makeBooth(review: Double = 0.1, timeout: Double = 5) -> (BoothController, FakeCamera) {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotoBoothTests-\(UUID().uuidString)")
        let camera = FakeCamera()
        let booth = BoothController(camera: camera, store: PhotoStore(folder: folder, prefix: "TEST"),
                                    reviewSeconds: review, captureTimeoutSeconds: timeout)
        return (booth, camera)
    }

    @MainActor
    private func waitUntil(_ condition: () -> Bool, line: UInt = #line) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTFail("Timed out", line: line)
    }

    @MainActor
    func testRapidClicksTakeOnePhoto() async throws {
        let (booth, camera) = makeBooth()
        booth.connect()
        booth.capture()
        booth.capture()
        booth.capture()
        XCTAssertEqual(camera.captureCount, 1)
    }

    @MainActor
    func testPhotoIsSavedThenTheBoothIsReadyAgain() async throws {
        let (booth, camera) = makeBooth()
        booth.connect()
        booth.capture()
        camera.sendPhoto()
        try await waitUntil { booth.lastPhoto != nil }
        let url = try XCTUnwrap(booth.lastPhoto?.url)
        XCTAssertEqual(try Data(contentsOf: url), Data("photo".utf8))
        XCTAssertFalse(booth.canCapture)
        try await waitUntil { booth.canCapture }
        try FileManager.default.removeItem(at: booth.photosFolder)
    }

    @MainActor
    func testSilentCameraDoesNotFreezeTheBooth() async throws {
        let (booth, _) = makeBooth(timeout: 0.1)
        booth.connect()
        booth.capture()
        XCTAssertFalse(booth.canCapture)
        try await waitUntil { booth.canCapture }
        XCTAssertTrue(booth.message.isError)
    }

    @MainActor
    func testLosingTheCameraDoesNotFireItAgain() async throws {
        let (booth, camera) = makeBooth()
        booth.connect()
        booth.capture()
        camera.onEvent?(.statusChanged(.lost(reason: "Unplugged.")))
        XCTAssertFalse(booth.canCapture)
        booth.connect()
        XCTAssertTrue(booth.canCapture)
        XCTAssertEqual(camera.captureCount, 1)
    }

    @MainActor
    func testPhotoThatArrivesAfterDisconnectingIsStillSaved() async throws {
        let (booth, camera) = makeBooth()
        booth.connect()
        booth.capture()
        camera.sendPhoto()
        camera.onEvent?(.statusChanged(.lost(reason: "Unplugged.")))
        try await waitUntil { booth.lastPhoto != nil }
        XCTAssertFalse(booth.canCapture)
        if case .unavailable = booth.screen {} else { XCTFail("Guests should see the waiting message") }
        try FileManager.default.removeItem(at: booth.photosFolder)
    }
}
