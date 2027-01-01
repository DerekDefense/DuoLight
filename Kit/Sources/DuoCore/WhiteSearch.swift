import Foundation

/// Finds the screen brightness at which an HDR picture is as bright as its makers meant it.
///
/// HDR pictures are made in nits and count on 203 of them for ordinary white (ITU-R BT.2408). iOS shows them relative to its own ordinary
/// white, which the brightness slider moves, and doesn't say how many nits that has. It says only the headroom: how many times brighter than
/// ordinary white the screen can get now. The most that a screen reaches is known, so white has that divided by the headroom.
///
/// iOS never names more than a limit, 8 on iPhones and 16 on an iPad Pro. Below some brightness it always says that, and on an iPhone the
/// brightness that is looked for lies at this very edge. From there it goes by what was seen above it, as white grows with a power of the slider.
///
/// It gets a reading a few times a second and says where to put the brightness. Once it is found, only the brightness is held and the headroom
/// isn't followed any more: it also falls when the device gets warm, and then says nothing about white.
public struct WhiteSearch: Equatable, Sendable {
    public static let goal = 203.0

    /// What the screen says. `isHot`: the device holds the screen back, so the headroom is no measure.
    public struct Reading: Equatable, Sendable {
        public var brightness: Double, headroom: Double, isHot: Bool
        public init(brightness: Double, headroom: Double, isHot: Bool = false) { self.brightness = brightness; self.headroom = headroom; self.isHot = isHot }
    }
    public enum State: Equatable, Sendable {
        case looking, right
        /// The player moved iOS's own slider, which counts.
        case yours
        /// iOS changes it with the light in the room again and again.
        case restless
        /// The screen says nothing that helps.
        case unknown
    }

    public private(set) var state = State.looking
    /// The brightness that is right on this screen, for the next time.
    public private(set) var found: Double?
    /// Each reading that something was concluded from, for the report.
    public private(set) var seen: [Reading] = []
    public var isMoving: Bool { aim != nil }

    private let limit: Double, most: Double, remembered: Double?
    private var origin: Double?, set = 0.0, aim: Double?
    private var isOver = false, moves = 0
    private var lastLook: Double?, restedSince = 0.0, before = 0.0
    private var level = 1.0, levelSince = 0.0, levelBefore: Double?
    private var last: Double?, returns: [Double] = []
    private struct Point: Equatable { var brightness: Double, white: Double }
    private var points: [Point] = []

    /// A slider's way from one end to the other takes three seconds.
    private static let speed = 0.33
    /// Where white has about 203 nits on most screens.
    private static let usual = 0.55
    /// Where iOS stops naming the headroom.
    private var edge: Double { most / limit }
    private var isAtEdge: Bool { Self.goal < edge * 1.06 }

    /// `limit` is the most headroom that iOS ever names for this screen, and `most` the nits that it reaches. `remembered` was right before.
    public init(limit: Double, most: Double, remembered: Double? = nil) {
        self.limit = limit; self.most = most
        self.remembered = remembered.flatMap { (0.05...1).contains($0) ? $0 : nil }
        // Screens with less aren't made for HDR, and nobody knows how bright they get.
        if !(limit >= 4 && limit.isFinite) { state = .unknown; isOver = true }
    }

    /// The player's own choice counts from now on.
    public mutating func leaveIt() { state = .yours; aim = nil }

    /// The screen was the player's for a while and is the game's again.
    public mutating func comeBack() {
        guard state == .looking || state == .right else { return }
        origin = nil; aim = nil; last = nil
    }

    /// The brightness to set now, or nil to leave it as it is.
    public mutating func look(_ reading: Reading, at now: Double) -> Double? {
        guard state != .yours, state != .restless else { return nil }
        if origin == nil {
            origin = reading.brightness; set = reading.brightness; before = set; restedSince = now; levelSince = now; lastLook = now
            if !isOver, let known = found ?? remembered, abs(known - set) > 0.01 { aim = known; levelBefore = reading.headroom }
        }
        // A pause between two looks is no reason to jump.
        let step = Self.speed * min(max(now - (lastLook ?? now), 0), 0.1)
        lastLook = now
        if let aim {
            set = abs(aim - set) <= step ? aim : set + (aim > set ? step : -step)
            if set == aim { self.aim = nil; restedSince = now; level = reading.headroom; levelSince = now; last = nil }
            return set
        }
        guard !isOver else { return nil }
        // A reading counts once it has stood still, and never right after a move.
        let waited = now - restedSince
        if waited > 1 {
            if abs(reading.brightness - set) > 0.03 { moved(reading.brightness, now); return nil }
            last = reading.brightness
        }
        guard state != .right else { return nil }
        let says = reading.headroom.isFinite && reading.headroom > 1.05 && !reading.isHot
        if !says || abs(log(reading.headroom / max(level, 0.01))) > 0.015 { level = reading.headroom; levelSince = now }
        guard says else {
            guard waited > 8 else { return nil }
            // It was right the last time, and nothing says otherwise.
            if let remembered, abs(remembered - set) < 0.02 { settle(set) }
            else if moves > 0 { giveUp() }
            else { state = .unknown }
            return nil
        }
        state = .looking
        if waited > 1, now - levelSince > 0.5 { judge(reading, waited) }
        return nil
    }

