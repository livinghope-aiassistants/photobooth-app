import CoreGraphics
import Foundation

/// The choices for how the booth runs. They are remembered between launches.
struct BoothSettings: Equatable {
    static let photoChoices = [1, 3, 4]
    static let countdownChoices = [3, 5, 10]
    /// 0 means save the page but don't print it.
    static let copyChoices = Array(0...10)
    /// Seconds a photo, and the finished page, can stay on the guest screen.
    /// 0 means stay until someone taps.
    static let photoHoldChoices = [0, 2, 3, 4, 5, 6, 8, 10, 15, 20, 30]
    static let groupHoldChoices = [0, 5, 8, 12, 15, 20, 30, 45, 60, 120, 300]

    var photos = 3
    var countdown = 3
    /// True when the booth runs itself. False when a helper starts each group.
    var guestsCanStart = true
    /// How many sheets print by themselves after each group. A sheet holds one
    /// 4 x 6 page or two strips, so 1 is the least a printer can do.
    var copies = 1
    var photoHold = 4
    var groupHold = 12

    init(photos: Int = 3, countdown: Int = 3, guestsCanStart: Bool = true, copies: Int = 1,
         photoHold: Int = 4, groupHold: Int = 12) {
        self.photos = photos
        self.countdown = countdown
        self.guestsCanStart = guestsCanStart
        self.copies = copies
        self.photoHold = photoHold
        self.groupHold = groupHold
    }

    init(from saved: UserDefaults) {
        let photos = saved.integer(forKey: "photosPerGroup")
        if BoothSettings.photoChoices.contains(photos) { self.photos = photos }
        let countdown = saved.integer(forKey: "countdownSeconds")
        if BoothSettings.countdownChoices.contains(countdown) { self.countdown = countdown }
        if saved.object(forKey: "guestsCanStart") != nil {
            guestsCanStart = saved.bool(forKey: "guestsCanStart")
        }
        if let copies = saved.object(forKey: "copies") as? Int, BoothSettings.copyChoices.contains(copies) {
            self.copies = copies
        }
        if let hold = saved.object(forKey: "photoHold") as? Int, BoothSettings.photoHoldChoices.contains(hold) {
            photoHold = hold
        }
        if let hold = saved.object(forKey: "groupHold") as? Int, BoothSettings.groupHoldChoices.contains(hold) {
            groupHold = hold
        }
    }

    func save(to saved: UserDefaults) {
        saved.set(photos, forKey: "photosPerGroup")
        saved.set(countdown, forKey: "countdownSeconds")
        saved.set(guestsCanStart, forKey: "guestsCanStart")
        saved.set(copies, forKey: "copies")
        saved.set(photoHold, forKey: "photoHold")
        saved.set(groupHold, forKey: "groupHold")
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
        /// Putting the photos together on one page.
        case making
        case finished
    }

    /// How long each stage lasts, in seconds. Tests use much shorter ones.
    struct Timing {
        var firstPose = 3.6
        var pose = 2.4
        var count = 1.0
        /// Only tests set this and `finished`. Otherwise the settings decide.
        var review: Double?
        /// If a page takes longer than this, carry on without it.
        var making = 20.0
        var finished: Double?
        /// Ignore taps this soon after the screen changes, in case of a double tap.
        var tapRest = 1.0
        /// After a stop this long, the guests have probably left, so start fresh.
        var forgetGroup = 60.0
    }

    private static let cues = ["Everybody smile", "Hands up", "Now a silly one", "Your best pose"]
    private static let maxTries = 3
    static let maxExtras = 3

    /// Called when either screen should be redrawn.
    var onChange: (() -> Void)?
    /// Called when a new group starts.
    var onGroupStart: (() -> Void)?
    /// Called with a group's number when it ends, even if it ended early.
    var onGroupEnd: ((Int) -> Void)?

    private(set) var stage = Stage.welcome
    private(set) var group = 0
    private(set) var isPaused = false
    /// True if the booth paused itself because photos kept failing.
    private(set) var needsHelp = false
    var title = ""
    var settings: BoothSettings {
        didSet {
            // If the time was changed while that very screen is up, use it right away.
            let isTimeNew: Bool
            switch stage {
            case .review: isTimeNew = settings.photoHold != oldValue.photoHold
            case .finished: isTimeNew = settings.groupHold != oldValue.groupHold
            default: isTimeNew = false
            }
            if isTimeNew, !isStopped {
                turn += 1
                startTimer()
            }
            onChange?()
        }
    }

    private let booth: BoothController
    private let timing: Timing
    /// Nil only in tests that don't make pages.
    private let printMaker: PrintMaker?

