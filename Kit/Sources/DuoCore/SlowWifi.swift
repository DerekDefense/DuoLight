import Foundation

/// Notices during a game by Wi-Fi that it carries clearly less than it did, and says which bitrate to offer. Taking the offer changes
/// no setting: the game is held to it until it ends, or until `limit` is taken away again.
public struct SlowWifi: Sendable {
    /// Seconds: after a start or a change of the picture nothing is judged, this much is looked at, and this long after an offer there is no other.
    static let settling = 10.0, window = 6.0, rest = 60.0
    static let most = 3, mostLost = 0.02, framesLate = 3.0
    /// How long the note about an offer lies over the game, and how long the offer stands for the menu.
    static let noted = 12.0, open = 60.0

    /// What can be done about it now: take the offer, or go back to what is set.
    public enum Choice: Equatable, Sendable {
        case use(Int)
        case back(from: Int, to: Int)
        public var words: String {
            switch self { case .use(let megabits): "Slow Wi-Fi, use \(megabits)"; case .back(let from, let to): "Slow Wi-Fi: \(from) Mbps, back to \(to)" }
        }
    }

    private struct Look { var at: Double, lost: Int, arrived: Int, delay: Double? }
    private var looks: [Look] = [], begun: Double?, offered = -Double.infinity
    /// The plan of the stream that is looked at, without its notes.
    private var picture: Plan?
    /// The delay at the times when nothing was wrong.
    private var calm: [(at: Double, delay: Double)] = []
    public private(set) var offers = 0
    /// What the game is held to since an offer was taken. Nil: as set.
    public var limit: Int?
    /// The last offer, unless it was taken or overtaken.
    private var offer: (megabits: Int, at: Double, noted: Bool)?

    public init() {}

    /// What the game gets while it is held to less. A cable is left as it is.
    public func apply(_ plan: Plan) -> Plan {
        var plan = plan
        if plan.wireless, let limit, limit < plan.megabits { plan.megabits = limit }
        return plan
    }

    /// What the menu has for it. `set`: the plan as the settings have it, without a limit.
    public func choice(for set: Plan, now: Double) -> Choice? {
        guard set.wireless else { return nil }
        let has = apply(set).megabits
        if let offer, now - offer.at < Self.open, offer.megabits < has { return .use(offer.megabits) }
        return has < set.megabits ? .back(from: has, to: set.megabits) : nil
    }

    /// A stream starts, or its picture changes: what came before says nothing about what comes now. The menu keeps an offer that
    /// stands, and no note about it lies over the new picture.
    public mutating func anew() { looks = []; begun = nil; calm = []; offer?.noted = false }

    /// The offer for the note over the game, while that is shown.
    public func note(for set: Plan, now: Double) -> Int? {
        guard case .use(let megabits) = choice(for: set, now: now), let offer, offer.noted, now - offer.at < Self.noted else { return nil }
        return megabits
    }

    public mutating func offer(_ megabits: Int, at now: Double) { offer = (megabits, now, true) }

    /// Holds the game to the offer, until it ends or `release`.
    public mutating func take() {
        guard let offer else { return }
        limit = offer.megabits
        self.offer = nil
        Log.shared.add("Held to \(offer.megabits) Mbps for this game")
    }
    public mutating func release() { limit = nil; offer = nil }

    /// A change of the bitrate by hand ends it.
    public mutating func changed(_ knob: Knob) { if knob == .megabits { release() } }

    /// The bitrate to offer instead of this one. `slow`: the setting "When Wi-Fi is slow", 0 for half of it.
    public static func offer(for megabits: Int, slow: Double) -> Int? {
        let offer = slow > 0 ? Int(slow) : Int(Dials.megabits.last { Int($0) <= megabits / 2 } ?? Dials.megabits[0])
        return offer < megabits ? offer : nil
    }

    /// Look a few times a second, with the plan that the stream has now. `now` in seconds, on any clock. `advice`: the network test's
    /// for Wi-Fi, if there was one. Above it, losses are expected and say nothing new. Returns the bitrate to offer, when it's time.
    public mutating func look(at reading: Figures.Reading, plan: Plan, now: Double, advice: Int?, slow: Double) -> Int? {
        guard plan.wireless else { picture = nil; anew(); release(); return nil }
        var asked = plan
        asked.notes = [:]
        // A stream that began anew counts from nothing.
        if asked != picture || reading.arrivedFrames < looks.last?.arrived ?? 0 { picture = asked; anew() }
        if begun == nil { begun = now }
        looks.append(Look(at: now, lost: reading.lostFrames, arrived: reading.arrivedFrames, delay: reading.network))
        // The newest look that is a whole window old, and what came since.
        guard let from = looks.lastIndex(where: { now - $0.at >= Self.window }) else { return nil }
        looks.removeFirst(from)

        let first = looks[0], lost = reading.lostFrames - first.lost, arrived = reading.arrivedFrames - first.arrived
        let manyLost = lost > 0 && Double(lost) > Double(lost + arrived) * Self.mostLost
        let delays = looks.compactMap(\.delay).sorted()
        calm.removeAll { now - $0.at > Self.rest }
        let before = calm.filter { now - $0.at >= Self.window }.map(\.delay).sorted()
        let late = !delays.isEmpty && !before.isEmpty && delays[delays.count / 2] - before[before.count / 2] > Self.framesLate * 1000 / Double(max(plan.fps, 1))
        if let delay = reading.network, !late { calm.append((now, delay)) }

        guard manyLost || late, plan.megabits <= advice ?? .max, now - (begun ?? now) >= Self.settling, now - offered >= Self.rest,
              offers < Self.most, let offer = Self.offer(for: plan.megabits, slow: slow) else { return nil }
        offered = now
        offers += 1
        self.offer(offer, at: now)
        Log.shared.add("Wi-Fi is slower: \(lost) of \(lost + arrived) frames lost in \(Int(Self.window)) s, offering \(offer) Mbps")
        return offer
    }
}
