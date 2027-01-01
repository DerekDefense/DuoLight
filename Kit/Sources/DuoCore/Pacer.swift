import Foundation

/// Why a frame that arrived never got onto the screen.
public enum Passed: Int, CaseIterable, Sendable {
    /// It came too late, or together with newer ones.
    case network
    /// It took too long to decode.
    case decoder
    /// It was ready in time, and the screen didn't take it.
    case screen
    /// *Timing: Soonest* shows only the newest.
    case choice

    /// For the report, after a number.
    var words: String {
        switch self { case .network: "came late"; case .decoder: "decoded late"; case .screen: "not taken by the screen"; case .choice: "for a newer one" }
    }
}

/// Decides which frame goes on the screen at each refresh.
///
/// Frames leave the PC at a steady beat and arrive unevenly. The PC stamps each with its own clock, so the beat can be
/// rebuilt: every frame is due at its beat plus one shared delay, just long enough that nearly all frames make it.
public struct Pacer: Sendable {
    public enum Style: Sendable { case even, soonest }
    public struct Ready: Equatable, Sendable {
        /// The PC's time for the frame in microseconds.
        public var time = 0.0
        /// What is to blame if it isn't shown.
        public var ifPassed = Passed.screen
        public init() {}
    }

    public var style: Style
    private let frame: Double                      // microseconds between frames
    private var last: UInt32?, high: Int64 = 0      // the PC's clock runs around every 13 hours
    private var stamps: [Double] = [], beat: Double?
    private var delays = Recent(), ways = Recent(), works = Recent()
    private var offset: Double?
    private var notice: Double?
    private var lag: Double?
    private var free = 0.0, onTime = 0.0

    public init(style: Style, fps: Int) {
        self.style = style; frame = 1_000_000 / Double(max(fps, 1))
    }

    /// Notes a frame that has `arrived` in full, and is decoded `now`.
    public mutating func ready(stamp: UInt32, arrived: UInt64, at now: UInt64) -> Ready {
        let raw = unrolled(stamp)
        high = raw; last = stamp
        let time = steady(Double(raw) * 100 / 9), now = Double(now), arrived = Double(arrived)
        let delay = now - time
        // After a pause or a change of stream the old beat means nothing.
        if let offset, abs(delay - offset) > 500_000 {
            delays = Recent(); ways = Recent(); works = Recent()
            self.offset = nil; lag = nil; onTime = 0
        }
        delays.add(delay)
        let wanted = delays.worthwhile(most: frame * 1.5)
        if let now = offset { offset = now + min(max(wanted - now, -frame / 100), frame / 20) } else { offset = wanted }

        // Who is to blame if this one is passed over? The same work is done again on paper, with frames that come when they usually do.
        ways.add(arrived - time)
        onTime = max(onTime, min(arrived, time + ways.middle)) + max(0, now - max(arrived, free))
        free = now
        works.add(onTime - time)
        var ready = Ready()
        ready.time = time
        let late = delay - delays.middle, own = onTime - time - works.middle
        ready.ifPassed = late < frame / 4 ? (style == .soonest ? .choice : .screen) : own > late / 2 ? .decoder : .network
        return ready
    }

    /// Who is to blame for a frame that isn't even decoded.
    public func toBlame(stamp: UInt32, arrived: UInt64) -> Passed {
        Double(arrived) - Double(unrolled(stamp)) * 100 / 9 - ways.middle > frame / 4 ? .network : .decoder
    }

    private func unrolled(_ stamp: UInt32) -> Int64 { last.map { high + Int64(Int32(bitPattern: stamp &- $0)) } ?? 0 }

    /// The beat behind the stamps. The PC notes when it took the picture, which is a few milliseconds early or late,
    /// and taken literally that would put two frames into one refresh and none into the next.
    private mutating func steady(_ stamp: Double) -> Double {
        stamps.append(stamp)
        if stamps.count > 60 { stamps.removeFirst() }
        guard let beat, stamps.count > 8 else { self.beat = stamp; return stamp }
        let between = (stamp - stamps[0]) / Double(stamps.count - 1), expected = beat + between
        // The game itself stopped for a moment, or a frame was lost: go on from here.
        let next = abs(stamp - expected) > between * 0.75 ? stamp : expected + (stamp - expected) / 10
        self.beat = next
        return next
    }

