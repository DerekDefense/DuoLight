import Foundation

/// Six dials hold every knob. Each has one main knob, turned straight away, and a few finer ones behind it.
/// The words here are what the player reads, so they say what to look for, not how it works.
public struct Dial: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let symbol: String
    public let knobs: [KnobInfo]
    public var main: KnobInfo { knobs[0] }
}

public struct KnobInfo: Identifiable, Sendable {
    public enum Range: Sendable {
        case flag
        case steps([Double], unit: String)
        case choices([(value: String, name: String)])
    }
    /// What happens to the game when it changes.
    public enum Effect: Sendable {
        case atOnce       // the app does it alone
        case fromPC       // the PC has to change what it sends: at once with DuoShine, otherwise a quick reconnect
        case reconnect    // always a quick reconnect
    }

    public let knob: Knob
    public let name: String
    public let look: String
    public let range: Range
    public let effect: Effect
    public var id: Knob { knob }

    /// For small places.
    public var short: String {
        switch knob {
        case .fullColour: "4:4:4"
        case .tenBit: "10-bit"
        case .encryptPicture: "Encrypt"
        case .soundOnPC: "PC speakers"
        case .swapButtons: "Swap A/B"
        case .ownScreen: "PC's screen"
        case .accurate: "Accurate"
        case .everyChannel: "Force surround"
        case .slowMegabits: "Slow Wi-Fi"
        case .output: "Display"
        case .correction: "Correction"
        default: name
        }
    }
    /// Whether it means anything as things are set. One's own height only counts when that is chosen, a slow Wi-Fi only on Wi-Fi,
    /// forcing HDR only with HDR, and the way to a display only on one.
    public func isShown(in setup: Setup) -> Bool {
        switch knob {
        case .ownHeight: setup.choice(.resolution) == "own"
        case .slowMegabits: setup.byCable != true
        case .forceHDR: setup.flag(.hdr)
        case .output: setup.onDisplay == true
        case .correction: setup.onDisplay == true && setup.choice(.output) == "corrected"
        default: true
        }
    }
    /// The app does it alone, without the PC.
    public var isLocal: Bool { if case .atOnce = effect { true } else { false } }

    public func text(_ value: Setting) -> String {
        switch (range, value) {
        case (_, .number(0)) where knob == .peak || knob == .slowMegabits: return "Automatic"
        case (_, .flag(let on)): return on ? "On" : "Off"
        case (.steps(_, let unit), .number(let number)):
            let digits = number == number.rounded() ? String(Int(number)) : String(format: "%.1f", number)
            return unit == "%" ? digits + "%" : unit.isEmpty ? digits : digits + " " + unit
        case (.choices(let all), .choice(let one)): return all.first { $0.value == one }?.name ?? one
        default: return "–"
        }
    }

    /// For a round dial, and for a controller's row.
    public func brief(_ value: Setting) -> String {
        guard knob == .ownScreen else { return text(value) }
        return value == .choice("tv") ? "TV" : "This device"
    }

    /// The next value in a direction, or nil at the end.
    public func stepped(_ value: Setting, by step: Int) -> Setting? {
        switch (range, value) {
        case (.flag, .flag(let on)): return step > 0 ? (on ? nil : .flag(true)) : (on ? .flag(false) : nil)
        case (.steps(let all, _), .number(let number)):
            let next = step > 0 ? all.first { $0 > number + 0.001 } : all.last { $0 < number - 0.001 }
            return next.map { .number($0) }
        case (.choices(let all), .choice(let one)):
            let next = (all.firstIndex { $0.value == one } ?? 0) + step
            return all.indices.contains(next) ? .choice(all[next].value) : nil
        default: return nil
        }
    }

    /// How far along its range a value is, 0 to 1.
    public func position(_ value: Setting) -> Double {
        switch (range, value) {
        case (_, .flag(let on)): return on ? 1 : 0
        case (.steps(let all, _), .number(let number)):
            guard all.count > 1 else { return 1 }
            guard let above = all.firstIndex(where: { $0 >= number }) else { return 1 }
            guard above > 0 else { return 0 }
            let part = (number - all[above - 1]) / (all[above] - all[above - 1])
            return (Double(above - 1) + part) / Double(all.count - 1)
        case (.choices(let all), .choice(let one)):
            return all.count > 1 ? Double(all.firstIndex { $0.value == one } ?? 0) / Double(all.count - 1) : 1
        default: return 0
        }
    }

