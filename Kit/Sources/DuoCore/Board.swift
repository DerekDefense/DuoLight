import Foundation

/// How the figures look that lie over the game while playing. The names are what gets saved, so they never change.
public enum FigureStyle: String, CaseIterable, Sendable {
    case off, line, card, path

    public var name: String {
        switch self { case .off: "Off"; case .line: "Line"; case .card: "Card"; case .path: "Path" }
    }
    /// For the menu.
    public var look: String {
        switch self {
        case .off: "Nothing lies over the game."
        case .line: "Speed, delay and bitrate in one row. A tap on the figures shows them in the next style."
        case .card: "The last half minute, and where the delay comes from. A tap on the figures shows them in the next style."
        case .path: "The way of the picture, from the PC to this screen. What holds it up turns gold."
        }
    }
    /// What a tap on them brings. Never Off: what goes away under a finger by accident is hard to find again.
    public var tapped: FigureStyle { switch self { case .off, .path: .line; case .line: .card; case .card: .path } }
    /// The next one in a direction, or nil at the end.
    public func stepped(by step: Int) -> FigureStyle? {
        let next = Self.allCases.firstIndex(of: self)! + step
        return Self.allCases.indices.contains(next) ? Self.allCases[next] : nil
    }
    /// Up to 1.2.2 they were on or off.
    public init(before: Bool) { self = before ? .line : .off }
}

/// How large the figures are. One choice for every screen.
public enum FigureSize: String, CaseIterable, Sendable {
    case small, medium, large

    public var name: String {
        switch self { case .small: "Small"; case .medium: "Medium"; case .large: "Large" }
    }
    /// The next one in a direction, or nil at the end.
    public func stepped(by step: Int) -> FigureSize? {
        let next = Self.allCases.firstIndex(of: self)! + step
        return Self.allCases.indices.contains(next) ? Self.allCases[next] : nil
    }
    /// The size of their words on a screen, in points. A folded or half folded Duo has less room than an open one.
    public func points(on screen: Screen) -> Double {
        let usual: Double = switch screen { case .iPad, .display: 17; case .inner: 15; case .outer, .table: 12.5 }
        return usual * (self == .small ? 0.82 : self == .large ? 1.22 : 1)
    }
    /// How much the finished figures are made smaller so that they are neither wider nor higher than their room. 1 where they fit.
    public static func shrink(width: Double, height: Double, roomWidth: Double, roomHeight: Double) -> Double {
        guard width > 0, height > 0, roomWidth > 0, roomHeight > 0 else { return 1 }
        return min(1, roomWidth / width, roomHeight / height)
    }
}

/// What the measurements say about the game's way here.
public enum Verdict: Equatable, Sendable {
    /// Too early to say.
    case settling
    case smooth
    /// The game itself draws fewer frames than were asked for. Nothing on the way is to blame.
    case slowGame
    case pc
    /// Frames were lost in the network, or came late.
    case lost, late
    /// The device can't decode or show frames as fast as they come. `hot`: and the system has slowed it down, because it's hot.
    case device, hot

    public enum Place: Sendable { case pc, network, device }
    /// Where the trouble is, if there is any.
    public var place: Place? {
        switch self { case .settling, .smooth, .slowGame: nil; case .pc: .pc; case .lost, .late: .network; case .device, .hot: .device }
    }
    /// - device: "iPad", for instance. - network: "Wi-Fi", or "Network" by cable.
    public func words(device: String, network: String) -> String? {
        switch self {
        case .settling, .smooth, .slowGame: nil
        case .pc: "PC is too busy"
        case .lost: "\(network) drops frames"
        case .late: "\(network) holds frames up"
        case .device: "\(device) is too slow for this"
        case .hot: "\(device) is too hot for this"
        }
    }
}

/// Finds out what holds the game back, if anything does. It is told every reading of a stream, and takes its time:
/// something has to be so for a second before it is said, and be gone for two before it is taken back.
public struct Judge: Sendable {
    /// After a start or a change nothing is judged for this long, in seconds. What was asked for has to arrive first.
    static let settling = 3.0, before = 1.0, after = 2.0

    public private(set) var verdict = Verdict.settling
    private var plan: Plan?, begun = 0.0
    private var next: (verdict: Verdict, since: Double)?

    public init() {}

    /// `now` in seconds, on any clock.
    public mutating func look(at reading: Figures.Reading, plan: Plan, now: Double) -> Verdict {
        var asked = plan
        asked.notes = [:]
        if asked != self.plan || reading.arrivedFrames == 0 { self.plan = asked; begun = now; verdict = .settling; next = nil }
        guard now - begun >= Self.settling else { return verdict }
        let seen = Self.see(reading, fps: Double(plan.fps))
        if verdict == .settling { verdict = seen; return verdict }
        guard seen != verdict else { next = nil; return verdict }
        if next?.verdict != seen { next = (seen, now) }
        if let next, now - next.since >= (seen.place == nil ? Self.after : Self.before) { verdict = seen; self.next = nil }
        return verdict
    }

