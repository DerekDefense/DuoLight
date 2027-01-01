import Foundation

/// Measures what really arrives and what really reaches the screen. Every figure the app shows comes from here.
public final class Figures: @unchecked Sendable {
    public struct Reading: Equatable, Sendable {
        public var codec: Codec?
        /// From the video's own headers.
        public var picture: PictureFacts?
        public var channels = 0
        public var arrivingFPS = 0.0, shownFPS = 0.0
        /// What the PC sent, with the frames that were lost on the way.
        public var madeFPS = 0.0
        /// Shown in the last second alone, so that a short dip can be seen.
        public var shownLately = 0.0
        /// Everything that arrives for the picture, with its loss protection.
        public var megabits = 0.0
        /// Milliseconds: the PC's capture and encoding, the network one way, gathering a frame's packets, decoding, waiting for the screen.
        public var pc: Double?, network: Double?, gather = 0.0, decode = 0.0, screen = 0.0
        /// What the decoder needs for one frame, without the time that a frame waited for the one before it. And the slowest in a hundred.
        /// For HEVC, AV1 and H.264, which work on several at once, it is the time from one finished frame to the next at most.
        public var work = 0.0, slowWork = 0.0
        public var lostFrames = 0
        /// Frames that arrived and were never shown, by `Passed`. All of them, and those of the last two seconds.
        public var passed = Tally(), passedLately = Tally()
        /// Shown, but at least half a refresh later than planned.
        public var drawnLate = 0
        public var skippedFrames: Int { passed.sum }
        /// Of those that weren't taken by the screen: drawn, and then dropped by the system.
        public var dropped = 0
        /// Milliseconds, both within `screen`: how long before a refresh the system asks for its picture, and how much later it was chosen.
        public var ahead = 0.0, pause = 0.0
        /// How long after the system's call the picture was on the screen.
        public var after = 0.0
        /// Milliseconds from the choice until the picture was drawn, and how much of it the graphics chip was still busy with something else.
        public var draw = 0.0, drawWait = 0.0
        /// How warm the device is.
        public var heat = Heat.normal, savesPower = false
        /// Lost in the last ten seconds.
        public var lostLately = 0
        /// Pieces rebuilt from the loss protection, and how many there were in all.
        public var repaired = 0, pieces = 0
        /// How often in the last ten seconds the network held the picture up, and the longest time in milliseconds.
        public var pauses = 0, longestPause = 0.0
        /// How uneven the shown frames are: the spread of the time between them.
        public var unevenness = 0.0
        /// Added up from the parts above. Leaves out the controller's own radio and the screen's own response.
        public var total: Double { (pc ?? 0) + (network ?? 0) + gather + decode + screen }
        /// Since the stream began.
        public var arrivedFrames = 0, decodedFrames = 0
        /// The codec that arrives, once a picture in it has been decoded. Before that, nil.
        public internal(set) var decodedCodec: Codec?
        public init() {}

        /// For the report: what reached the screen, and where the delay comes from.
        public var shownWords: String {
            String(format: "%.1f fps, %.1f ms uneven, %d lost, ", shownFPS, unevenness, lostFrames) + passed.words
                + String(format: ", %d dropped by the system, %d drawn late, %d pauses up to %.0f ms lately", dropped, drawnLate, pauses, longestPause)
        }
        public var delayWords: String {
            String(format: "%.1f ms: PC %.1f, network %.1f, gathering %.1f, decoding %.1f, screen %.1f (asked %.1f ahead, there after %.1f, chosen %.1f later, drawn in %.1f of which %.1f waiting). The decoder needs %.1f a frame, %.1f at worst",
                   total, pc ?? -1, network ?? -1, gather, decode, screen, ahead, after, pause, draw, drawWait, work, slowWork)
        }
        public var heatWords: String { heat.words + (savesPower ? ", Low Power Mode" : "") }
        /// The three in one line, every so often while playing.
        public var playing: String { String(format: "%.1f fps arrived at %.0f Mbps. Shown: ", arrivingFPS, megabits) + shownWords + ". Delay: " + delayWords + ". Heat: " + heatWords }
    }

