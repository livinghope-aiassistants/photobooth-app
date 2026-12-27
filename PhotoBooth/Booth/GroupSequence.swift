import CoreGraphics
import Foundation

/// The choices for how the booth runs. They are remembered between launches.
struct BoothSettings: Equatable {
    static let photoChoices = [1, 3, 4]
    static let countdownChoices = [3, 5, 10]

    var photos = 3
    var countdown = 3
    /// True when the booth runs itself. False when a helper starts each group.
    var guestsCanStart = true

    init(photos: Int = 3, countdown: Int = 3, guestsCanStart: Bool = true) {
        self.photos = photos
        self.countdown = countdown
        self.guestsCanStart = guestsCanStart
    }

    init(from saved: UserDefaults) {
        let photos = saved.integer(forKey: "photosPerGroup")
        if BoothSettings.photoChoices.contains(photos) { self.photos = photos }
        let countdown = saved.integer(forKey: "countdownSeconds")
        if BoothSettings.countdownChoices.contains(countdown) { self.countdown = countdown }
        if saved.object(forKey: "guestsCanStart") != nil {
            guestsCanStart = saved.bool(forKey: "guestsCanStart")
        }
    }

    func save(to saved: UserDefaults) {
        saved.set(photos, forKey: "photosPerGroup")
        saved.set(countdown, forKey: "countdownSeconds")
        saved.set(guestsCanStart, forKey: "guestsCanStart")
    }
}

/// Runs one group of guests from "Tap to start" to "All done", without a helper.
///
/// This is a "state machine": it is always in exactly one stage, and each stage
/// has a short list of ways to leave it. A traffic light works the same way. It
/// makes odd moments, like a cable coming out mid-countdown, much easier to handle.
@MainActor
final class GroupSequence {

    enum Stage: Equatable {
        case welcome
        /// Time to get into position. Photos count from 1.
        case pose(photo: Int)
        case counting(photo: Int, left: Int)
        case taking(photo: Int)
        case review(photo: Int)
        case finished
    }

    /// How long each stage lasts, in seconds. Tests use much shorter ones.
    struct Timing {
        var firstPose = 3.6
        var pose = 2.4
        var count = 1.0
        var review = 4.0
        var finished = 10.0
        /// Ignore taps this soon after the screen changes, in case of a double tap.
        var tapRest = 1.0
        /// After a stop this long, the guests have probably left, so start fresh.
        var forgetGroup = 60.0
    }

    private static let cues = ["Everybody smile!", "Hands up!", "Now a silly one!", "Last one, big finish!"]
    private static let maxTries = 3

    /// Called when either screen should be redrawn.
    var onChange: (() -> Void)?
    /// Called when a new group starts.
    var onGroupStart: (() -> Void)?

    private(set) var stage = Stage.welcome
    private(set) var group = 0
    private(set) var isPaused = false
    /// True if the booth paused itself because photos kept failing.
    private(set) var needsHelp = false
    var title = ""
    var settings: BoothSettings {
        didSet { onChange?() }
    }

    private let booth: BoothController
    private let timing: Timing

    /// The number of photos is fixed when a group starts, so changing the setting
    /// halfway through can't confuse the group in front of the camera.
    private var photosInGroup = 3
    private var saved: Set<Int> = []
    private var previews: [Int: CGImage] = [:]
    private var retaken: Set<Int> = []
    private var failures = 0

    private var stoppedAt: TimeInterval?
    private var stageStarted: TimeInterval = 0
    /// Goes up at every change, so an old timer can tell it is out of date.
    private var turn = 0

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var isStopped: Bool { isPaused || !booth.status.isConnected }

    init(booth: BoothController, settings: BoothSettings, timing: Timing = Timing()) {
        self.booth = booth
        self.settings = settings
        self.timing = timing
        booth.onShot = { [weak self] shot, result in self?.shotFinished(shot, result) }
        booth.onStatusChange = { [weak self] in self?.stopOrResume() }
    }

    // MARK: - What people can do

    var isRunning: Bool { stage != .welcome }
    var canStart: Bool { stage == .welcome && !isPaused && booth.canCapture }

    func start() {
        guard canStart else { return }
        // A group that was cancelled before its first photo leaves no files, so
        // also remember the last number we used.
        group = max(booth.nextGroupNumber(), group + 1)
        photosInGroup = settings.photos
        saved = []
        previews = [:]
        retaken = []
        failures = 0
        onGroupStart?()
        enter(.pose(photo: 1))
    }

    /// A touch or click on the guest screen, away from any other button.
    func guestTapped() {
        guard now - stageStarted >= timing.tapRest, !isStopped else { return }
        if stage == .welcome, settings.guestsCanStart { start() }
        if stage == .finished { startOver() }
    }

    var canRetake: Bool {
        guard case .review(let photo) = stage else { return false }
        return !isStopped && !retaken.contains(photo)
    }

    /// Each photo can be taken again once, so the line keeps moving.
    func retake() {
        guard canRetake, case .review(let photo) = stage else { return }
        retaken.insert(photo)
        failures = 0
        booth.finishReview()
        enter(.pose(photo: photo))
    }

    /// Ends this group and shows the welcome screen. Saved photos are kept.
    func startOver() {
        booth.finishReview()
        saved = []
        previews = [:]
        enter(.welcome)
    }

    func pause() {
        guard !isPaused else { return }
        isPaused = true
        stopOrResume()
        onChange?()
    }

    func resume() {
        guard isPaused else { return }
        isPaused = false
        needsHelp = false
        failures = 0
        stopOrResume()
        onChange?()
    }

    /// Group numbers belong to a session, so forget them when the session changes.
    func sessionChanged(title newTitle: String) {
        title = newTitle
        group = 0
        startOver()
    }

    // MARK: - Moving from stage to stage

