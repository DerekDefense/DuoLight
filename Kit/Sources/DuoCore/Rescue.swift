import Foundation

/// What to do when a stream fails: leave out what may be the reason, try again, or say that it won't work.
public struct Rescue: Sendable {
    public enum Step: Equatable, Sendable {
        /// Begin anew with less, right away. The words are for the screen.
        case less(String)
        case again(String, after: Double)
        case giveUp
    }

    /// What was left out, and why.
    public private(set) var left: [Knob: String] = [:]
    public private(set) var tries = 0

    public init() {}

    /// - sawPicture: whether this stream ever put a picture together.
    /// - reached: whether the PC started the game and was asked for a picture. If it refused, or never answered, nothing about the picture is to blame.
    /// - final: whether trying again is pointless, as with a PC that isn't paired.
    public mutating func next(after plan: Plan, sawPicture: Bool, reached: Bool, final: Bool) -> Step {
        if final { return .giveUp }
        if reached, !sawPicture {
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
        guard tries < 3, sawPicture || tries > 0 else { return .giveUp }
        tries += 1
        return .again("Finding the PC again", after: Double(tries))
    }

    /// The picture has been there for a while, so the next trouble is a new one.
    public mutating func settled() { tries = 0 }

    /// The owner turned this knob, so what was left out because of it gets another chance.
    public mutating func chosen(_ knob: Knob) {
        switch knob {
        case .codec: left = [:]
        case .fullColour: left[.fullColour] = nil
        case .hdr, .tenBit: left[.hdr] = nil; left[.tenBit] = nil
        default: break
        }
    }

    /// The plan for these settings, without what was left out, and saying so.
    public func plan(_ setup: Setup, ability: Ability, pc: PCInfo) -> Plan {
        var setup = setup
        if left[.codec] != nil { setup[.codec] = .choice("hevc") }
        if left[.fullColour] != nil { setup[.fullColour] = .flag(false) }
        if left[.tenBit] != nil { setup[.tenBit] = .flag(false); setup[.hdr] = .flag(false) }
        var plan = Plan(setup, ability: ability, pc: pc)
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
}
