import CEngine
import Foundation

// What the network test counts, how a step is judged, which bitrates are tried, and what comes of it. Nothing here talks to anybody:
// see Trial.swift for that. All bitrates are what the setting Bitrate means: everything on the wire, repair included.

/// One burst of packets, sent as a frame of a stream would be. Times are in nanoseconds: `sent` by the PC's clock, `first` and `last`
/// by this device's.
public struct Burst: Equatable, Sendable {
    public var sent: Int64 = 0, first: Int64 = 0, last: Int64 = 0
    /// Packets that the burst had, and those that came by the block that each would be in. 0 and empty when nothing came at all.
    public var count = 0, got: [Int] = []
    public init() {}
    public init(sent: Int64, first: Int64, last: Int64, count: Int, got: [Int]) {
        self.sent = sent; self.first = first; self.last = last; self.count = count; self.got = got
    }
}

/// Everything that came of one step.
public struct StepData: Equatable, Sendable {
    public var megabits = 0, milliseconds = 1000, fps = 120, protection = 20
    /// How many packets the PC was to put into each burst.
    public var perBurst = 1
    public var bursts: [Burst] = []
    public var packets = 0
    /// What the PC says that it sent. Nil if that didn't arrive.
    public var sentPackets: Int?, sentBursts: Int?
    public var ping: Double?, loadedPing: Double?
    public init() {}
    /// How many bursts the step was to have.
    public var asked: Int { max(1, milliseconds * fps / 1000) }
}

/// How DuoShine cuts a frame into blocks, each of which its repair data can mend on its own.
public struct Cut: Equatable, Sendable {
    public let blocks: Int
    /// The protection that a frame of this size still gets.
    public let percent: Int

    public static let packetBytes = 1408
    /// As DuoShine counts the packets of one burst of a test.
    public static func packets(kilobits: Int, protection: Int, fps: Int) -> Int {
        max(1, (kilobits * 125 * (100 + protection) / 100 / fps + packetBytes - 1) / packetBytes)
    }

    /// For a frame that with its protection is `packets` large. A block has at most 255 packets and a frame four blocks, so a large frame
    /// gets less protection than was asked for, and a very large one none. The rule is DuoShine's `protection_that_fits`.
    public init(packets: Int, protection: Int) {
        let data = max(1, packets * 100 / (100 + protection))
        var percent = protection
        while percent > 0 {
            let most = 25500 / (100 + percent), blocks = max(1, (data + most - 1) / most)
            if blocks <= 4 {
                let one = (data + blocks - 1) / blocks
                if one + max((one * percent + 99) / 100, 2) <= 255 { self.blocks = blocks; self.percent = percent; return }
            }
            percent -= 1
        }
        blocks = min(4, max(1, (data + 254) / 255)); self.percent = 0
    }

    /// The most packets of a block that may be lost, for a block of `size` packets of a test burst that was made with `protection`.
    func repairable(_ size: Int, protection: Int) -> Int {
        guard percent > 0 else { return 0 }
        let data = size * 100 / (100 + protection)
        return min(size, max((data * percent + 99) / 100, 2))
    }

    /// How many packets of a burst of `count` are in each block.
    static func sizes(_ count: Int, _ blocks: Int) -> [Int] {
        (0..<blocks).map { ((($0 + 1) * count + blocks - 1) / blocks) - (($0 * count + blocks - 1) / blocks) }
    }
}

/// What a step came to, as it is shown and kept.
public struct StepResult: Codable, Equatable, Sendable {
    public var megabits = 0, seconds = 1.0
    /// Percent of the packets that never came, and of the bursts that lost more than repair data could make good.
    public var lost = 0.0, broken = 0.0
    /// How much later than the quickest a burst was complete, in milliseconds: usually, and the worst of 100.
    public var delay = 0.0, worst = 0.0
    /// The longest time without a packet between two bursts, in milliseconds.
    public var pause = 0.0
    /// What really arrived, in Mbps.
    public var arrived = 0.0
    /// The PC couldn't send as much as asked, which is no fault of the way.
    public var pcShort = false
    public var ping: Double?, loadedPing: Double?
    public var good = false
    /// Held for longer, to make sure of it.
    public var held = false
    public init() {}

    /// How much longer the worst of 100 bursts was on the way than a usual one, in milliseconds.
    public var jitter: Double { max(0, worst - delay) }
}