    /// The four steps in which the system tells how warm the device is. From the third on, it slows the chip down.
    public enum Heat: Int, Comparable, Sendable {
        case normal, warm, hot, critical
        public static func < (a: Heat, b: Heat) -> Bool { a.rawValue < b.rawValue }
        var words: String { switch self { case .normal: "normal"; case .warm: "warm"; case .hot: "hot"; case .critical: "too hot" } }
    }

    /// How many frames were passed over, and why.
    public struct Tally: Equatable, Sendable {
        private var counts = [Int](repeating: 0, count: Passed.allCases.count)
        public init() {}
        public subscript(_ why: Passed) -> Int { get { counts[why.rawValue] } set { counts[why.rawValue] = newValue } }
        public var sum: Int { counts.reduce(0, +) }
        /// "31 skipped (24 came late, 2 decoded late)".
        public var words: String {
            let parts = Passed.allCases.compactMap { why in self[why] == 0 ? nil : "\(self[why]) \(why.words)" }
            return "\(sum) skipped" + (parts.isEmpty ? "" : " (" + parts.joined(separator: ", ") + ")")
        }
    }

    struct Moment { var at: UInt64; var number = 0; var bytes = 0; var gather = 0.0; var pc: Double? }
    struct Shown { var at: UInt64; var decode: Double; var wait: Double; var ahead = 0.0, pause = 0.0, after = 0.0 }

    private let lock = NSLock()
    private var arrived: [Moment] = [], shown: [Shown] = []
    private var works: [(at: UInt64, took: Double)] = [], free: UInt64 = 0
    private var draws: [(at: UInt64, took: Double, waited: Double)] = []
    private var passes: [(at: UInt64, why: Passed)] = []
    private var state: (@Sendable () -> (heat: Heat, savesPower: Bool))?
    private var reading = Reading()
    /// When the last frame before the present codec came. The decoder may still hand on what came up to then.
    private var lastOfOldCodec: UInt64 = 0
    private var lastNumber = 0
    private var first: (@Sendable () -> Void)?
    private var losses: [(at: UInt64, frames: Int)] = []
    private var received: [(at: UInt64, bytes: UInt32)] = []
    private var pauses = Pauses()
    private let window: UInt64 = 2_000_000

    public init() {}

    func began(codec: Codec, tenBit: Bool, fullColour: Bool) {
        lock.withLock {
            reading.codec = codec
            reading.decodedCodec = nil; lastOfOldCodec = arrived.last?.at ?? 0
            // PyroWave has no header to read these from; its decoder is made for exactly this.
            // Its first frame says whether it is HDR. Until then that stays as it was, because the screen's brightness goes by it.
            if codec == .pyrowave { reading.picture = PictureFacts(bits: tenBit ? 10 : 8, fullColour: fullColour, transfer: reading.picture?.transfer) }
        }
    }
    func sound(channels: Int) { lock.withLock { reading.channels = channels } }

    func arrived(_ frame: EncodedFrame, codec: Codec) {
        var facts: PictureFacts?
        if frame.isKey {
            if codec == .h264 { facts = frame.parameterSets.first { $0.first.map { $0 & 0x1f == 7 } ?? false }.flatMap { PictureFacts(h264: $0) } }
            else if codec == .hevc { facts = frame.parameterSets.first { $0.first.map { $0 >> 1 & 0x3f == 33 } ?? false }.flatMap { PictureFacts(hevc: $0) } }
            if codec == .pyrowave { facts = PictureFacts(pyrowave: UnsafeRawBufferPointer(start: frame.data, count: frame.length), like: lock.withLock { reading.picture }) }
            if codec == .av1 { facts = PictureFacts.av1(UnsafeRawBufferPointer(start: frame.data, count: frame.length))?.facts }
        }
        lock.withLock {
            if var facts {
                // These headers aren't read as far as the transfer function, and the decoder names it only when they are new. A key frame
                // with the same headers, as after a loss, would pass for SDR.
                if codec == .hevc || codec == .h264 { facts.transfer = reading.picture?.transfer }
                reading.picture = facts
            }
            if lastNumber > 0, frame.number > lastNumber + 1 {
                reading.lostFrames += frame.number - lastNumber - 1
                losses.append((frame.lastPacket, frame.number - lastNumber - 1))
            }
            lastNumber = frame.number
            reading.arrivedFrames += 1
            pauses.arrived(stamp: frame.stamp, at: frame.lastPacket, pc: frame.pcMilliseconds ?? 0)
            arrived.append(Moment(at: frame.lastPacket, number: frame.number, bytes: frame.wireBytes, gather: Double(frame.lastPacket &- frame.firstPacket) / 1000, pc: frame.pcMilliseconds))
            arrived.removeAll { $0.at + window < frame.lastPacket }
        }
    }

