import XCTest
@testable import PhotoBooth

/// Runs whole groups with a pretend camera and very short timers.
final class GroupSequenceTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    @MainActor
    private struct Rig {
        let camera: FakeCamera
        let booth: BoothController
        let sequence: GroupSequence
        let store: PhotoStore
        var files: [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: store.folder.path)) ?? []).sorted()
        }
        var isWaiting: Bool { if case .waiting = sequence.scene { return true } else { return false } }
    }

    @MainActor
    private func makeRig(photos: Int = 3, forget: Double = 30, captureTimeout: Double = 5,
                         review: Double = 0.1) -> Rig {
        let camera = FakeCamera()
        camera.answers = true
        let store = PhotoStore(folder: folder.appendingPathComponent("Single photos"))
        let booth = BoothController(camera: camera, store: store, captureTimeoutSeconds: captureTimeout)
        let timing = GroupSequence.Timing(firstPose: 0.05, pose: 0.05, count: 0.03, review: review,
                                          finished: 0.3, tapRest: 0, forgetGroup: forget)
        let sequence = GroupSequence(booth: booth, settings: BoothSettings(photos: photos), timing: timing)
        sequence.title = "Test"
        booth.connect()
        return Rig(camera: camera, booth: booth, sequence: sequence, store: store)
    }

    @MainActor
    private func waitUntil(_ condition: () -> Bool, line: UInt = #line) async throws {
        for _ in 0..<1000 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTFail("Timed out", line: line)
    }

    @MainActor
    func testOneTapRunsTheWholeGroup() async throws {
        let rig = makeRig()
        rig.sequence.guestTapped()
        try await waitUntil { rig.sequence.stage == .finished }
        XCTAssertEqual(rig.camera.captureCount, 3)
        XCTAssertEqual(rig.files, ["Group 001 photo 1.JPG", "Group 001 photo 2.JPG", "Group 001 photo 3.JPG"])

        // It goes back to the welcome screen by itself, ready for the next group.
        try await waitUntil { rig.sequence.stage == .welcome }
        rig.sequence.guestTapped()
        XCTAssertEqual(rig.sequence.group, 2)
    }

    @MainActor
    func testTheCountdownCountsDown() async throws {
        let rig = makeRig(photos: 1)
        var numbers: [Int] = []
        rig.sequence.onChange = {
            if case .live(_, let number?, _, _) = rig.sequence.scene { numbers.append(number) }
        }
        rig.sequence.start()
        try await waitUntil { rig.sequence.stage == .finished }
        XCTAssertEqual(numbers, [3, 2, 1])
    }

    @MainActor
    func testExtraTapsDoNotDisturbAGroup() async throws {
        let rig = makeRig(photos: 1)
        for _ in 0..<5 { rig.sequence.guestTapped() }
        try await waitUntil { if case .review = rig.sequence.stage { return true } else { return false } }
        rig.sequence.guestTapped()
        try await waitUntil { rig.sequence.stage == .finished }
        XCTAssertEqual(rig.camera.captureCount, 1)
        XCTAssertEqual(rig.sequence.group, 1)
    }

    @MainActor
    private func nextButton(_ rig: Rig) -> String? {
        switch rig.sequence.scene {
        case .photo(_, _, _, _, _, let next): return next
        case .finished(_, _, _, _, let next): return next
        default: return nil
        }
    }

    @MainActor
    func testTheBoothCanWaitForATapAfterEachPhotoAndGroup() async throws {
        let rig = makeRig(photos: 2, review: 0.02)
        rig.sequence.settings.photoHold = 0
        rig.sequence.settings.groupHold = 0
        rig.sequence.start()
        for photo in 1...2 {
            try await waitUntil { rig.sequence.stage == .review(photo: photo) }
            XCTAssertEqual(nextButton(rig), photo == 1 ? "Next photo" : "Finish")
            try await Task.sleep(nanoseconds: 100_000_000)
            XCTAssertEqual(rig.sequence.stage, .review(photo: photo), "It must stay until someone taps")
            rig.sequence.guestTapped()
        }
        try await waitUntil { rig.sequence.stage == .finished }
        XCTAssertEqual(nextButton(rig), "Next group")
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(rig.sequence.stage, .finished)
        // A USB button sends the space bar, so it must work here too.
        rig.sequence.startKeyPressed()
        XCTAssertEqual(rig.sequence.stage, .welcome)
        XCTAssertEqual(rig.camera.captureCount, 2)
    }

    @MainActor
    func testAWaitingPhotoSurvivesALooseCable() async throws {
        let rig = makeRig(photos: 1)
        rig.sequence.settings.photoHold = 0
        rig.sequence.start()
        try await waitUntil { rig.sequence.stage == .review(photo: 1) }
        rig.camera.onEvent?(.statusChanged(.lost(reason: "Unplugged.")))
        rig.sequence.guestTapped()
        rig.camera.connect()
        XCTAssertEqual(rig.sequence.stage, .review(photo: 1))
        XCTAssertTrue(rig.sequence.isWaitingForTap)
    }

    @MainActor
    func testChoosingATimeWhileItWaitsMovesItOn() async throws {
        let rig = makeRig(photos: 1)
        rig.sequence.settings.groupHold = 0
        rig.sequence.start()
        try await waitUntil { rig.sequence.stage == .finished }
        rig.sequence.settings.groupHold = 5
        XCTAssertNil(nextButton(rig))
        try await waitUntil { rig.sequence.stage == .welcome }
    }

    func testTheTimesAreRemembered() throws {
        let saved = try XCTUnwrap(UserDefaults(suiteName: "PhotoBoothTests-\(UUID().uuidString)"))
        XCTAssertEqual(BoothSettings(from: saved), BoothSettings(), "Nothing saved yet, so the usual 4 and 12 seconds")
        let mine = BoothSettings(photoHold: 0, groupHold: 60)
        mine.save(to: saved)
        XCTAssertEqual(BoothSettings(from: saved), mine)
    }

    @MainActor
    func testGuestsCannotStartWhenAHelperRunsIt() {
        let rig = makeRig()
        rig.sequence.settings.guestsCanStart = false
        rig.sequence.guestTapped()
        XCTAssertEqual(rig.sequence.stage, .welcome)
        rig.sequence.start()
        XCTAssertEqual(rig.sequence.stage, .pose(photo: 1))
    }

    @MainActor
    func testEachPhotoCanBeTakenAgainOnce() async throws {
        let rig = makeRig(photos: 1, review: 0.3)
        rig.sequence.start()
        try await waitUntil { rig.sequence.canRetake }
        rig.sequence.retake()
        try await waitUntil { rig.sequence.stage == .review(photo: 1) }
        XCTAssertFalse(rig.sequence.canRetake)
        try await waitUntil { rig.sequence.stage == .finished }
        XCTAssertEqual(rig.camera.captureCount, 2)
        XCTAssertEqual(rig.files, ["Group 001 photo 1.JPG"])
        let old = try FileManager.default.contentsOfDirectory(atPath: rig.store.retakesFolder.path)
        XCTAssertEqual(old, ["Group 001 photo 1.JPG"])
    }

    @MainActor
    func testThreeFailuresPauseTheBooth() async throws {
        let rig = makeRig()
        rig.camera.fails = true
        rig.sequence.start()
        try await waitUntil { rig.sequence.needsHelp }
        XCTAssertEqual(rig.camera.captureCount, 3)
        XCTAssertTrue(rig.isWaiting)
        XCTAssertTrue(rig.booth.message.isError)

        rig.camera.fails = false
        rig.sequence.resume()
        try await waitUntil { rig.sequence.stage == .finished }
        XCTAssertEqual(rig.files.count, 3)
    }

    @MainActor
    func testFailedRetakeKeepsTheFirstPhoto() async throws {
        let rig = makeRig(photos: 1, review: 0.3)
        rig.sequence.start()
        try await waitUntil { rig.sequence.canRetake }
        rig.camera.fails = true
        rig.sequence.retake()
        try await waitUntil { rig.sequence.stage == .finished }
        XCTAssertFalse(rig.sequence.needsHelp)
        XCTAssertEqual(rig.files, ["Group 001 photo 1.JPG"])
    }

    @MainActor
    func testSilentCameraDoesNotFreezeAGroup() async throws {
        let rig = makeRig(captureTimeout: 0.1)
        rig.camera.answers = false
        rig.sequence.start()
        try await waitUntil { rig.sequence.needsHelp }
        XCTAssertEqual(rig.camera.captureCount, 3)
    }

    @MainActor
    func testLosingTheCameraWaitsThenCarriesOn() async throws {
        let rig = makeRig()
        rig.sequence.start()
        try await waitUntil { if case .counting(2, _) = rig.sequence.stage { return true } else { return false } }
        rig.camera.onEvent?(.statusChanged(.lost(reason: "Unplugged.")))
        XCTAssertTrue(rig.isWaiting)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(rig.camera.captureCount, 1, "The camera must not fire while it is unplugged")

        rig.camera.connect()
        XCTAssertEqual(rig.sequence.stage, .pose(photo: 2))
        try await waitUntil { rig.sequence.stage == .finished }
        XCTAssertEqual(rig.files.count, 3)
    }

    @MainActor
    func testPhotoThatArrivedBeforeTheCableCameOutIsNotTakenAgain() async throws {
        let rig = makeRig()
        rig.camera.answers = false
        rig.sequence.start()
        try await waitUntil { rig.camera.captureCount == 1 }
        rig.camera.sendPhoto()
        rig.camera.onEvent?(.statusChanged(.lost(reason: "Unplugged.")))
        try await waitUntil { rig.sequence.stage == .review(photo: 1) }
        rig.camera.connect()
        XCTAssertEqual(rig.sequence.stage, .pose(photo: 2))
    }

    @MainActor
    func testALongStopStartsFresh() async throws {
        let rig = makeRig(forget: 0.05)
        rig.sequence.start()
        rig.sequence.pause()
        try await Task.sleep(nanoseconds: 150_000_000)
        rig.sequence.resume()
        XCTAssertEqual(rig.sequence.stage, .welcome)
        XCTAssertEqual(rig.camera.captureCount, 0)
    }

    @MainActor
    func testPausingWhileThePhotoIsOnItsWayKeepsIt() async throws {
        let rig = makeRig(photos: 1)
        rig.camera.answers = false
        rig.sequence.start()
        try await waitUntil { rig.camera.captureCount == 1 }
        rig.sequence.pause()
        rig.sequence.resume()
        XCTAssertEqual(rig.sequence.stage, .taking(photo: 1))
        rig.camera.sendPhoto()
        try await waitUntil { rig.sequence.stage == .finished }
        XCTAssertEqual(rig.camera.captureCount, 1)
    }

    @MainActor
    func testStartingOverMidPhotoStillSavesIt() async throws {
        let rig = makeRig()
        rig.camera.answers = false
        rig.sequence.start()
        try await waitUntil { rig.camera.captureCount == 1 }
        rig.sequence.startOver()
        rig.camera.sendPhoto()
        try await waitUntil { rig.booth.canCapture }
        XCTAssertEqual(rig.sequence.stage, .welcome)
        XCTAssertEqual(rig.files, ["Group 001 photo 1.JPG"])
    }

    @MainActor
    func testTheCamerasOwnButtonDoesNotDisturbAGroup() async throws {
        let rig = makeRig()
        rig.sequence.start()
        rig.camera.sendPhoto("extra")
        try await waitUntil { rig.sequence.stage == .finished }
        XCTAssertEqual(rig.camera.captureCount, 3)
        XCTAssertEqual(rig.files.filter { $0.hasPrefix("Group") }.count, 3)
        XCTAssertEqual(rig.files.filter { $0.hasPrefix("Extra") }.count, 1)
    }

    @MainActor
    func testGroupNumbersStartAgainInANewSession() async throws {
        let rig = makeRig(photos: 1)
        rig.sequence.start()
        try await waitUntil { rig.sequence.stage == .finished }
        rig.booth.use(PhotoStore(folder: folder.appendingPathComponent("Another/Single photos")))
        rig.sequence.sessionChanged(title: "Another")
        rig.sequence.start()
        XCTAssertEqual(rig.sequence.group, 1)
    }
}
