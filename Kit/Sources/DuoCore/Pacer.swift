import Foundation

/// Decides which frame goes on the screen at each refresh.
///
/// Frames leave the PC at a steady beat and arrive unevenly. The PC stamps each with its own clock, so the beat can be
/// rebuilt: every frame is due at its stamp plus one shared delay, just long enough that nearly all frames make it.
public struct Pacer: Sendable {
    public enum Style: Sendable { case even, soonest }
    public var style: Style
    private let frame: Double                      // microseconds between frames
    private var last: UInt32?, high: Int64 = 0      // the PC's clock runs around every 13 hours
    private var delays: [Double] = []
    private var offset: Double?
    private var lag: Double?

    public init(style: Style, fps: Int) { self.style = style; frame = 1_000_000 / Double(max(fps, 1)) }

    /// Notes a frame that is ready, and returns the PC's time for it in microseconds.
    public mutating func ready(stamp: UInt32, at now: UInt64) -> Double {
        if let last { high += Int64(Int32(bitPattern: stamp &- last)) }
        last = stamp
        let time = Double(high) * 100 / 9
        let delay = Double(now) - time
        // After a pause or a change of stream the old beat means nothing.
        if let offset, abs(delay - offset) > 500_000 { delays = []; self.offset = nil; lag = nil }
        delays.append(delay)
        if delays.count > 240 { delays.removeFirst() }
        let sorted = delays.sorted()
        let fastest = sorted[0], most = sorted[min(sorted.count - 1, sorted.count * 97 / 100)]
        // One slow frame may not hold the game back for long: never wait more than a frame and a half beyond the fastest.
        let wanted = min(most, fastest + frame * 1.5)
        if let now = offset { offset = now + min(max(wanted - now, -frame / 100), frame / 20) } else { offset = wanted }
        return time
    }

    /// Which of the waiting frames, oldest first, to show at `target`. Older ones are passed over.
    ///
    /// Once a frame is up, the next ones keep the same distance behind the PC, so the beat holds. The distance is only
    /// chosen anew when it has become too short for frames to make it, or longer than it needs to be.
    public mutating func choose(_ times: [Double], at target: UInt64, refresh: Double) -> Int? {
        guard !times.isEmpty else { return nil }
        guard style == .even, let offset, times.count <= 6 else { lag = nil; return times.count - 1 }
        let target = Double(target), slack = refresh / 8
        if let lag, lag > offset - slack, lag < offset + refresh + slack {
            guard let index = times.lastIndex(where: { $0 <= target - lag + refresh / 2 }) else { return nil }
            self.lag = target - times[index]
            return index
        }
        guard let index = times.lastIndex(where: { $0 + offset <= target }) else { return nil }
        lag = target - times[index]
        return index
    }
}
