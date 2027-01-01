import CEngine
import Foundation

// The test of the decoder: what the times of a run say, which bitrates of PyroWave are tried, and what the network test and this one
// advise together. The app decodes a clip (see Clips.swift), in a loop for as long as the run is to last, and notes two times a frame.

/// One frame of a run, in microseconds on any clock: when it was handed to the decoder, and when it could be shown, or nil if it never was.
public struct DecodeTime: Equatable, Sendable {
    public var handed: UInt64
    public var ready: UInt64?
    public init(handed: UInt64, ready: UInt64?) { self.handed = handed; self.ready = ready }
}

public struct DecodeResult: Codable, Equatable, Sendable {
    public var fps = 0, frames = 0
    /// Milliseconds from handing a frame over to having its picture: usually, and the worst of 100.
    public var usual = 0.0, worst = 0.0
    /// Frames that weren't ready in time, or not at all.
    public var late = 0
    /// How much longer a frame took at the end of the run than at its start, in milliseconds.
    public var behind = 0.0
    /// How many frames a second it gets through. For a chip that works on several at once this is only right when the frames were
    /// handed over as fast as it took them; at a stream's pace it is at least this.
    public var could = 0.0
    /// For a run of 20 s and more: by how many percent a frame took longer in its last fifth than in its first, as a warm chip does.
    public var slower: Double?
    public var holds = false

    /// The result in one sentence.
    public var sentence: String {
        if holds {
            let spare = 1000 / Double(max(fps, 1)) - usual
            // A chip that works on several frames at once may take longer than a frame's time and still keep up.
            return spare >= 0.05 ? String(format: "Holds %d fps, with %.1f ms to spare", fps, spare) : "Holds \(fps) fps"
        }
        if could == 0 { return "Nothing was decoded" }
        return could < Double(fps) ? String(format: "Too slow for %d fps: about %.0f", fps, could) : "Doesn’t hold \(fps) fps: \(late) of \(frames) frames late"
    }

    public var words: String {
        String(format: "%.1f ms a frame, %.1f at worst, %d of %d late, %.0f a second", usual, worst, late, frames, could) + (slower.map { String(format: ", %.0f%% slower by the end", max($0, 0)) } ?? "")
    }
}

public enum DecodeJudge {
    static let mostLate = 0.01, long = 20.0

    /// Judges a run that was to show `fps` frames a second. The first few don't count: the decoder is still getting ready.
    /// `fast`: the times of a short run as fast as the decoder takes them, which says what it could do.
    public static func judge(_ times: [DecodeTime], fps: Int, fast: [DecodeTime] = []) -> DecodeResult {
        var result = DecodeResult()
        result.fps = fps
        let counted = Array(times.dropFirst(min(4, times.count / 8)))
        result.frames = counted.count
        let done = counted.compactMap { one in one.ready.map { (handed: one.handed, ready: $0, took: Double($0 &- min($0, one.handed)) / 1000) } }
        guard !done.isEmpty, fps > 0 else { result.late = counted.count; return result }
        let interval = 1000 / Double(fps), took = done.map(\.took), sorted = took.sorted()
        result.usual = sorted[sorted.count / 2]
        result.worst = sorted[min(sorted.count - 1, sorted.count * 99 / 100)]
        // One that works on several at once may always take longer than a frame's time. Late is then one that takes longer than it usually does.
        let limit = max(interval, result.usual + interval / 2)
        result.late = counted.count - done.count + took.filter { $0 > limit }.count

        func middle(_ part: ArraySlice<Double>) -> Double { part.sorted()[part.count / 2] }
        let quarter = max(1, took.count / 4)
        result.behind = max(0, middle(took.suffix(quarter)) - middle(took.prefix(quarter)))

        // The time in which it had at least one frame to work on.
        var busy: UInt64 = 0, until: UInt64 = 0
        for one in done.sorted(by: { $0.handed < $1.handed }) where one.ready > until {
            busy += one.ready - max(one.handed, until)
            until = one.ready
        }
        result.could = busy > 0 ? Double(done.count) * 1_000_000 / Double(busy) : 0

        if let first = done.first, let last = done.last, Double(last.handed &- first.handed) / 1e6 >= long {
            let fifth = max(1, took.count / 5)
            result.slower = (middle(took.suffix(fifth)) / max(middle(took.prefix(fifth)), 0.001) - 1) * 100
        }
        result.holds = Double(result.late) <= Double(counted.count) * mostLate && result.behind < interval
        if !fast.isEmpty { result.could = max(result.could, judge(fast, fps: fps).could) }
        return result
    }
}

