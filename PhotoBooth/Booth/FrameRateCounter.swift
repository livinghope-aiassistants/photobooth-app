import Foundation

/// Measures how many frames were really shown per second.
struct FrameRateCounter {
    private var times: [TimeInterval] = []
    private let window: TimeInterval = 2

    mutating func recordFrame(at time: TimeInterval) {
        times.append(time)
        times.removeAll { $0 < time - window }
    }

    /// Average frames per second over the last two seconds.
    func rate(at time: TimeInterval) -> Double {
        let recent = times.filter { $0 >= time - window }
        guard let first = recent.first, let last = recent.last, last > first else { return 0 }
        // Ten frames have nine gaps between them, so count the gaps.
        return Double(recent.count - 1) / (last - first)
    }

    mutating func reset() {
        times.removeAll()
    }
}