    /// The value nearest to a place along the range, for a finger on the dial.
    public func value(at position: Double) -> Setting {
        let position = min(max(position, 0), 1)
        switch range {
        case .flag: return .flag(position >= 0.5)
        case .steps(let all, _): return .number(all[Int((position * Double(all.count - 1)).rounded())])
        case .choices(let all): return .choice(all[Int((position * Double(all.count - 1)).rounded())].value)
        }
    }
}

public enum Dials {
    public static let megabits: [Double] = [10, 20, 30, 40, 50, 60, 80, 100, 125, 150, 200, 250, 300, 350, 400, 450, 500, 600, 700, 800, 1000, 1200, 1400, 1600, 1800, 2000, 2200, 2400]

    public static let all: [Dial] = [
        Dial(id: "stream", name: "Detail", symbol: "camera.macro", knobs: [
            KnobInfo(knob: .megabits, name: "Bitrate", look: "Watch grass, rain and fast turns: smearing means too little. A stutter now and then means more than your network can carry.",
                     range: .steps(megabits, unit: "Mbps"), effect: .fromPC),
            KnobInfo(knob: .codec, name: "Codec", look: "HEVC and AV1 look best for their size. PyroWave trades a lot of bitrate for less delay, needs DuoShine, and remembers a bitrate of its own: from 300 up. Best by cable.",
                     range: .choices([("hevc", "HEVC"), ("av1", "AV1"), ("pyrowave", "PyroWave"), ("h264", "H.264")]), effect: .reconnect),
            KnobInfo(knob: .fullColour, name: "Full colour (4:4:4)", look: "Look at thin red or blue text on dark. Without it, colour is sent at half the sharpness.",
                     range: .flag, effect: .reconnect),
            KnobInfo(knob: .protection, name: "Loss protection", look: "Extra data that repairs small losses on the way. Turn it up if the figures show lost frames, down if there are none.",
                     range: .steps([0, 5, 10, 15, 20, 30, 40, 50], unit: "%"), effect: .fromPC),
            KnobInfo(knob: .slowMegabits, name: "When Wi-Fi is slow", look: "If Wi-Fi loses much more than usual during a game, this bitrate is offered for the rest of it. Automatic is half of the bitrate.",
                     range: .steps([0] + megabits, unit: "Mbps"), effect: .atOnce),
            KnobInfo(knob: .encryptPicture, name: "Encrypt picture and sound", look: "Costs next to nothing on these devices. What you press is always encrypted.",
                     range: .flag, effect: .reconnect),
        ]),
        Dial(id: "size", name: "Resolution", symbol: "viewfinder", knobs: [
            KnobInfo(knob: .resolution, name: "Resolution", look: "Automatic gives every pixel of the screen its own. Look at small text and thin wires. Fewer pixels are easier for the PC.",
                     range: .choices([("auto", "Automatic"), ("2160", "4K"), ("1440", "1440p"), ("1080", "1080p"), ("own", "Own height")]), effect: .fromPC),
            KnobInfo(knob: .ownHeight, name: "Own height", look: "How many pixels high the picture is. The width follows the shape.",
                     range: .steps([720, 800, 900, 1000, 1200, 1300, 1600, 1800, 2000, 2400, 2880], unit: ""), effect: .fromPC),
            KnobInfo(knob: .fit, name: "Shape", look: "Fit the screen makes the PC draw in the screen's own shape. Whole picture and Fill are for games that insist on 16:9.",
                     range: .choices([("whole", "Fit the screen"), ("wide", "16:9, whole picture"), ("fill", "16:9, fill")]), effect: .fromPC),
            KnobInfo(knob: .ownScreen, name: "The PC's screen", look: "The game gets a screen of exactly this device's size, speed and HDR. The TV goes dark while you play and comes back when you leave. Needs DuoShine on SteamOS.",
                     range: .choices([("own", "Made for this device"), ("tv", "Same as the TV")]), effect: .fromPC),
            KnobInfo(knob: .output, name: "Way to the display", look: "iPadOS enlarges what an app draws for a display and shrinks it again, which makes fine lines wavy. Corrected draws the picture so that it comes out right after that, and works with every codec. Take over asks it to set the display up for the game alone, and the display may turn black for a moment. Straight through leaves DuoLight’s own drawing out: no HDR brightness, no figures, and not with PyroWave. If something looks wrong, try the others.",
                     range: .choices([("own", "Take over"), ("plain", "Standard"), ("corrected", "Corrected"), ("video", "Video"), ("half", "Video, 4:2:0"), ("direct", "Straight through")]), effect: .atOnce),
            KnobInfo(knob: .correction, name: "Correction strength", look: "Look at small text and thin lines. Too low is soft, too high puts thin pale or dark lines around edges. Begin with 3.",
                     range: .steps(Shrink.strengths.map(Double.init), unit: ""), effect: .atOnce),
            KnobInfo(knob: .upscale, name: "Enlarging", look: "Only matters when the picture has fewer pixels than the screen. Crisp keeps edges tighter; it can make noise tighter too.",
                     range: .choices([("smooth", "Smooth"), ("crisp", "Crisp")]), effect: .atOnce),
            KnobInfo(knob: .sharpen, name: "Edge lift", look: "Lifts soft edges. Pale outlines around things mean too much.",
                     range: .steps([0, 10, 20, 30, 40, 50, 60, 80, 100], unit: "%"), effect: .atOnce),
        ]),
        Dial(id: "motion", name: "Motion", symbol: "wind", knobs: [
            KnobInfo(knob: .speed, name: "Frame rate", look: "Turn the camera slowly and follow something with your eyes. Higher is clearer in motion and quicker to answer.",
                     range: .steps([30, 40, 60, 80, 90, 100, 120], unit: "fps"), effect: .fromPC),
            KnobInfo(knob: .pacing, name: "Timing", look: "Even shows frames at a steady beat. Soonest shows each one the moment it is ready: quicker, sometimes less smooth. Quick is on trial: even as well, and each picture goes to the screen without a place asked for in advance.",
                     range: .choices([("even", "Even"), ("soonest", "Soonest"), ("quick", "Quick")]), effect: .atOnce),
        ]),
        Dial(id: "colour", name: "Colour", symbol: "circle.lefthalf.filled", knobs: [
            KnobInfo(knob: .hdr, name: "HDR", look: "Look at lamps, sky and fire: they should be bright without washing out. The game needs HDR on too.",
                     range: .flag, effect: .reconnect),
            KnobInfo(knob: .forceHDR, name: "Force HDR", look: "For a display that shows HDR although iPadOS says it can't.",
                     range: .flag, effect: .reconnect),
            KnobInfo(knob: .peak, name: "HDR brightness", look: "The brightest that the picture gets, at once. A game makes its own picture for it once it starts again. Give it the same figure if it asks for one. Automatic is worked out from this screen.",
                     range: .steps([0, 400, 600, 800, 1000, 1300, 1600, 1800, 2000, 2200, 2500, 3000, 4000], unit: "nits"), effect: .fromPC),
            KnobInfo(knob: .accurate, name: "Accurate brightness", look: "While a game shows HDR, sets this screen to the brightness that HDR is made for, and puts yours back when you leave. Moving iOS's own slider overrides it.",
                     range: .flag, effect: .atOnce),
            KnobInfo(knob: .tenBit, name: "Smooth shades (10-bit)", look: "Look at fog and evening skies: bands should disappear. HDR always uses it.",
                     range: .flag, effect: .reconnect),
            KnobInfo(knob: .glow, name: "Brightness", look: "Moves everything up or down before it reaches the screen.",
                     range: .steps([50, 60, 70, 80, 90, 100, 110, 120, 130, 140, 150], unit: "%"), effect: .atOnce),
            KnobInfo(knob: .vividness, name: "Vividness", look: "100% is what the game's makers chose.",
                     range: .steps([0, 50, 80, 90, 100, 110, 120, 130, 140, 150], unit: "%"), effect: .atOnce),
            KnobInfo(knob: .shadows, name: "Shadows", look: "Lifts the darkest parts so you can see into them.",
                     range: .steps([0, 10, 20, 30, 40, 50], unit: "%"), effect: .atOnce),
        ]),
        Dial(id: "sound", name: "Sound", symbol: "hifispeaker.2", knobs: [
            KnobInfo(knob: .volume, name: "Volume", look: "The game's own loudness, beside the volume buttons.",
                     range: .steps([0, 10, 20, 30, 40, 50, 60, 70, 80, 90, 100], unit: "%"), effect: .atOnce),
            KnobInfo(knob: .speakers, name: "Speakers", look: "5.1 and 7.1 become surround in headphones, and separate speakers where there are some. With Spatial Audio on, iOS does it and can follow your head.",
                     range: .choices([("stereo", "Stereo"), ("5.1", "5.1"), ("7.1", "7.1")]), effect: .reconnect),
            KnobInfo(knob: .everyChannel, name: "Force surround", look: "For a display or receiver with 5.1 that iOS takes for stereo. Sends every channel anyway. If voices go missing, turn it off.",
                     range: .flag, effect: .atOnce),
            KnobInfo(knob: .soundDelay, name: "Sound cushion", look: "Lower keeps sound closer to the picture. Crackling means too low.",
                     range: .steps([10, 20, 30, 40, 60, 80, 120], unit: "ms"), effect: .atOnce),
            KnobInfo(knob: .soundOnPC, name: "Play on the PC too", look: "The PC's own speakers keep playing.",
                     range: .flag, effect: .reconnect),
        ]),
        Dial(id: "feel", name: "Controller", symbol: "gamecontroller", knobs: [
            KnobInfo(knob: .rumble, name: "Rumble", look: "How strongly the controller shakes.",
                     range: .steps([0, 20, 40, 60, 80, 100], unit: "%"), effect: .atOnce),
            KnobInfo(knob: .triggerStrength, name: "Triggers", look: "Resistance and rumble in the triggers, for games that use them.",
                     range: .steps([0, 20, 40, 60, 80, 100], unit: "%"), effect: .atOnce),
            KnobInfo(knob: .deadZone, name: "Stick centre", look: "Raise it if things drift with your thumbs off the sticks.",
                     range: .steps([0, 2, 5, 8, 12, 16, 20], unit: "%"), effect: .atOnce),
            KnobInfo(knob: .motion, name: "Motion sensors", look: "For games that aim by tilting.", range: .flag, effect: .atOnce),
            KnobInfo(knob: .touchpad, name: "Touchpad", look: "Sends your finger on the touchpad to the game.", range: .flag, effect: .atOnce),
            KnobInfo(knob: .light, name: "Light", look: "Lets the game choose the controller's colour.", range: .flag, effect: .atOnce),
            KnobInfo(knob: .holdForSteam, name: "Hold for Steam", look: "The two small buttons in the middle of the controller: hold the left one for the Steam menu, the right one for Quick Access. Turn it off for a game with long presses of its own.", range: .flag, effect: .atOnce),
            KnobInfo(knob: .swapButtons, name: "Swap A/B and X/Y", look: "For controllers with Nintendo's lettering.", range: .flag, effect: .atOnce),
        ]),
    ]

