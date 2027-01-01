import Foundation

/// What to do when a stream fails: leave out what may be the reason, try again, or say that it won't work.
public struct Rescue: Sendable {
    public enum Step: Equatable, Sendable {
        /// Begin anew with less, right away. The words are for the screen.
        case less(String)
        case again(String, after: Double)
        /// There is no network. Nothing is tried until there is.
        case wait
        case giveUp
    }

    /// What was left out, and why.
    public private(set) var left: [Knob: String] = [:]
    public private(set) var tries = 0
    /// Whether this game has been on the screen, in this stream or one before it. Then the PC is there, and is looked for longer:
    /// it may need a moment to end the last stream, or be starting DuoShine again.
    public private(set) var played = false
    /// How long a PC is looked for that had the game on the screen, in seconds. Gaming Mode takes about half a minute to start again.
    public static let patience = 75.0
    /// Since when there has been no picture.
    private var since: Double?
    /// Since when there has been no network.
    private var offline: Double?
    /// What makes a picture hard to put together, and which kinds this device has already shown in this game.
    private struct Kind: Hashable { var codec: Codec, tenBit: Bool, fullColour: Bool }
    private var shown: Set<Kind> = []
    /// Whether the PC can give the game a screen of its own, which then may be the reason too.
    private var canMove = false
    /// Whether a screen of the game's own has shown a picture. Then it isn't to blame.
    private var ownScreenShown = false
    /// Tries left before anything is blamed, for a codec chosen in a game that was playing: the PC may only need longer.
    private var spare = 0

    public init() {}

    /// A picture has come, and this is what it was.
    public mutating func saw(_ codec: Codec?, _ picture: PictureFacts?, ownScreen: Bool = false) {
        played = true; since = nil
        if ownScreen { ownScreenShown = true }
        if let codec, let picture { shown.insert(Kind(codec: codec, tenBit: picture.bits > 8, fullColour: picture.fullColour)) }
    }

    /// - sawPicture: whether this stream ever put a picture together.
    /// - reached: whether the PC started the game and was asked for a picture. If it refused, or never answered, nothing about the picture is to blame.
    /// - final: whether trying again is pointless, as with a PC that isn't paired.
    /// - now: seconds on any clock.
    public mutating func next(after plan: Plan, sawPicture: Bool, reached: Bool, final: Bool, now: Double = Date().timeIntervalSinceReferenceDate) -> Step {
        if final { return .giveUp }
        if sawPicture { played = true }
        if offline != nil { return .wait }
        // What was on the screen a moment ago isn't to blame. Then the PC has no picture just now, as while Gaming Mode starts again.
        if reached, !sawPicture, !shown.contains(Kind(codec: plan.codec, tenBit: plan.tenBit, fullColour: plan.fullColour)) {
            if spare > 0 { spare -= 1; return .again("Trying again", after: 1) }
            // First, because it changes the most on the PC.
            if canMove, plan.ownScreen, !ownScreenShown, left[.ownScreen] == nil {
                left[.ownScreen] = "A screen made for this device was tried and no picture came. Using the TV's."
                return .less("Trying the TV's screen")
            }
            if plan.fullColour, left[.fullColour] == nil {
                left[.fullColour] = "4:4:4 was tried and no picture came."
                return .less("Trying without 4:4:4")
            }
            if plan.codec == .av1 || plan.codec == .pyrowave, left[.codec] == nil {
                left[.codec] = "\(plan.codec.name) was tried and no picture came. Using HEVC."
                return .less("Trying HEVC")
            }
            if plan.tenBit, left[.tenBit] == nil {
                left[.tenBit] = "10-bit was tried and no picture came."
                if plan.hdr { left[.hdr] = "HDR was tried and no picture came." }
                return .less("Trying ordinary colour")
            }
        }
        let begun = since ?? now
        since = begun
        // The tries are for a stream that comes and goes at once.
        guard played, now - begun < Self.patience, tries < 40 else { return .giveUp }
        tries += 1
        return .again("Finding the PC again", after: Double(min(tries, 3)))
    }

    /// The network is gone, or back. That time doesn't count against the patience.
    public mutating func network(_ there: Bool, now: Double = Date().timeIntervalSinceReferenceDate) {
        if !there { offline = offline ?? now; return }
        if let gone = offline { since = since.map { $0 + now - gone } }
        offline = nil
    }

    /// The picture has been there for a while, so the next trouble is a new one.
    public mutating func settled() { tries = 0; since = nil }

    /// This knob was turned, so what was left out because of it gets another chance.
    public mutating func chosen(_ knob: Knob) {
        if played, [.codec, .fullColour, .hdr, .forceHDR, .tenBit].contains(knob) { spare = 2 }
        switch knob {
        case .codec: left = [:]
        case .fullColour: left[.fullColour] = nil
        case .hdr, .forceHDR, .tenBit: left[.hdr] = nil; left[.tenBit] = nil
        case .ownScreen: left[.ownScreen] = nil
        default: break
        }
    }

    /// The plan for these settings, without what was left out, and saying so.
    public mutating func plan(_ setup: Setup, ability: Ability, pc: PCInfo, way: Way = .wireless) -> Plan {
        var setup = setup
        canMove = pc.ownScreen == .ready
        if left[.ownScreen] != nil { setup[.ownScreen] = .choice("tv") }
        if left[.codec] != nil { setup[.codec] = .choice("hevc") }
        if left[.fullColour] != nil { setup[.fullColour] = .flag(false) }
        if left[.tenBit] != nil { setup[.tenBit] = .flag(false); setup[.hdr] = .flag(false) }
        var plan = Plan(setup, ability: ability, pc: pc, way: way)
        plan.notes.merge(left) { _, mine in mine }
        return plan
    }
}

/// Notices a stream that arrives while nothing of it can be shown. The engine is content with that and would go on for ever.
public struct Vigil: Sendable {
    let patience: Double
    private var decoded = 0, arrivedThen = 0, since: Double?
    public init(patience: Double = 4) { self.patience = patience }

    /// Told both counts now and then. True once frames kept arriving for that long and none was put together.
    public mutating func isStuck(arrived: Int, decoded: Int, at seconds: Double) -> Bool {
        guard let since, decoded == self.decoded else { self.decoded = decoded; arrivedThen = arrived; since = seconds; return false }
        return seconds - since >= patience && arrived - arrivedThen >= 10
    }

    /// Told what came over the network, and how many whole frames the decoder was given. True once a good deal came for twice as long and
    /// not one frame reached the decoder: either every one is damaged on the way, or the decoder is still busy with the last.
    public mutating func isDry(received: UInt32, arrived: Int, at seconds: Double) -> Bool {
        guard let dry, dry.arrived == arrived else { self.dry = (arrived, received, seconds); return false }
        return seconds - dry.since >= patience * 2 && received &- dry.received >= 200_000
    }
    private var dry: (arrived: Int, received: UInt32, since: Double)?
}
