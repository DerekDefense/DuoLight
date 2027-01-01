import Foundation

/// Everything that can be tuned. The names are what gets saved, so they never change.
public enum Knob: String, CaseIterable, Codable, CodingKeyRepresentable, Sendable {
    case resolution, ownHeight, fit, upscale, sharpen
    case speed, pacing
    case hdr, fullColour, tenBit, glow, vividness, shadows
    /// HDR although the screen says that it can't.
    case forceHDR
    case megabits, codec, protection, encryptPicture
    case speakers, volume, soundDelay, soundOnPC
    case rumble, triggerStrength, deadZone, motion, touchpad, light, swapButtons, holdForSteam
    /// What Detail is turned to while the codec is PyroWave, which needs several times as much. The interface only ever sees `megabits`.
    case waveMegabits
    /// Which screen the game gets on the PC, and how bright the picture may get, in nits. 0 is worked out from this screen.
    case ownScreen, peak
    /// Whether this device's screen is set to the brightness that HDR is made for, while there is HDR.
    case accurate
    /// Whether a display or receiver gets every channel, although iOS says that it only takes stereo.
    case everyChannel
    /// The bitrate that is offered when Wi-Fi gets slow during a game. 0 is half of the bitrate.
    case slowMegabits
    /// By which of the system's ways the picture gets to a connected display: as a video, or as an app's drawing.
    case output
    /// How strongly the system's shrinking is made up for, 1 to 5, where the way is the corrected one.
    case correction

    /// What a setting goes by. Each has one home, so nothing has to be set twice.
    public enum Home: Sendable { case way, screen, everywhere }
    public var home: Home {
        switch self {
        case .megabits, .waveMegabits, .codec, .fullColour, .protection, .slowMegabits: .way
        // Encryption is agreed on when a stream begins, so one that went by the way would end with the cable.
        case .rumble, .triggerStrength, .deadZone, .motion, .touchpad, .light, .swapButtons, .holdForSteam, .encryptPicture: .everywhere
        default: .screen
        }
    }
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

/// The screens a game can be on. Each keeps its own picture and sound.
public enum Screen: String, CaseIterable, Codable, Sendable {
    case outer, inner, table, iPad, display

    /// The screen whose settings this one has too, unless something was set for it: folding changes nothing by itself.
    public var follows: Screen? { self == .outer || self == .table ? .inner : nil }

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

/// Where a game is played: on which screen, and by which way to the PC.
public struct Place: Hashable, Sendable {
    public var screen: Screen, way: Way
    public init(_ screen: Screen, _ way: Way) { self.screen = screen; self.way = way }

    func shelf(_ home: Knob.Home) -> String { switch home { case .way: way.rawValue; case .screen: screen.rawValue; case .everywhere: "everywhere" } }
    /// Where what counts here is kept, the later over the earlier.
    var shelves: [String] { [way.rawValue, screen.follows?.rawValue, screen.rawValue, shelf(.everywhere)].compactMap { $0 } }
}

/// Values for every knob.
public struct Setup: Equatable, Codable, Sendable {
    public private(set) var values: [Knob: Setting]
    /// Detail for the other codecs, in case PyroWave turns out not to be possible.
    public internal(set) var ordinaryMegabits: Double?
    /// Whether these are the settings for a cable, where some mean nothing.
    public private(set) var byCable: Bool?
    /// Whether these are the settings for a connected display, which has some of its own.
    public private(set) var onDisplay: Bool?

    public init(_ values: [Knob: Setting] = [:]) { self.values = values }

    public static func standard(for screen: Screen, by way: Way = .wireless) -> Setup {
        var setup = Setup([
            .resolution: .choice("auto"), .ownHeight: .number(1200), .fit: .choice("whole"), .upscale: .choice("smooth"), .sharpen: .number(0),
            .speed: .number(120), .pacing: .choice("even"),
            .hdr: .flag(true), .fullColour: .flag(true), .tenBit: .flag(true),
            .glow: .number(100), .vividness: .number(100), .shadows: .number(0),
            .megabits: .number(150), .codec: .choice("hevc"), .protection: .number(20), .encryptPicture: .flag(true),
            .speakers: .choice("7.1"), .volume: .number(100), .soundDelay: .number(30), .soundOnPC: .flag(false),
            .rumble: .number(100), .triggerStrength: .number(100), .deadZone: .number(5), .motion: .flag(true),
            .touchpad: .flag(true), .light: .flag(true), .swapButtons: .flag(false), .holdForSteam: .flag(true),
            .waveMegabits: .number(500), .ownScreen: .choice("own"), .peak: .number(0), .accurate: .flag(true), .everyChannel: .flag(false),
            .slowMegabits: .number(0), .forceHDR: .flag(false), .output: .choice("own"), .correction: .number(3),
        ])
        if way == .cable { setup.byCable = true }
        if screen == .display { setup.onDisplay = true }
        if screen == .display || screen == .iPad { setup[.megabits] = .number(way == .cable ? 300 : 200) }
        return setup
    }

