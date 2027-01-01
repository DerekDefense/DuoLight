import Foundation

// What the page for tests decides: what is missing for them, what the decoder is given, and what is set from what they find.

public enum TestNeeds {
    /// Why the tests that need the PC can't run, in one sentence, or nil. `info`: nil if the PC doesn't answer. `shine`: what DuoShine
    /// said about itself, nil if it didn't.
    public static func missing(pc: PC?, info: PCInfo?, shine: ShineStatus?) -> String? {
        guard let pc else { return "The network and decoder tests need a PC with DuoShine. Add one first." }
        guard let info else { return "\(pc.name) doesn't answer. The network and decoder tests need it." }
        guard pc.paired, info.paired else { return "Pair with \(pc.name) first. The network and decoder tests need it." }
        guard info.duoShine != nil else { return "The network and decoder tests need DuoShine on the PC." }
        guard let shine else { return "DuoShine on the PC didn't answer." }
        return shine.testsNetwork && shine.makesClips ? nil : PCClient.tooOld
    }
}

/// What the decoder's test is asked to try. It begins with what is set now.
public struct DecoderWish: Equatable, Sendable {
    public var codec: Codec
    public var resolution: String, ownHeight: Int
    public var fps: Int, megabits: Int
    public var fullColour: Bool, hdr: Bool
    /// A minute, for heat, and not five seconds.
    public var long = false
    public var seconds: Double { long ? 60 : 5 }

    public init(_ setup: Setup) {
        codec = Codec(rawValue: setup.choice(.codec)) ?? .hevc
        resolution = setup.choice(.resolution)
        ownHeight = Int(setup.number(.ownHeight))
        fps = Int(setup.number(.speed))
        megabits = Int(setup.number(.megabits))
        fullColour = setup.flag(.fullColour)
        hdr = setup.flag(.hdr)
    }

    /// What a stream would be with these. What this device or the PC can't do gives way, and the plan has a note about it.
    public func plan(_ setup: Setup, ability: Ability, pc: PCInfo) -> Plan {
        var setup = setup
        setup.ordinaryMegabits = nil
        setup[.codec] = .choice(codec.rawValue)
        setup[.resolution] = .choice(resolution)
        setup[.ownHeight] = .number(Double(ownHeight))
        setup[.speed] = .number(Double(fps))
        setup[.megabits] = .number(Double(megabits))
        setup[.fullColour] = .flag(fullColour)
        setup[.hdr] = .flag(hdr)
        return Plan(setup, ability: ability, pc: pc)
    }
}

/// *Find the best settings*: which clips the decoder gets after the network test, and what comes of them.
public struct BestFind: Sendable {
    public struct Ask: Equatable, Sendable {
        public var codec: Codec, megabits: Int
        public init(_ codec: Codec, _ megabits: Int) { self.codec = codec; self.megabits = megabits }
    }

    /// The clip to decode next. Nil at the end.
    public private(set) var next: Ask?
    private let network: Int, codecs: [Codec]
    private var climb: DecoderClimb?
    private var held: [Codec: Int] = [:]
    private var halved = false

    /// `network`: the network test's advice. `codecs`: what both ends can do, see `Advice.codecs`.
    public init(network: Int, codecs: [Codec]) {
        self.network = network; self.codecs = codecs
        if codecs.contains(.pyrowave), network >= Advice.leastForPyroWave {
            let climb = DecoderClimb(start: network, most: network)
            self.climb = climb
            next = climb.next.map { Ask(.pyrowave, $0) }
        }
        if next == nil { tryChip(min(network, Advice.mostUntested)) }
    }

    public mutating func saw(holds: Bool) {
        guard let ask = next else { return }
        if ask.codec == .pyrowave {
            climb?.saw(holds: holds)
            if let more = climb?.next { next = Ask(.pyrowave, more); return }
            held[.pyrowave] = climb?.held ?? 0
            next = nil
            if held[.pyrowave]! < Advice.leastForPyroWave { tryChip(min(network, Advice.mostUntested)) }
        } else if holds {
            held[ask.codec] = ask.megabits; next = nil
        } else if !halved {
            halved = true
            tryChip(ask.megabits / 2)
        } else {
            held[ask.codec] = 0; next = nil
        }
    }

    private mutating func tryChip(_ megabits: Int) {
        next = [Codec.hevc, .av1, .h264].first(where: codecs.contains).map { Ask($0, Self.step(megabits)) }
    }
    private static func step(_ megabits: Int) -> Int { Int(Dials.megabits.last { Int($0) <= megabits } ?? Dials.megabits[0]) }

    /// What to set. Nil while the test runs, or if nothing held.
    public var advice: Advice? {
        next == nil ? Advice(network: network, decoder: held, codecs: codecs.filter { held[$0] != nil }) : nil
    }

    /// One plain sentence about what set the limit.
    public var words: String {
        guard let advice else { return "This device didn't keep up. Try a lower resolution or frame rate." }
        if advice.codec == .pyrowave {
            return advice.megabits >= Self.step(network) ? "The network sets the limit: this device would decode as much or more."
                : "This device sets the limit. The network would carry \(network) Mbps."
        }
        if held[.pyrowave] != nil { return "PyroWave at \(Advice.leastForPyroWave) Mbps is too much for this device as set, so \(advice.codec.name)." }
        if !codecs.contains(.pyrowave) { return "This device or this PC can't do PyroWave, so \(advice.codec.name)." }
        return "The network sets the limit: PyroWave needs \(Advice.leastForPyroWave) Mbps."
    }
}

extension Advice {
    /// What to set from the network test alone, for the codec that is set on that way.
    public static func megabits(network: Int, for codec: Codec) -> Int { codec == .pyrowave ? network : min(network, mostUntested) }
}

extension Setups {
    /// Sets what a test advises for one way to the PC, as the rule for every game.
    public mutating func use(_ codec: Codec, megabits: Int, by way: Way) {
        // Codec and bitrate go by the way, so any screen will do.
        let place = Place(.iPad, way)
        set(.codec, to: .choice(codec.rawValue), at: place, game: nil)
        set(.megabits, to: .number(Double(megabits)), at: place, game: nil)
    }
}