/// Why a climb went no higher.
public enum Limit: String, Codable, Sendable { case nothing, lost, delay, pc, link }

/// Judges the steps of one test. The clocks of the PC and this device don't agree, and drift apart. So it keeps what every step measured,
/// and counts delay from the quickest burst of the whole test.
public struct StepJudge: Sendable {
    public let fps: Int
    /// A step is good with at most this share of its bursts broken, but always with one, which can happen to anybody, and a usual delay at
    /// most a burst's interval above the first step's.
    static let mostBroken = 0.003, shortOfPC = 0.97
    private struct Kept: Sendable {
        /// Seconds since the first packet, and how long after being sent: the first packet of each burst, which says how the clocks drift.
        var firsts: [(t: Double, d: Double)] = []
        /// The same for when each burst was complete.
        var complete: [(t: Double, d: Double)] = []
    }
    private var begun: Int64?
    private var steps: [Kept] = []

    public init(fps: Int) { self.fps = fps }

    /// The result of this step, with why it is bad if it is. The first step that is seen is what the others' delays are compared with.
    public mutating func see(_ data: StepData) -> (result: StepResult, problem: Limit?) {
        var result = StepResult()
        result.megabits = data.megabits
        result.seconds = Double(data.milliseconds) / 1000
        result.ping = data.ping; result.loadedPing = data.loadedPing

        let count = data.sentBursts ?? data.asked
        let sent = data.sentPackets ?? count * data.perBurst
        if data.sentPackets.map({ Double($0) < Double(data.asked * data.perBurst) * Self.shortOfPC }) == true { result.pcShort = true }
        result.lost = sent > 0 ? max(0, Double(sent - data.packets)) / Double(sent) * 100 : 100

        var broken = 0, kept = Kept()
        var last: Burst?
        for i in 0..<count {
            let burst = i < data.bursts.count ? data.bursts[i] : Burst()
            guard burst.count > 0 else { broken += 1; continue }
            if begun == nil { begun = burst.first }
            let t = Double(burst.first - begun!) / 1e9
            kept.firsts.append((t, Double(burst.first - burst.sent) / 1e6))
            let cut = Cut(packets: burst.count, protection: data.protection)
            let bad = zip(Cut.sizes(burst.count, burst.got.count), burst.got).contains { size, got in size - got > cut.repairable(size, protection: data.protection) }
            if bad { broken += 1 } else { kept.complete.append((t, Double(burst.last - burst.sent) / 1e6)) }
            if let last { result.pause = max(result.pause, Double(burst.first - last.last) / 1e6) }
            last = burst
        }
        result.broken = Double(broken) / Double(max(count, 1)) * 100

        let arrivals = data.bursts.filter { $0.count > 0 }
        let span = arrivals.isEmpty ? 0 : Double(arrivals.map(\.last).max()! - arrivals.map(\.first).min()!) / 1e9
        result.arrived = Double(data.packets * Cut.packetBytes) * 8 / 1e6 / max(span, result.seconds)

        steps.append(kept)
        let now = delays(of: steps.count - 1), first = delays(of: 0)
        result.delay = now.usual; result.worst = now.worst

        let problem: Limit? = result.pcShort ? .pc
            : Double(broken) > max(1, Double(count) * Self.mostBroken) ? .lost
            : now.usual - first.usual > 1000 / Double(fps) ? .delay : nil
        result.good = problem == nil
        return (result, problem)
    }

    private func delays(of step: Int) -> (usual: Double, worst: Double) {
        let rate = Self.drift(steps.flatMap(\.firsts))
        func flat(_ one: (t: Double, d: Double)) -> Double { one.d - rate * one.t }
        guard let quickest = steps.flatMap(\.complete).map(flat).min() else { return (0, 0) }
        let mine = steps[step].complete.map { flat($0) - quickest }.sorted()
        guard !mine.isEmpty else { return (0, 0) }
        return (mine[mine.count / 2], mine[min(mine.count - 1, mine.count * 99 / 100)])
    }