    public subscript(knob: Knob) -> Setting {
        get { values[knob] ?? Setup.standard(for: .inner).values[knob]! }
        set { values[knob] = newValue }
    }

    /// The short side of the picture that is asked for, in pixels. Nil gives every pixel of the screen its own.
    public var pictureHeight: Int? {
        switch choice(.resolution) {
        case "auto": nil
        case "own": Int(number(.ownHeight))
        case let one: Int(one)
        }
    }

    public func flag(_ knob: Knob) -> Bool { if case .flag(let value) = self[knob] { value } else { false } }
    public func number(_ knob: Knob) -> Double { if case .number(let value) = self[knob] { value } else { 0 } }
    public func choice(_ knob: Knob) -> String { if case .choice(let value) = self[knob] { value } else { "" } }

    public func laying(_ other: [Knob: Setting]) -> Setup {
        // A saved value of the wrong kind, from a damaged file or an older version, is ignored.
        var laid = self
        laid.values.merge(other.filter { knob, value in values[knob].map { Setup.sameKind($0, value) } ?? true }) { $1 }
        return laid
    }

    static func sameKind(_ a: Setting, _ b: Setting) -> Bool {
        switch (a, b) {
        case (.flag, .flag), (.number, .number), (.choice, .choice): true
        default: false
        }
    }
}

/// What was changed by hand, and for what. Bitrate, codec and the like go by the way to the PC, picture and sound by the screen, and the
/// controller is the same everywhere. A game's own changes win over those for every game.
public struct Setups: Equatable, Codable, Sendable {
    /// By shelf: "wireless" or "cable", a screen's name, or "everywhere".
    private var screens: [String: [Knob: Setting]] = [:]
    /// By shelf and game: "cable/Hades".
    private var games: [String: [Knob: Setting]] = [:]
    private var version = 2

    public init() {}

    static func key(_ game: String, _ shelf: String) -> String { "\(shelf)/\(game)" }

    public func setup(at place: Place, game: String?) -> Setup {
        var setup = Setup.standard(for: place.screen, by: place.way)
        for shelf in place.shelves { setup = setup.laying(screens[shelf] ?? [:]) }
        if let game { for shelf in place.shelves { setup = setup.laying(games[Self.key(game, shelf)] ?? [:]) } }
        if setup.choice(.codec) == "pyrowave" { setup.ordinaryMegabits = setup.number(.megabits); setup[.megabits] = setup[.waveMegabits] }
        return setup
    }
    /// What is turned with this knob here, and where it is kept.
    private func home(_ knob: Knob, _ place: Place, _ game: String?) -> (Knob, String) {
        (knob == .megabits && setup(at: place, game: game).ordinaryMegabits != nil ? .waveMegabits : knob, place.shelf(knob.home))
    }

    /// Where a knob's present value comes from. `inner`: it is the inner screen's, and is taken back there.
    public enum Source: Sendable { case standard, everyGame, game, inner }
    public func source(of knob: Knob, at place: Place, game: String?) -> Source {
        let (knob, shelf) = home(knob, place, game)
        if let game, games[Self.key(game, shelf)]?[knob] != nil { return .game }
        let inner = knob.home == .screen ? place.screen.follows?.rawValue : nil
        if let game, let inner, games[Self.key(game, inner)]?[knob] != nil { return .inner }
        if screens[shelf]?[knob] != nil { return .everyGame }
        return inner.flatMap { screens[$0]?[knob] } != nil ? .inner : .standard
    }

    public mutating func set(_ knob: Knob, to value: Setting, at place: Place, game: String?) {
        let (knob, shelf) = home(knob, place, game)
        if let game { games[Self.key(game, shelf), default: [:]][knob] = value }
        else { screens[shelf, default: [:]][knob] = value }
    }

    /// Takes back the change that was made here and counts: the game's own, or the one for every game. What a screen only has
    /// from the inner one stays.
    public mutating func forget(_ knob: Knob, at place: Place, game: String?) {
        let from = source(of: knob, at: place, game: game), (knob, shelf) = home(knob, place, game)
        if from == .game, let game { games[Self.key(game, shelf)]?[knob] = nil }
        else if from == .everyGame { screens[shelf]?[knob] = nil }
    }