/// Looks for the largest bitrate of PyroWave that the decoder holds, with as few clips as can be: each takes the PC some seconds.
/// Ask for a clip of `next` Mbps, decode it, tell what came of it, until `next` is nil.
public struct DecoderClimb: Sendable {
    public static let steps = Dials.megabits.map(Int.init).filter { $0 >= 300 }
    private let steps: [Int]

    public private(set) var next: Int?
    /// The largest that held. 0 if none did, not even 300.
    public private(set) var held = 0
    private var at = 0, low = -1, high = 0, leapt = false

    /// `start`: the network test's advice, where there is one. Nothing above `most` is tried.
    public init(start: Int? = nil, most: Int = .max) {
        steps = Self.steps.filter { $0 <= most }
        guard !steps.isEmpty else { return }
        high = steps.count
        at = steps.lastIndex { $0 <= start ?? 800 } ?? 0
        next = steps[at]
    }

    public mutating func saw(holds: Bool) {
        guard next != nil else { return }
        if holds { low = at; held = steps[at] } else { high = at }
        guard high - low > 1 else { next = nil; return }
        // Two steps further first, as it's often close, and after that halfway.
        if !leapt, high == steps.count { at = min(at + 2, high - 1) }
        else if !leapt, low < 0 { at = max(at - 2, 0) }
        else { at = (low + high) / 2 }
        leapt = true
        next = steps[at]
    }
}

/// What to set, going by both tests.
public struct Advice: Codable, Equatable, Sendable {
    public var codec: Codec
    public var megabits: Int
    /// For each codec that can be used: the lower of what the network carries and what the decoder holds.
    public var each: [Codec: Int]

    /// Least bitrate at which PyroWave is worth it.
    public static let leastForPyroWave = 300
    /// The most that the chips' own codecs are advised while the decoder wasn't tested with them. The network may carry far more than
    /// they can decode.
    public static let mostUntested = 300

    /// What the device can decode and the PC can make.
    public static func codecs(_ ability: Ability, _ pc: PCInfo) -> [Codec] {
        Codec.allCases.filter { codec in
            switch codec {
            case .h264: true
            case .hevc: pc.codecs & SCM_HEVC != 0
            case .av1: ability.av1 && pc.codecs & SCM_AV1_MAIN8 != 0
            case .pyrowave: ability.pyrowave && pc.codecs & SCM_PYROWAVE != 0
            }
        }
    }

    /// `network`: the network test's advice. `decoder`: for each codec that the decoder was tested with, the largest bitrate that held,
    /// 0 if none did. PyroWave is only advised once it was tested; the chips' own codecs go by the network until they are, up to
    /// `mostUntested`.
    public init?(network: Int, decoder: [Codec: Int], codecs: [Codec]) {
        var each: [Codec: Int] = [:]
        for codec in codecs {
            guard let held = decoder[codec] ?? (codec == .pyrowave ? nil : Self.mostUntested), held > 0 else { continue }
            each[codec] = Int(Dials.megabits.last { Int($0) <= min(network, held) } ?? Dials.megabits[0])
        }
        let pyro = each[.pyrowave].flatMap { $0 >= Self.leastForPyroWave ? Codec.pyrowave : nil }
        guard let codec = pyro ?? [Codec.hevc, .av1, .h264].first(where: { each[$0] != nil }), let megabits = each[codec] else { return nil }
        self.codec = codec; self.megabits = megabits; self.each = each
    }
}
