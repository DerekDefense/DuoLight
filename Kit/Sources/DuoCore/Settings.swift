import Foundation

/// Everything that can be tuned. The names are what gets saved, so they never change.
public enum Knob: String, CaseIterable, Codable, CodingKeyRepresentable, Sendable {
    case sharpness, fit, upscale, sharpen
    case speed, pacing
    case hdr, fullColour, tenBit, glow, vividness, shadows
    case megabits, codec, protection, encryptPicture
    case speakers, volume, soundDelay, soundOnPC
    case rumble, triggerStrength, deadZone, motion, touchpad, light, swapButtons
    /// What Detail is turned to while the codec is PyroWave, which needs several times as much. The interface only ever sees `megabits`.
    case waveMegabits
}

public enum Setting: Hashable, Codable, Sendable {
    case flag(Bool), number(Double), choice(String)

    public init(from decoder: Decoder) throws {
        let one = try decoder.singleValueContainer()
        if let flag = try? one.decode(Bool.self) { self = .flag(flag) }
        else if let number = try? one.decode(Double.self) { self = .number(number) }
        else { self = .choice(try one.decode(String.self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var one = encoder.singleValueContainer()
        switch self {
        case .flag(let flag): try one.encode(flag)
        case .number(let number): try one.encode(number)
        case .choice(let text): try one.encode(text)
        }
    }
}

/// The screens a game can be on. Each keeps its own setup.
public enum Screen: String, CaseIterable, Codable, Sendable {
    case outer, inner, table, iPad, display

    public var name: String {
        switch self {
        case .outer: "Outer screen"
        case .inner: "Inner screen"
        case .table: "Half folded"
        case .iPad: "iPad"
        case .display: "Big display"
        }
    }
}

/// Values for every knob.
public struct Setup: Equatable, Codable, Sendable {
    public private(set) var values: [Knob: Setting]
    /// Detail for the other codecs, in case PyroWave turns out not to be possible.
    public internal(set) var ordinaryMegabits: Double?

    public init(_ values: [Knob: Setting] = [:]) { self.values = values }

    public static func standard(for screen: Screen) -> Setup {
        var setup = Setup([
            .sharpness: .number(100), .fit: .choice("whole"), .upscale: .choice("smooth"), .sharpen: .number(0),
            .speed: .number(120), .pacing: .choice("even"),
            .hdr: .flag(true), .fullColour: .flag(true), .tenBit: .flag(true),
            .glow: .number(100), .vividness: .number(100), .shadows: .number(0),
            .megabits: .number(150), .codec: .choice("hevc"), .protection: .number(20), .encryptPicture: .flag(true),
            .speakers: .choice("7.1"), .volume: .number(100), .soundDelay: .number(30), .soundOnPC: .flag(false),
            .rumble: .number(100), .triggerStrength: .number(100), .deadZone: .number(5), .motion: .flag(true),
            .touchpad: .flag(true), .light: .flag(true), .swapButtons: .flag(false),
            .waveMegabits: .number(500),
        ])
        if screen == .outer { setup[.megabits] = .number(100); setup[.waveMegabits] = .number(300) }
        if screen == .display || screen == .iPad { setup[.megabits] = .number(200) }
        return setup
    }

    public subscript(knob: Knob) -> Setting {
        get { values[knob] ?? Setup.standard(for: .inner).values[knob]! }
        set { values[knob] = newValue }
    }

    public func flag(_ knob: Knob) -> Bool { if case .flag(let value) = self[knob] { value } else { false } }
    public func number(_ knob: Knob) -> Double { if case .number(let value) = self[knob] { value } else { 0 } }
    public func choice(_ knob: Knob) -> String { if case .choice(let value) = self[knob] { value } else { "" } }

    public func laying(_ other: [Knob: Setting]) -> Setup {
        // A saved value of the wrong kind, from a damaged file or an older version, is ignored.
        Setup(values.merging(other.filter { knob, value in values[knob].map { Setup.sameKind($0, value) } ?? true }) { $1 })
    }

    static func sameKind(_ a: Setting, _ b: Setting) -> Bool {
        switch (a, b) {
        case (.flag, .flag), (.number, .number), (.choice, .choice): true
        default: false
        }
    }
}

/// What was changed by hand, and where. A game's own changes on a screen win over that screen's.
public struct Setups: Equatable, Codable, Sendable {
    public private(set) var screens: [String: [Knob: Setting]] = [:]
    public private(set) var games: [String: [Knob: Setting]] = [:]

    public init() {}

    static func key(_ game: String, _ screen: Screen) -> String { "\(screen.rawValue)/\(game)" }

    public func setup(for screen: Screen, game: String?) -> Setup {
        var setup = Setup.standard(for: screen).laying(screens[screen.rawValue] ?? [:])
        if let game { setup = setup.laying(games[Self.key(game, screen)] ?? [:]) }
        if setup.choice(.codec) == "pyrowave" { setup.ordinaryMegabits = setup.number(.megabits); setup[.megabits] = setup[.waveMegabits] }
        return setup
    }
    private func place(_ knob: Knob, _ screen: Screen, _ game: String?) -> Knob {
        knob == .megabits && setup(for: screen, game: game).ordinaryMegabits != nil ? .waveMegabits : knob
    }

    /// Where a knob's present value comes from.
    public enum Source: Sendable { case standard, screen, game }
    public func source(of knob: Knob, on screen: Screen, game: String?) -> Source {
        let knob = place(knob, screen, game)
        if let game, games[Self.key(game, screen)]?[knob] != nil { return .game }
        return screens[screen.rawValue]?[knob] != nil ? .screen : .standard
    }

    public mutating func set(_ knob: Knob, to value: Setting, on screen: Screen, game: String?) {
        let knob = place(knob, screen, game)
        if let game { games[Self.key(game, screen), default: [:]][knob] = value }
        else { screens[screen.rawValue, default: [:]][knob] = value }
    }

    /// Makes this game's changes the rule for every game on this screen.
    public mutating func useEverywhere(on screen: Screen, from game: String) {
        guard let own = games.removeValue(forKey: Self.key(game, screen)) else { return }
        screens[screen.rawValue, default: [:]].merge(own) { $1 }
    }

    public mutating func forget(_ game: String, on screen: Screen) { games[Self.key(game, screen)] = nil }
    public mutating func forget(_ knob: Knob, on screen: Screen, game: String?) {
        let knob = place(knob, screen, game)
        if let game, games[Self.key(game, screen)]?.removeValue(forKey: knob) != nil { return }
        screens[screen.rawValue]?[knob] = nil
    }
    public func hasOwn(_ game: String, on screen: Screen) -> Bool { !(games[Self.key(game, screen)] ?? [:]).isEmpty }
}