    // MARK: A game's own

    /// Makes what this game changed for this place the rule for every game.
    public mutating func useEverywhere(at place: Place, from game: String) {
        // What the game has from the inner screen counts here too, also over what every game had for this screen.
        for knob in place.screen.follows.flatMap({ games[Self.key(game, $0.rawValue)] })?.keys.map({ $0 }) ?? [] { screens[place.screen.rawValue]?[knob] = nil }
        for shelf in place.shelves {
            guard let own = games.removeValue(forKey: Self.key(game, shelf)) else { continue }
            screens[shelf, default: [:]].merge(own) { $1 }
        }
    }
    public func hasOwn(_ game: String, at place: Place) -> Bool { place.shelves.contains { !(games[Self.key(game, $0)] ?? [:]).isEmpty } }
    /// Whether a folded and a half folded device ask for a picture of the same size as an open one.
    public func foldsAlike(by way: Way, game: String?) -> Bool {
        let all = [Screen.inner, .outer, .table].map { setup(at: Place($0, way), game: game) }
        return all.allSatisfy { $0.pictureHeight == all[0].pictureHeight && $0.choice(.fit) == all[0].choice(.fit) }
    }

    private static func owner(_ key: String) -> String { String(key.drop { $0 != "/" }.dropFirst()) }
    /// Every game with changes of its own, and how many.
    public var own: [(game: String, count: Int)] {
        Dictionary(grouping: games.filter { !$0.value.isEmpty }, by: { Self.owner($0.key) }).map { ($0.key, $0.value.map(\.value.count).reduce(0, +)) }.sorted { $0.0 < $1.0 }
    }
    /// The game then follows what counts for every game, on every screen and by every way.
    public mutating func forget(_ game: String) { games = games.filter { Self.owner($0.key) != game } }

    // MARK: Every game's

    public var hasOwn: Bool { screens.values.contains { !$0.isEmpty } }
    /// Back to the standard, on every screen and by every way. Games keep what is their own.
    public mutating func forgetEveryGame() { screens = [:] }

    // MARK: From before

    public init(from decoder: Decoder) throws {
        let all = try decoder.container(keyedBy: CodingKeys.self)
        // By name first: a setting that there no longer is, such as "sharpness" up to 1.3.0-beta.6, is left behind.
        func read(_ key: CodingKeys) throws -> [String: [Knob: Setting]] {
            (try all.decodeIfPresent([String: [String: Setting]].self, forKey: key) ?? [:]).mapValues { values in
                Dictionary(uniqueKeysWithValues: values.compactMap { name, value in Knob(rawValue: name).map { ($0, value) } })
            }
        }
        screens = try read(.screens)
        games = try read(.games)
        guard try all.decodeIfPresent(Int.self, forKey: .version) == nil else { return }
        screens = Self.sorted(screens)
        var moved: [String: [Knob: Setting]] = [:]
        for game in Set(games.keys.map(Self.owner)) {
            var own: [String: [Knob: Setting]] = [:]
            for (key, values) in games where Self.owner(key) == game { own[String(key.prefix { $0 != "/" })] = values }
            for (shelf, values) in Self.sorted(own) { moved[Self.key(game, shelf)] = values }
        }
        games = moved
    }

    /// Up to 1.3.0-beta.5 everything went by the screen. What now goes by the way counts for both, except for what is more than Wi-Fi
    /// can be relied on for: PyroWave, and more than 300 Mbps. That goes to the cable, and Wi-Fi begins with the standard.
    private static func sorted(_ old: [String: [Knob: Setting]]) -> [String: [Knob: Setting]] {
        var new: [String: [Knob: Setting]] = [:]
        for screen in [Screen.iPad, .inner, .outer, .table, .display] {
            for (knob, value) in old[screen.rawValue] ?? [:] {
                // The first screen's word counts where several have one.
                func put(_ shelf: String) { if new[shelf]?[knob] == nil { new[shelf, default: [:]][knob] = value } }
                switch knob.home {
                case .screen: put(screen.rawValue)
                case .everywhere: put("everywhere")
                case .way:
                    put(Way.cable.rawValue)
                    if knob == .waveMegabits || value == .choice("pyrowave") { continue }
                    if knob == .megabits, case .number(let megabits) = value, megabits > 300 { continue }
                    put(Way.wireless.rawValue)
                }
            }
        }
        return new
    }
}