    public static func info(_ knob: Knob) -> KnobInfo { byKnob[knob]! }
    private static let byKnob = Dictionary(uniqueKeysWithValues: all.flatMap(\.knobs).map { ($0.knob, $0) })
}

/// Settings that stand together under one name.
public struct KnobGroup: Identifiable, Sendable {
    public let id: String, name: String, symbol: String, knobs: [KnobInfo]
}

/// The menu over a running game: what is changed most, and then everything else in the order of the dials. Nothing is in it twice.
public enum GameMenu {
    public static let groups: [KnobGroup] = {
        let most: [Knob] = [.megabits, .codec, .speed, .hdr, .forceHDR, .fullColour, .volume]
        return [KnobGroup(id: "main", name: "Main", symbol: "star", knobs: most.map(Dials.info))] + Dials.all.map { dial in
            let connection = dial.id == "stream"
            return KnobGroup(id: dial.id, name: connection ? "Connection" : dial.name, symbol: connection ? "point.3.connected.trianglepath.dotted" : dial.symbol, knobs: dial.knobs.filter { !most.contains($0.knob) })
        }
    }()
}

/// The page with all settings, by what they go by: the way to the PC, then the screen, then what is the same everywhere.
public enum SettingsPage {
    public struct Part: Identifiable, Sendable {
        public let home: Knob.Home, groups: [KnobGroup]
        public var id: Knob.Home { home }
    }
    public static let parts: [Part] = [Knob.Home.way, .screen, .everywhere].map { home in
        Part(home: home, groups: Dials.all.compactMap { dial in
            let knobs = dial.knobs.filter { $0.knob.home == home }
            guard !knobs.isEmpty else { return nil }
            guard dial.id == "stream" else { return KnobGroup(id: dial.id, name: dial.name, symbol: dial.symbol, knobs: knobs) }
            return home == .way ? KnobGroup(id: "way", name: "Connection", symbol: "point.3.connected.trianglepath.dotted", knobs: knobs)
                : KnobGroup(id: "encryption", name: "Encryption", symbol: "lock", knobs: knobs)
        })
    }
}