    /// Changes the stage and sets the timer that will end it.
    private func enter(_ newStage: Stage) {
        turn += 1
        stage = newStage
        stageStarted = now
        booth.groupIsRunning = isRunning
        if !isStopped { startTimer() }
        onChange?()
    }

    private func startTimer() {
        switch stage {
        case .welcome:
            break
        case .pose(let photo):
            let isFirst = photo == 1 && saved.isEmpty
            after(isFirst ? timing.firstPose : timing.pose) { me in
                me.enter(.counting(photo: photo, left: me.settings.countdown))
            }
        case .counting(let photo, let left):
            after(timing.count) { me in
                if left > 1 { me.enter(.counting(photo: photo, left: left - 1)) } else { me.take(photo) }
            }
        case .taking:
            // BoothController reports back when the photo is saved or has failed.
            break
        case .review(let photo):
            after(timing.review) { me in me.keep(photo) }
        case .finished:
            after(timing.finished) { me in me.startOver() }
        }
    }

    private func take(_ photo: Int) {
        enter(.taking(photo: photo))
        let shot = Shot(group: group, photo: photo, isRetake: saved.contains(photo))
        if !booth.capture(as: shot) { photoFailed(photo) }
    }

    private func keep(_ photo: Int) {
        booth.finishReview()
        failures = 0
        enter(photo < photosInGroup ? .pose(photo: photo + 1) : .finished)
    }

    private func shotFinished(_ shot: Shot, _ result: BoothController.ShotResult) {
        // The photo is on the disk either way. If that group has gone, there is
        // nothing left to show.
        guard shot.group == group, shot.photo == currentPhoto else {
            booth.finishReview()
            return
        }
        switch result {
        case .saved(let preview):
            saved.insert(shot.photo)
            previews[shot.photo] = preview
            failures = 0
            enter(.review(photo: shot.photo))
        case .failed:
            photoFailed(shot.photo)
        }
    }

    /// Nobody may be there to help, so try again with a new countdown. After three
    /// tries, stop and ask for a person instead of looping forever.
    private func photoFailed(_ photo: Int) {
        failures += 1
        if failures >= GroupSequence.maxTries {
            // If only the retake failed, the first photo is still good.
            if saved.contains(photo) { return keep(photo) }
            needsHelp = true
            isPaused = true
            stoppedAt = now
        }
        enter(.pose(photo: photo))
    }

    private var currentPhoto: Int? {
        switch stage {
        case .pose(let photo), .counting(let photo, _), .taking(let photo), .review(let photo): return photo
        case .welcome, .finished: return nil
        }
    }

    // MARK: - Pausing and losing the camera

    /// Stops the timers when the booth is paused or the camera drops out, and picks
    /// up again afterward. The guests get a full new countdown, never a surprise photo.
    private func stopOrResume() {
        if isStopped {
            turn += 1
            if stoppedAt == nil { stoppedAt = now }
            return
        }
        guard let stopped = stoppedAt else { return }
        stoppedAt = nil
        if now - stopped > timing.forgetGroup { return startOver() }

        switch stage {
        case .welcome, .finished:
            enter(stage)
        case .pose(let photo), .counting(let photo, _):
            enter(.pose(photo: photo))
        case .taking(let photo):
            // If the camera is still working on it, keep waiting for that photo.
            if !booth.isCapturing { enter(.pose(photo: photo)) }
        case .review(let photo):
            keep(photo)
        }
    }

    /// Runs `action` later, unless something else has happened by then.
    private func after(_ seconds: Double, _ action: @escaping @MainActor (GroupSequence) -> Void) {
        let expectedTurn = turn
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.turn == expectedTurn else { return }
                action(self)
            }
        }
    }

    // MARK: - What the screens say

    var scene: GuestScene {
        if isStopped { return .waiting }
        switch stage {
        case .welcome:
            // A photo taken with the operator's own Capture button.
            if case .photo(let image) = booth.screen {
                return .photo(image, caption: nil, showsRetake: false)
            }
            let detail = settings.photos == 1 ? "We'll take a photo for you" : "We'll take \(settings.photos) photos for you"
            return .welcome(title: title, detail: settings.guestsCanStart ? detail : "Step in front of the camera",
                            showsStart: settings.guestsCanStart)
        case .pose(let photo):
            return .live(caption: failures > 0 ? "Let's try that one again" : cue(for: photo), number: nil)
        case .counting(_, let left):
            return .live(caption: nil, number: left)
        case .taking:
            return .live(caption: "Hold that smile!", number: nil)
        case .review(let photo):
            return .photo(previews[photo], caption: "Looking great!", showsRetake: canRetake)
        case .finished:
            return .finished(photos: (1...photosInGroup).compactMap { previews[$0] })
        }
    }

    private func cue(for photo: Int) -> String {
        let words = GroupSequence.cues[(photo - 1) % GroupSequence.cues.count]
        return photosInGroup == 1 ? words : "\(words) Photo \(photo) of \(photosInGroup)"
    }

    /// One line for the operator. Nil when there is nothing special to say.
    var operatorText: String? {
        if needsHelp { return "The booth paused itself after 3 failed photos. Fix the problem, then click Resume Booth." }
        if isPaused { return "The booth is paused. Guests see a waiting message." }
        guard booth.status.isConnected else { return nil }
        let place = "Group \(group), photo \(currentPhoto ?? 0) of \(photosInGroup)"
        switch stage {
        case .welcome: return nil
        case .pose: return "\(place). Getting into position."
        case .counting(_, let left): return "\(place). Countdown: \(left)."
        case .taking: return "\(place). Taking the photo."
        case .review: return "\(place). Keeping this one unless a guest takes it again."
        case .finished: return "Group \(group) is done. All photos are saved."
        }
    }
}