    /// The number of photos is fixed when a group starts, so changing the setting
    /// halfway through can't confuse the group in front of the camera.
    private var photosInGroup = 3
    private var saved: Set<Int> = []
    private var previews: [Int: CGImage] = [:]
    private var retaken: Set<Int> = []
    private var failures = 0
    /// The finished page, and what happened to its print.
    private(set) var page: CGImage?
    private var copiesSent = 0
    private var extras = 0
    /// Set when the operator wants a different number for one group only.
    private var oneTimeCopies: Int?

    private var stoppedAt: TimeInterval?
    private var stageStarted: TimeInterval = 0
    /// Goes up at every change, so an old timer can tell it is out of date.
    private var turn = 0

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var isStopped: Bool { isPaused || !booth.status.isConnected }

    init(booth: BoothController, settings: BoothSettings, printMaker: PrintMaker? = nil, timing: Timing = Timing()) {
        self.booth = booth
        self.printMaker = printMaker
        self.settings = settings
        self.timing = timing
        booth.onShot = { [weak self] shot, result in self?.shotFinished(shot, result) }
        booth.onStatusChange = { [weak self] in self?.stopOrResume() }
    }

    // MARK: - What people can do

    var isRunning: Bool { stage != .welcome }
    /// The group whose photos are still being taken or put together.
    var groupInProgress: Int? { isRunning && stage != .finished ? group : nil }
    var canStart: Bool { stage == .welcome && !isPaused && booth.canCapture }

    func start() {
        guard canStart else { return }
        // A group that was cancelled before its first photo leaves no files, so
        // also remember the last number we used.
        group = max(booth.nextGroupNumber(), group + 1)
        printMaker?.begin(chosen: settings.photos)
        groupIsStrip = printMaker?.isStrip(chosen: settings.photos) ?? false
        photosInGroup = photoCount
        page = nil
        copiesSent = 0
        extras = 0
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
        if case .review(let photo) = stage, isWaitingForTap { keep(photo) }
    }

    /// True when nothing more happens until someone taps.
    var isWaitingForTap: Bool {
        guard !isStopped else { return false }
        switch stage {
        case .review: return settings.photoHold == 0
        case .finished: return settings.groupHold == 0
        default: return false
        }
    }

    /// The space bar, or a USB button. It starts a group, and moves on when the
    /// booth is waiting. At any other time it does nothing.
    func startKeyPressed() {
        if isWaitingForTap { guestTapped() } else { start() }
    }

    /// A border design decides how many photos it needs. Otherwise, the setting does.
    var photoCount: Int { printMaker?.photoCount(chosen: settings.photos) ?? settings.photos }

    /// Remembered when a group starts, in case the border changes afterward.
    private var groupIsStrip = false
    var printsStrips: Bool {
        isRunning ? groupIsStrip : printMaker?.isStrip(chosen: settings.photos) ?? false
    }

    /// How many sheets this group will get. It goes back to the usual number for
    /// the next group.
    var copiesForGroup: Int { oneTimeCopies ?? settings.copies }

    /// You can change it before the group starts or while their photos are taken.
    var canChangeCopies: Bool { stage != .finished }

    func setCopiesForGroup(_ copies: Int) {
        guard canChangeCopies, BoothSettings.copyChoices.contains(copies) else { return }
        oneTimeCopies = copies == settings.copies ? nil : copies
        onChange?()
    }

    /// True while guests may ask for another copy.
    var canPrintExtra: Bool {
        stage == .finished && !isStopped && copiesSent > 0 && extras < GroupSequence.maxExtras
            && printMaker?.canPrint == true
    }