    /// Somebody else changed the brightness: at once by a key, or slowly by iOS.
    private mutating func moved(_ brightness: Double, _ now: Double) {
        // Still where it was before the move: this screen doesn't obey.
        if last == nil, returns.isEmpty, abs(brightness - before) < 0.005 { state = .unknown; isOver = true; return }
        if let last, abs(brightness - last) > 0.055 { leaveIt(); return }
        returns = returns.filter { now - $0 < 60 } + [now]
        guard returns.count < 6 else { state = .restless; return }
        aim = found ?? set; before = brightness; set = brightness
    }

    private mutating func judge(_ reading: Reading, _ waited: Double) {
        let brightness = set, white = most / reading.headroom, isAtLimit = reading.headroom >= limit * 0.97
        // The same as before the move: it is late, or there is nothing else to say.
        if let levelBefore, abs(log(reading.headroom / levelBefore)) < 0.02 {
            guard waited > 3.5 else { return }
            if !isAtLimit, let point = points.last, abs(log(brightness / point.brightness)) > 0.1 { giveUp(); return }
        }
        seen.append(reading); levelBefore = reading.headroom
        if !isAtLimit {
            let point = Point(brightness: brightness, white: white)
            points.append(point)
            if abs(log(white / Self.goal)) < 0.06 { settle(brightness) } else { go(to: guess(from: point)) }
        } else if let near = points.min(by: { abs(log($0.white / Self.goal)) < abs(log($1.white / Self.goal)) }) {
            let guess = guess(from: near)
            if !isAtEdge { go(to: abs(guess - brightness) > 0.02 ? guess : (brightness + near.brightness) / 2) }
            // From close by, or from two places, the guess is good.
            else if near.white < Self.goal * 1.5 || points.count > 1 { if abs(guess - brightness) < 0.02 { settle(brightness) } else { go(to: guess) } }
            else { go(to: brightness * pow(1.25, 1 / power)) }
        }
        else if isAtEdge, let known = remembered, abs(known - brightness) < 0.02 { settle(brightness) }
        // Every screen that has HDR is brighter than this here, so it doesn't mean it.
        else if brightness > 0.75 { giveUp() }
        else { go(to: max(brightness + 0.08, moves == 0 ? Self.usual : 0)) }
    }

    /// How fast white grows with the slider, seen or as it is on most screens.
    private var power: Double {
        guard let last = points.last, let other = points.dropLast().last(where: { abs(log($0.brightness / last.brightness)) > 0.08 }) else { return 2.2 }
        return min(max(log(last.white / other.white) / log(last.brightness / other.brightness), 1.2), 4)
    }
    private func guess(from point: Point) -> Double { min(max(point.brightness * pow(Self.goal / point.white, 1 / power), 0.05), 1) }

    private mutating func go(to brightness: Double) {
        moves += 1
        guard moves < 9 else { giveUp(); return }
        before = set; aim = brightness
    }
    private mutating func settle(_ brightness: Double) { found = brightness; state = .right }
    /// Everything back as it was.
    private mutating func giveUp() {
        state = .unknown; isOver = true
        if let origin, abs(origin - set) > 0.005 { aim = origin }
    }
}

extension WhiteSearch {
    /// How many nits ordinary white has. At the limit iOS keeps it to itself, and it is worked out from the place that was right.
    func white(_ reading: Reading) -> (nits: Double, isTheMost: Bool)? {
        guard reading.headroom.isFinite, reading.headroom > 1.05 else { return nil }
        if reading.headroom < limit * 0.97 { return (most / reading.headroom, false) }
        if let known = found ?? remembered { return (min(Self.goal * pow(reading.brightness / known, power), edge), false) }
        return (edge, true)
    }

    /// For the setting: what is, and whether it is right.
    public func words(_ reading: Reading) -> String {
        switch state {
        case .looking: return "Finding the right brightness, which takes a few seconds."
        case .right: return "It's right now: ordinary white has about 203 nits, as HDR pictures expect. Your own brightness comes back when you leave."
        case .yours:
            let yours = "You moved the slider, so DuoLight leaves it alone in this game."
            guard let white = white(reading) else { return yours }
            if !white.isTheMost, abs(log(white.nits / Self.goal)) < 0.1 { return yours + " It's right where it is." }
            return yours + " Ordinary white has \(white.isTheMost ? "at most" : "about") \(Int((white.nits / 10).rounded()) * 10) nits, and about 203 would be right."
        case .restless: return "Auto-Brightness keeps changing it. To stop that, turn it off in iOS: Settings, Accessibility, Display & Text Size."
        case .unknown: return "This screen doesn't say how bright it is, so DuoLight leaves it as you set it."
        }
    }
}