    /// For the picture built into the app, which arrives from nowhere.
    public func playing(sample: PictureFacts) { lock.withLock { reading.codec = .hevc; reading.picture = sample } }
    public func sampleArrived(bytes: Int, at now: UInt64) {
        lock.withLock { arrived.append(Moment(at: now, bytes: bytes)); arrived.removeAll { $0.at + window < now } }
    }

    /// The decoder knows more than the headers for some codecs, such as the size after cropping.
    public func seen(_ facts: PictureFacts) { lock.withLock { reading.picture = facts } }

    /// `late`: at least half a refresh after it was meant to be. `ahead` and `pause` as in `Reading`.
    public func shown(at: UInt64, decode: Double, wait: Double, late: Bool = false, ahead: Double = 0, pause: Double = 0, after: Double = 0) {
        lock.withLock {
            if late { reading.drawnLate += 1 }
            shown.append(Shown(at: at, decode: decode, wait: wait, ahead: ahead, pause: pause, after: after))
            shown.removeAll { $0.at + window < at }
        }
    }

    /// How many whole frames have arrived, and how many were put together.
    var counts: (arrived: Int, decoded: Int) { lock.withLock { (reading.arrivedFrames, reading.decodedFrames) } }
    /// Called once, with the first frame that is put together.
    var firstDecoded: (@Sendable () -> Void)? { get { lock.withLock { first } } set { lock.withLock { first = newValue } } }

    /// A frame that had `arrived` was put together by `ready`, and can be shown.
    public func decoded(arrived: UInt64, ready: UInt64) {
        let call = lock.withLock { () -> (@Sendable () -> Void)? in
            defer { first = nil }
            reading.decodedFrames += 1
            if arrived > lastOfOldCodec { reading.decodedCodec = reading.codec }
            // The next frame may have come long before the decoder was free for it.
            works.append((ready, Double(ready &- min(ready, max(arrived, free))) / 1000)); free = ready
            works.removeAll { $0.at + window < ready }
            return first
        }
        call?()
    }

    /// Asked with every reading: the system tells how warm the device is, and this package doesn't know the system.
    public func watch(_ state: @escaping @Sendable () -> (heat: Heat, savesPower: Bool)) { lock.withLock { self.state = state } }

    /// Leaves out what was lost or late up to now. After a change, only what comes from then on says something about it.
    public func forgetTroubles() { lock.withLock { losses = []; pauses.forget() } }

    /// A picture was drawn by `at`, so long after it was chosen. `waited` is the part before the graphics chip began.
    public func drew(at: UInt64, took: Double, waited: Double) {
        lock.withLock {
            draws.append((at, took, waited))
            draws.removeAll { $0.at + window < at }
        }
    }

    /// It was drawn, and the system never showed it.
    public func dropped(at: UInt64) {
        lock.withLock { reading.dropped += 1 }
        passed(.screen, at: at)
    }

    public func passed(_ why: Passed, at: UInt64) {
        lock.withLock {
            reading.passed[why] += 1
            passes.append((at, why))
            passes.removeAll { $0.at + window < at }
        }
    }