    /// Which of the waiting frames, oldest first, to show at `target`. Older ones are passed over.
    ///
    /// The system asks a while before `target`, and only a frame that is ready by then can be shown. So this `notice`
    /// is part of the delay.
    ///
    /// Once a frame is up, the next ones keep the same distance behind the PC, so the beat holds. The distance is only
    /// chosen anew when it has become too short for frames to make it, or longer than it needs to be. Too short means exactly that:
    /// the PC's clock and the screen's are never quite the same, so every distance slowly shrinks or grows, and in the last
    /// millisecond before it is too short a frame would be missed again and again, for seconds.
    public mutating func choose(_ times: [Double], at target: UInt64, notice asked: Double, refresh: Double) -> Int? {
        // The system isn't always equally early, and the beat shouldn't follow that.
        let notice = self.notice.map { $0 + (asked - $0) / 30 } ?? asked
        self.notice = notice
        guard !times.isEmpty else { return nil }
        guard style == .even, let offset, times.count <= 6 else { lag = nil; return times.count - 1 }
        let target = Double(target), due = offset + notice
        if let lag, lag > due, lag < due + refresh * 1.125 {
            guard let index = times.lastIndex(where: { $0 <= target - lag + refresh / 2 }) else { return nil }
            self.lag = target - times[index]
            return index
        }
        guard let index = times.lastIndex(where: { $0 + due <= target }) else { return nil }
        lag = target - times[index]
        return index
    }
}

/// The frames that are decoded and wait for their refresh.
public struct Waiting<Frame> {
    public var pacer: Pacer
    private let figures: Figures?
    private var frames: [(frame: Frame, ready: Pacer.Ready)] = []

    public init(style: Pacer.Style, fps: Int, figures: Figures?) { pacer = Pacer(style: style, fps: fps); self.figures = figures }

    public mutating func add(_ frame: Frame, stamp: UInt32, arrived: UInt64, ready: UInt64) {
        frames.append((frame, pacer.ready(stamp: stamp, arrived: arrived, at: ready)))
        if frames.count > 8 { figures?.passed(frames.removeFirst().ready.ifPassed, at: ready) }
    }

    /// How many newer frames may wait behind one before it isn't decoded any more. By then it is too late for the screen, and it would
    /// only make the others late as well. A decoder that is a little too slow then loses a frame now and then, instead of falling
    /// behind by more than a tenth of a second.
    public static var mostBehind: Int { 3 }

    /// Notes a frame that was left out for that reason.
    public func leftOut(stamp: UInt32, arrived: UInt64, now: UInt64) { figures?.passed(pacer.toBlame(stamp: stamp, arrived: arrived), at: now) }

    /// The frame to show at `target`, or nil to leave the screen alone.
    public mutating func next(at target: UInt64, notice: Double, refresh: Double) -> Frame? {
        guard let index = pacer.choose(frames.map(\.ready.time), at: target, notice: notice, refresh: refresh) else { return nil }
        for one in frames[..<index] { figures?.passed(one.ready.ifPassed, at: target) }
        let frame = frames[index].frame
        frames.removeFirst(index + 1)
        return frame
    }

    public mutating func empty() { frames = [] }
}

/// The last few seconds of a delay.
struct Recent: Sendable {
    private var values: [Double] = [], sorted: [Double] = []

    mutating func add(_ value: Double) {
        values.append(value)
        sorted.insert(value, at: place(value))
        if values.count > 240 { sorted.remove(at: place(values.removeFirst())) }
    }
    /// The first place that isn't smaller.
    private func place(_ value: Double) -> Int {
        var low = 0, high = sorted.count
        while low < high { let middle = (low + high) / 2; if sorted[middle] < value { low = middle + 1 } else { high = middle } }
        return low
    }

    var middle: Double { sorted.isEmpty ? 0 : sorted[sorted.count / 2] }

    /// How long to wait for frames: as long as it pays. Two milliseconds more for everything are worth one frame in a hundred that isn't
    /// missed. At least long enough for 97 of 100, and never more than `most` beyond the fastest: one slow frame may not hold the game back.
    func worthwhile(most: Double) -> Double {
        guard let fastest = sorted.first else { return 0 }
        let limit = fastest + most
        var best = sorted[min(sorted.count - 1, sorted.count * 97 / 100)], cost = Double.infinity
        guard best < limit else { return limit }
        for i in (sorted.count * 97 / 100)..<sorted.count where sorted[i] <= limit {
            let missed = Double(sorted.count - 1 - i) / Double(sorted.count), now = sorted[i] + missed * 200_000
            if now < cost { cost = now; best = sorted[i] }
        }
        return best
    }
}