    /// One reading by itself.
    static func see(_ r: Figures.Reading, fps: Double) -> Verdict {
        // One small hitch in ten seconds isn't worth a word.
        if r.lostLately >= 2 { return .lost }
        if r.pauses >= 2 || r.longestPause >= 60 { return .late }
        guard r.madeFPS > 0 else { return .smooth }
        // The time that there is for each frame, as fast as they really come. A PC that needs 10 ms for a picture is quick
        // enough for a game that draws 60 a second, and too slow for one that draws 120.
        let each = 1000 / r.madeFPS
        let few = r.madeFPS < fps * 0.95
        if few, let pc = r.pc, pc > 1000 / fps, pc > each * 0.75 { return .pc }
        let device = r.heat >= .hot ? Verdict.hot : .device
        // The decoders of HEVC, AV1 and H.264 work on several frames at once, so one of them may take longer and all of them still
        // be there in time. PyroWave has to be through with one before the next. What a frame waited because several came at once doesn't count.
        if r.codec == .pyrowave, r.work > each { return device }
        if r.shownFPS < r.arrivingFPS * 0.95 {
            let why = r.passedLately, own = why[.decoder] + why[.screen]
            // Frames that arrive and are neither shown nor counted here got stuck in the decoder.
            if own > why[.network] && own > why[.choice] || why.sum == 0 { return device }
            if why[.network] >= why[.choice] { return .late }
        }
        return r.madeFPS < fps * 0.9 ? .slowGame : .smooth
    }
}

/// How many frames were shown in the last half minute, for a small graph.
public struct RecentRate: Equatable, Sendable {
    /// Values half a second apart, the newest last.
    public static let count = 60
    public private(set) var values: [Double] = []
    public init(_ values: [Double] = []) { self.values = values.suffix(Self.count) }
    public mutating func add(_ fps: Double) { values.append(fps); if values.count > Self.count { values.removeFirst(values.count - Self.count) } }

    /// Points for a line in a square of one by one, up being more. The newest stands at the right edge, so that a short line grows from there.
    /// Its lower half is only used when there is reason to: a line from 120 down to 100 should be seen to fall.
    public func line(top fps: Double) -> [(x: Double, y: Double)] {
        let top = max(fps, values.max() ?? 0, 1), bottom = min(top / 2, values.min() ?? 0)
        return values.enumerated().map { i, value in (1 - Double(values.count - 1 - i) / Double(Self.count - 1), (value - bottom) / (top - bottom)) }
    }
}

/// What the figures over the game say, twice a second. More often, nobody could read it.
public struct Board: Equatable, Sendable {
    public var codec = "", picture = ""
    /// Shown here, and made by the PC.
    public var fps = 0, made = 0
    public var megabits = 0
    /// Milliseconds. The parts add up to the whole, also after rounding. Nil if the PC, or the engine, doesn't say.
    public var delay = 0, pc: Int?, network: Int?, device = 0
    /// Frames lost in the last ten seconds.
    public var lost = 0
    public var verdict = Verdict.settling
    public var recent = RecentRate()
    /// What was asked for, for the graph's upper edge.
    public var most = 0

    public init() {}

    /// Nil as long as there is no picture.
    public init?(_ r: Figures.Reading, plan: Plan, verdict: Verdict, recent: RecentRate) {
        guard let facts = r.picture else { return nil }
        codec = r.codec?.name ?? plan.codec.name
        picture = "\(facts.hdr ? "HDR" : "SDR") \(facts.fullColour ? "4:4:4" : "4:2:0")"
        fps = Int(r.shownFPS.rounded()); made = Int(r.madeFPS.rounded())
        megabits = Int(r.megabits.rounded())
        // The time from a frame's first piece to its last is spent in the network, and the wait for the next refresh in the device.
        let parts = Self.whole([r.pc ?? 0, (r.network ?? 0) + r.gather, r.decode + r.screen])
        delay = parts.reduce(0, +); pc = r.pc == nil ? nil : parts[0]; network = parts[1]; device = parts[2]
        lost = r.lostLately
        self.verdict = verdict; self.recent = recent; most = plan.fps
    }

    /// Rounds so that the parts still add up to the rounded whole.
    static func whole(_ parts: [Double]) -> [Int] {
        let parts = parts.map { max(0, $0) }
        var all = parts.map { Int($0) }
        let missing = Int(parts.reduce(0, +).rounded()) - all.reduce(0, +)
        for i in parts.indices.sorted(by: { parts[$0] - Double(all[$0]) > parts[$1] - Double(all[$1]) }).prefix(max(0, missing)) { all[i] += 1 }
        return all
    }
}