    func printExtra() {
        guard canPrintExtra, now - stageStarted >= timing.tapRest, printMaker?.printLast(copies: 1) == true else { return }
        extras += 1
        copiesSent += 1
        // Start the clock again, so the screen doesn't change under their finger.
        enter(.finished)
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
        let ended = isRunning && group > 0 ? group : nil
        defer { if let ended { onGroupEnd?(ended) } }
        booth.finishReview()
        saved = []
        previews = [:]
        page = nil
        oneTimeCopies = nil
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
            if settings.photoHold == 0 { break }
            after(timing.review ?? Double(settings.photoHold)) { me in me.keep(photo) }
        case .making:
            after(timing.making) { me in me.enter(.finished) }
        case .finished:
            if settings.groupHold == 0 { break }
            after(timing.finished ?? Double(settings.groupHold)) { me in me.startOver() }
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
        if photo < photosInGroup { return enter(.pose(photo: photo + 1)) }
        guard let printMaker else { return enter(.finished) }

        enter(.making)
        let thisGroup = group
        printMaker.finish(group: group, photos: (1...photosInGroup).map { previews[$0] }) { [weak self] page in
            // If someone pressed Start Over meanwhile, the page is saved but not printed.
            guard let self, self.stage == .making, self.group == thisGroup else { return }
            self.page = page
            let copies = self.copiesForGroup
            if page != nil, copies > 0, printMaker.printLast(copies: copies) {
                self.copiesSent = copies
            }
            self.enter(.finished)
        }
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
        case .welcome, .making, .finished: return nil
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
        case .welcome, .making, .finished:
            enter(stage)
        case .pose(let photo), .counting(let photo, _):
            enter(.pose(photo: photo))
        case .taking(let photo):
            // If the camera is still working on it, keep waiting for that photo.
            if !booth.isCapturing { enter(.pose(photo: photo)) }
        case .review(let photo):
            if settings.photoHold == 0 { enter(stage) } else { keep(photo) }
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
                return .photo(image, caption: nil, showsRetake: false, guide: nil, progress: nil)
            }
            let photos = photoCount == 1 ? "We'll take a photo" : "We'll take \(photoCount) photos"
            let prints = settings.copies > 0 && printMaker?.hasPrinter == true
            let detail = photos + (!prints ? " for you" : photoCount == 1 ? " and print it" : " and print them")
            return .welcome(title: title, detail: settings.guestsCanStart ? detail : "Step in front of the camera",
                            showsStart: settings.guestsCanStart, page: printMaker?.preview(chosen: settings.photos))
        case .pose(let photo):
            return .live(caption: failures > 0 ? "Let's try that one again" : cue(for: photo), number: nil,
                         guide: printMaker?.guide(forPhoto: photo), progress: progress(at: photo))
        case .counting(let photo, let left):
            return .live(caption: "Look at the camera", number: left, guide: printMaker?.guide(forPhoto: photo),
                         progress: progress(at: photo))
        case .taking(let photo):
            return .live(caption: "Hold that smile", number: nil, guide: printMaker?.guide(forPhoto: photo),
                         progress: progress(at: photo))
        case .review(let photo):
            // With two buttons, the question would only take up room.
            let caption = !canRetake ? "Got it" : isWaitingForTap ? nil : "Keep this one?"
            return .photo(previews[photo], caption: caption, showsRetake: canRetake,
                          guide: printMaker?.guide(forPhoto: photo), progress: progress(at: photo),
                          nextButton: !isWaitingForTap ? nil : photo < photosInGroup ? "Next photo" : "Finish")
        case .finished:
            return finishedScene
        case .making:
            return .making(page: printMaker?.preview(chosen: settings.photos), photos: (1...photosInGroup).map { previews[$0] })
        }
    }

    private var finishedScene: GuestScene {
        let pictures = page.map { [$0] } ?? (1...photosInGroup).compactMap { previews[$0] }
        let next = isWaitingForTap ? "Next group" : nil
        if copiesSent > 0, printMaker?.canPrint == true {
            let amount = PrintWords.amount(sheets: copiesSent, isStrip: groupIsStrip)
            let isOne = copiesSent == 1 && !groupIsStrip
            let more = groupIsStrip ? "Print 2 more strips" : "Print another copy"
            return .finished(pictures: pictures, title: "Printing now",
                             detail: isOne ? "Your print is on its way" : "\(amount) are on their way",
                             extraButton: canPrintExtra ? more : nil, nextButton: next)
        }
        if copiesSent > 0 || (copiesForGroup > 0 && page != nil && printMaker?.hasPrinter == true) {
            return .finished(pictures: pictures, title: "Your photos are saved",
                             detail: "Ask a team member for your print", extraButton: nil, nextButton: next)
        }
        return .finished(pictures: pictures, title: "All done", detail: "Your photos are saved. Thank you",
                         extraButton: nil, nextButton: next)
    }

    private func progress(at photo: Int) -> GroupProgress? {
        photosInGroup == 1 ? nil : GroupProgress(photos: (1...photosInGroup).map { previews[$0] }, current: photo)
    }

    private func cue(for photo: Int) -> String {
        // "Last one" would be wrong for a border with more than 4 photos.
        if photo == photosInGroup, photosInGroup > 1 { return "Last one, big finish" }
        return GroupSequence.cues[(photo - 1) % GroupSequence.cues.count]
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
        case .review where isWaitingForTap: return "\(place). Waiting for a tap. The space bar works too."
        case .review: return "\(place). Keeping this one unless a guest takes it again."
        case .making: return "Group \(group). Putting the photos together."
        case .finished:
            let prints = copiesSent == 0 ? "Nothing was printed." : "Sent to the printer: \(PrintWords.amount(sheets: copiesSent, isStrip: groupIsStrip))."
            return "Group \(group) is done. \(prints)" + (isWaitingForTap ? " Waiting for a tap." : "")
        }
    }
}