    /// How fast the two clocks drift apart, in milliseconds a second: the line that lies under all points and closest to them, so that
    /// what queues up on the way doesn't count. Two real clocks differ by less than 0.1 ms a second.
    static func drift(_ points: [(t: Double, d: Double)]) -> Double {
        let sorted = points.sorted { $0.t < $1.t }
        guard let first = sorted.first, let last = sorted.last, last.t - first.t >= 3 else { return 0 }
        var hull: [(t: Double, d: Double)] = []
        for p in sorted {
            while hull.count >= 2, (hull[hull.count - 1].t - hull[hull.count - 2].t) * (p.d - hull[hull.count - 2].d)
                    - (hull[hull.count - 1].d - hull[hull.count - 2].d) * (p.t - hull[hull.count - 2].t) <= 0 { hull.removeLast() }
            hull.append(p)
        }
        let middle = sorted.reduce(0) { $0 + $1.t } / Double(sorted.count)
        guard let i = hull.indices.dropLast().last(where: { hull[$0].t <= middle }) ?? hull.indices.dropLast().first else { return 0 }
        let rate = (hull[i + 1].d - hull[i].d) / max(hull[i + 1].t - hull[i].t, 1e-9)
        return min(max(rate, -0.1), 0.1)
    }
}

/// Which bitrates are tried, one after the other. Up a ladder until a step is bad twice, then twice halfway, and the best is held for a
/// while. A step that is bad at first gets another try, as anything can go wrong once.
public struct Climb: Sendable {
    public static let ladder = [100, 200, 300, 450, 600, 800, 1000, 1200, 1500, 1800, 2100, 2400]
    static let holdSeconds = 8.0

    public struct Ask: Equatable, Sendable {
        public var megabits: Int, seconds: Double, holding: Bool
    }
    private enum Stage { case climbing, between, holding, done }

    /// What to send next, or nil at the end.
    public private(set) var ask: Ask?
    /// The highest bitrate that was found good and, if there was time for it, held. 0 if none was.
    public private(set) var held = 0
    /// Why it went no higher.
    public private(set) var limit = Limit.nothing
    /// The highest that would be tried.
    public let top: Int
    private let rungs: [Int], linkLimits: Bool
    private var stage = Stage.climbing, at = 0, retried = false
    private var good: [Int] = [], bad = 0, halves = 0, holds = 0

    /// `most`: the highest that may be tried, see `Climb.most`.
    public init(most: Int = 2400) {
        var rungs = Self.ladder.filter { $0 <= most }
        if most < Self.ladder.last!, most - (rungs.last ?? 0) >= 50 { rungs.append(most / 10 * 10) }
        if rungs.isEmpty { rungs = [max(10, most)] }
        self.rungs = rungs
        top = rungs.last!
        linkLimits = most < Self.ladder.last!
        ask = Ask(megabits: rungs[0], seconds: 1, holding: false)
    }

    /// By cable, never above 95% of the slower of the two links, where the system says how fast they are, but always at least up to 800.
    /// By Wi-Fi the links say too little, and everything may be tried.
    public static func most(by way: Way, pcLink: Int?, deviceLink: Int?) -> Int {
        guard way == .cable, let slower = [pcLink, deviceLink].compactMap({ $0 }).filter({ $0 > 0 }).min() else { return ladder.last! }
        return min(ladder.last!, max(800, slower * 95 / 100))
    }

    public mutating func saw(_ problem: Limit?) {
        guard let now = ask else { return }
        let fine = problem == nil
        switch stage {
        case .climbing:
            if fine {
                good.append(now.megabits); retried = false
                if at + 1 < rungs.count { at += 1; try_(rungs[at]) }
                else { if linkLimits { limit = .link }; hold() }
            } else if !retried { retried = true }
            else { bad = now.megabits; limit = problem!; stage = .between; halve() }
        case .between:
            if fine { good.append(now.megabits) } else { bad = now.megabits }
            halve()
        case .holding:
            if fine { held = now.megabits; finish() }
            else {
                if limit == .nothing || limit == .link { limit = problem! }
                good.removeAll { $0 >= now.megabits }
                holds += 1
                // A third one that fails: the next below it counts, without being held.
                if holds < 3, let next = good.max() { try_(next, Self.holdSeconds, holding: true) }
                else { held = good.max() ?? 0; finish() }
            }
        case .done: break
        }
    }

