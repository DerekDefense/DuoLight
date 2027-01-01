import Foundation

/// Decides how long to wait before a frame is chosen for the next refresh.
///
/// The system asks for a picture well before it needs it. Whatever is ready then would be drawn at once, and a frame that gets ready a
/// moment later waits for the refresh after. So the choice is put off until there is just enough time left to draw: as much as nearly
/// all of the last few seconds took, and a reserve, which grows when a picture isn't drawn in time all the same.
/// All times in microseconds.
public struct Latch: Sendable {
    static let least = 1000.0, most = 6000.0
    private var times: [Double] = [], reserve = Latch.least
    /// The wait that is used now. It grows slowly, because each frame that is shown gets its place by it.
    public private(set) var pause = 0.0
    private var ahead: Double?, told: Double?, count = 0

    public init() {}

    /// From the choice until the picture was drawn.
    public mutating func drew(in time: Double) {
        guard time > 0 else { return }
        times.append(time)
        if times.count > 240 { times.removeFirst() }
    }

    /// A picture was chosen after a wait of `pause`, and then not drawn in time. Without a wait, that isn't the wait's fault. Nor is it when
    /// the picture was drawn in time and the system showed it late, which mustn't be told here: it happens, and waiting less wouldn't help.
    public mutating func missed(after pause: Double) {
        guard pause > 0 else { return }
        reserve = min(reserve + 1000, Self.most)
    }

    /// How long to wait now, with so much time left until the picture has to be drawn.
    public mutating func wait(left: Double) -> Double {
        reserve = max(reserve - 0.14, Self.least)       // a millisecond a minute at 120 Hz
        guard times.count >= 60 else { pause = 0; return 0 }
        let slowest = times.sorted()[times.count - 1 - times.count / 100]
        pause = max(0, min(left - slowest - reserve, pause + 10))
        return pause
    }

    /// How many refreshes ahead the system asks, when that has become clearly different, for the log.
    public mutating func asked(ahead now: Double, refresh: Double) -> Double? {
        let mean = ahead.map { $0 + (now / refresh - $0) / 60 } ?? now / refresh
        ahead = mean; count += 1
        guard count > 120, told.map({ abs($0 - mean) > 0.6 }) ?? true else { return nil }
        told = mean
        return mean
    }
}
