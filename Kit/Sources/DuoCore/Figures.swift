import Foundation

/// Measures what really arrives and what really reaches the screen. Every figure the app shows comes from here.
public final class Figures: @unchecked Sendable {
    public struct Reading: Equatable, Sendable {
        public var codec: Codec?
        /// From the video's own headers.
        public var picture: PictureFacts?
        public var channels = 0
        public var arrivingFPS = 0.0, shownFPS = 0.0, megabits = 0.0
        /// Milliseconds: the PC's capture and encoding, the network one way, gathering a frame's packets, decoding, waiting for the screen.
        public var pc: Double?, network: Double?, gather = 0.0, decode = 0.0, screen = 0.0
        /// The slowest 1% of decodes.
        public var slowDecode = 0.0
        public var lostFrames = 0, skippedFrames = 0
        /// Pieces rebuilt from the loss protection, and how many there were in all.
        public var repaired = 0, pieces = 0
        /// How uneven the shown frames are: the spread of the time between them.
        public var unevenness = 0.0
        /// Added up from the parts above. Leaves out the controller's own radio and the screen's own response.
        public var total: Double { (pc ?? 0) + (network ?? 0) + gather + decode + screen }
        /// Since the stream began.
        public var arrivedFrames = 0, decodedFrames = 0
        public init() {}
    }

    struct Moment { var at: UInt64; var bytes = 0; var gather = 0.0; var pc: Double? }
    struct Shown { var at: UInt64; var decode: Double; var wait: Double }

    private let lock = NSLock()
    private var arrived: [Moment] = [], shown: [Shown] = []
    private var reading = Reading()
    private var lastNumber = 0
    private let window: UInt64 = 2_000_000

    public init() {}

    func began(codec: Codec, tenBit: Bool, fullColour: Bool) {
        lock.withLock {
            reading.codec = codec
            // PyroWave has no header to read these from; its decoder is made for exactly this.
            if codec == .pyrowave { reading.picture = PictureFacts(bits: tenBit ? 10 : 8, fullColour: fullColour) }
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
            if let facts { reading.picture = facts }
            if lastNumber > 0, frame.number > lastNumber + 1 { reading.lostFrames += frame.number - lastNumber - 1 }
            lastNumber = frame.number
            reading.arrivedFrames += 1
            arrived.append(Moment(at: frame.lastPacket, bytes: frame.wireBytes, gather: Double(frame.lastPacket &- frame.firstPacket) / 1000, pc: frame.pcMilliseconds))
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

    public func shown(at: UInt64, decode: Double, wait: Double) {
        lock.withLock {
            shown.append(Shown(at: at, decode: decode, wait: wait))
            shown.removeAll { $0.at + window < at }
        }
    }

    /// A frame was put together and is ready to be shown.
    public func decoded() { lock.withLock { reading.decodedFrames += 1 } }

    public func skipped() { lock.withLock { reading.skippedFrames += 1 } }

    public func read(now: UInt64, roundTrip: Double?, repaired: (pieces: Int, of: Int)? = nil) -> Reading {
        lock.withLock {
            var r = reading
            let since = now > window ? now - window : 0
            let a = arrived.filter { $0.at >= since }, s = shown.filter { $0.at >= since }
            r.arrivingFPS = Self.rate(a.map(\.at))
            r.shownFPS = Self.rate(s.map(\.at))
            if let first = a.first, let last = a.last, last.at > first.at {
                r.megabits = Double(a.dropFirst().reduce(0) { $0 + $1.bytes }) * 8 / Double(last.at - first.at)
            }
            r.gather = Self.mean(a.map(\.gather))
            let pc = a.compactMap(\.pc)
            r.pc = pc.isEmpty ? nil : Self.mean(pc)
            r.network = roundTrip.map { $0 / 2 }
            if let repaired { r.repaired = repaired.pieces; r.pieces = repaired.of }
            r.decode = Self.mean(s.map(\.decode))
            r.slowDecode = s.map(\.decode).sorted().dropLast(s.count / 100).last ?? 0
            r.screen = Self.mean(s.map(\.wait))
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