    private mutating func try_(_ megabits: Int, _ seconds: Double = 1, holding: Bool = false) { ask = Ask(megabits: megabits, seconds: seconds, holding: holding) }
    private mutating func finish() { stage = .done; ask = nil }
    private mutating func hold() {
        stage = .holding
        if let best = good.max() { try_(best, Self.holdSeconds, holding: true) } else { finish() }
    }
    private mutating func halve() {
        let best = good.max() ?? 0, middle = (best + bad) / 20 * 10
        guard halves < 2, middle > best, middle < bad else { hold(); return }
        halves += 1
        try_(middle)
    }
}

/// What a whole test came to. Kept by the way to the PC.
public struct NetworkResult: Codable, Equatable, Sendable {
    public var date = Date()
    public var way = Way.wireless
    /// The highest bitrate that went through, and what to set: a bit under it, as one of the bitrates that can be set.
    public var held = 0, advice = 10
    public var limit = Limit.nothing
    /// The highest that was to be tried.
    public var top = 0
    public var pcLink: Int?, deviceLink: Int?
    /// The quickest round trip to the PC while nothing was sent, in milliseconds.
    public var ping: Double?
    public var steps: [StepResult] = []

    public init() {}

    /// What to set after a test that held `held`: a bit less, and more so over the air.
    public static func advice(for held: Int, by way: Way) -> Int {
        let room = min(2200, held * (way == .cable ? 95 : 85) / 100)
        return Int(Dials.megabits.last { Int($0) <= room } ?? Dials.megabits[0])
    }

    /// Both ends' links, where they are known.
    public var linkWords: String? {
        let known = [deviceLink.map { "This device \($0) Mbps" }, pcLink.map { "PC \($0) Mbps" }].compactMap { $0 }
        return known.isEmpty ? nil : known.joined(separator: ", ")
    }

    /// One plain sentence about what set the limit.
    public var words: String {
        let network = way == .cable ? "The cable's network" : "Wi-Fi"
        switch limit {
        case .nothing: return "Nothing held it back, up to \(top) Mbps."
        case .lost: return held > 0 ? "Above \(held) Mbps, \(way == .cable ? "the network" : "Wi-Fi") lost data." : "\(network) loses data even at low bitrates."
        case .delay: return held > 0 ? "Above \(held) Mbps, the picture began to queue up on the way." : "\(network) holds the picture up even at low bitrates."
        case .pc: return held > 0 ? "The PC couldn't send much more than \(held) Mbps." : "The PC couldn't send as much as was asked."
        case .link:
            let pc = pcLink ?? .max, device = deviceLink ?? .max
            return device < pc ? "This device's network link is \(device) Mbps, and that is the limit." : "The PC's network link is \(pc == .max ? "slow" : "\(pc) Mbps"), and that is the limit."
        }
    }
}

/// The last tests, by the way to the PC, the newest first.
public struct NetworkHistory: Codable, Equatable, Sendable {
    public static let kept = 5
    private var tests: [String: [NetworkResult]] = [:]
    public init() {}

    public mutating func add(_ result: NetworkResult) {
        tests[result.way.rawValue] = Array(([result] + (tests[result.way.rawValue] ?? [])).prefix(Self.kept))
    }
    public func all(_ way: Way) -> [NetworkResult] { tests[way.rawValue] ?? [] }
    public func latest(_ way: Way) -> NetworkResult? { all(way).first }
}

/// An interface of this device with an address, and how fast the system says its link is. For Wi-Fi nobody knows what Apple's systems put
/// there, so it is written into the report, and only a cable's is relied on.
public struct Link: Equatable, Sendable {
    public var interface: String, megabits: Int?
}

public enum Links {
    public static func all() -> [Link] {
        var list = [duo_link](repeating: duo_link(), count: 32)
        let count = Int(duo_links(&list, Int32(list.count)))
        return list.prefix(count).map { one in
            Link(interface: withUnsafeBytes(of: one.interface) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }, megabits: one.megabits > 0 ? Int(one.megabits) : nil)
        }
    }

    /// Of the interface that leads to this address.
    public static func megabits(to address: String) -> Int? {
        guard let route = Route(to: address) else { return nil }
        return all().first { $0.interface == route.interface }?.megabits
    }

    public static var words: String {
        let all = all()
        return all.isEmpty ? "none" : all.map { "\($0.interface) \($0.megabits.map { "\($0) Mbps" } ?? "?")" }.joined(separator: ", ")
    }
}
