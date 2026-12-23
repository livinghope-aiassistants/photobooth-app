import Foundation

/// Room for exactly one live-view frame.
///
/// The camera must reserve the slot before sending a frame, and the slot is
/// released once the frame reaches the screen. If the Mac is busy, the slot stays
/// full and newer frames are skipped, so no backlog builds up.
///
/// Two threads use this at once, so a lock makes them take turns.
final class FrameSlot: @unchecked Sendable {
    private let lock = NSLock()
    private var isFull = false

    /// Returns true if the slot was free. It is now yours until `release()`.
    func reserve() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if isFull { return false }
        isFull = true
        return true
    }

    func release() {
        lock.lock()
        isFull = false
        lock.unlock()
    }
}