    /// `received`: the engine's count of bytes so far. It starts again at 0 after 4 GB.
    public func read(now: UInt64, roundTrip: Double?, repaired: (pieces: Int, of: Int)? = nil, received bytes: UInt32? = nil) -> Reading {
        lock.withLock {
            var r = reading
            losses.removeAll { $0.at + 10_000_000 < now }
            r.lostLately = losses.reduce(0) { $0 + $1.frames }
            let since = now > window ? now - window : 0
            let a = arrived.filter { $0.at >= since }, s = shown.filter { $0.at >= since }
            r.arrivingFPS = Self.rate(a.map(\.at))
            r.shownFPS = Self.rate(s.map(\.at))
            r.shownLately = Self.rate(s.map(\.at).filter { $0 + 1_000_000 >= now })
            if let first = a.first, let last = a.last, last.at > first.at { r.madeFPS = max(0, Double(last.number - first.number)) * 1_000_000 / Double(last.at - first.at) }
            if let first = a.first, let last = a.last, last.at > first.at {
                r.megabits = Double(a.dropFirst().reduce(0) { $0 + $1.bytes }) * 8 / Double(last.at - first.at)
            }
            if let bytes {
                received.append((now, bytes))
                received.removeAll { $0.at + window < now }
                if let first = received.first, now > first.at { r.megabits = Double(bytes &- first.bytes) * 8 / Double(now - first.at) }
            }
            (r.pauses, r.longestPause) = pauses.read(now: now)
            r.gather = Self.mean(a.map(\.gather))
            let pc = a.compactMap(\.pc)
            r.pc = pc.isEmpty ? nil : Self.mean(pc)
            r.network = roundTrip.map { $0 / 2 }
            if let repaired { r.repaired = repaired.pieces; r.pieces = repaired.of }
            r.decode = Self.mean(s.map(\.decode))
            let w = works.filter { $0.at >= since }.map(\.took)
            r.work = Self.mean(w)
            r.slowWork = w.sorted().dropLast(w.count / 100).last ?? 0
            for one in passes where one.at >= since { r.passedLately[one.why] += 1 }
            if let state { (r.heat, r.savesPower) = state() }
            r.screen = Self.mean(s.map(\.wait)); r.ahead = Self.mean(s.map(\.ahead)); r.pause = Self.mean(s.map(\.pause)); r.after = Self.mean(s.map(\.after))
            let d = draws.filter { $0.at >= since }
            r.draw = Self.mean(d.map(\.took)); r.drawWait = Self.mean(d.map(\.waited))
            let gaps = zip(s.dropFirst(), s).map { Double($0.at &- $1.at) / 1000 }, middle = Self.mean(gaps)
            r.unevenness = gaps.count > 1 ? Self.mean(gaps.map { ($0 - middle) * ($0 - middle) }).squareRoot() : 0
            return r
        }
    }

    static func rate(_ times: [UInt64]) -> Double {
        guard let first = times.first, let last = times.last, last > first else { return 0 }
        return Double(times.count - 1) * 1_000_000 / Double(last - first)
    }
    static func mean(_ values: [Double]) -> Double { values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count) }
}

/// Finds the moments when the network held frames back. What counts is how much later than the quickest a frame came,
/// by the PC's own stamps, so that a game that draws unevenly isn't taken for bad Wi-Fi.
struct Pauses {
    private var last: UInt32?, ticks: Int64 = 0
    private var delays: [(at: UInt64, delay: Double)] = []

    /// `stamp` counts 90,000 to the second, `at` is in microseconds, `pc` is what the PC itself needed, in milliseconds.
    mutating func arrived(stamp: UInt32, at: UInt64, pc: Double) {
        if let last { ticks += Int64(Int32(bitPattern: stamp &- last)) }
        last = stamp
        delays.append((at, Double(at) / 1000 - Double(ticks) / 90 - pc))
    }

    mutating func forget() { delays = [] }

    mutating func read(now: UInt64) -> (count: Int, longest: Double) {
        delays.removeAll { $0.at + 10_000_000 < now }
        guard let quickest = delays.map(\.delay).min() else { return (0, 0) }
        var count = 0, longest = 0.0, held = false
        for one in delays {
            let late = one.delay - quickest
            if late > 20 { if !held { count += 1 }; held = true; longest = max(longest, late) }
            else if late < 10 { held = false }
        }
        return (count, longest)
    }
}
