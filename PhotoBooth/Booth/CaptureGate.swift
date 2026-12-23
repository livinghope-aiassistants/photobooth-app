import Foundation

/// Decides whether a capture may start.
///
/// It is like a turnstile: one click goes through, and further clicks are ignored
/// until that photo is finished. This prevents accidental double photos.
struct CaptureGate: Equatable {
    enum State: Equatable {
        case ready
        case capturing
        case reviewing
    }

    private(set) var state = State.ready

    /// Returns true if a new capture may start now.
    mutating func beginCapture() -> Bool {
        guard state == .ready else { return false }
        state = .capturing
        return true
    }

    mutating func beginReview() {
        state = .reviewing
    }

    mutating func reset() {
        state = .ready
    }
}
