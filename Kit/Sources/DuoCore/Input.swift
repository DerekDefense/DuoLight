import CEngine
import Foundation

/// A controller's state, in the engine's terms.
public struct Pad: Equatable, Sendable {
    public struct Buttons: OptionSet, Sendable {
        public let rawValue: Int32
        public init(rawValue: Int32) { self.rawValue = rawValue }
        public static let up = Buttons(rawValue: UP_FLAG), down = Buttons(rawValue: DOWN_FLAG), left = Buttons(rawValue: LEFT_FLAG), right = Buttons(rawValue: RIGHT_FLAG)
        public static let a = Buttons(rawValue: A_FLAG), b = Buttons(rawValue: B_FLAG), x = Buttons(rawValue: X_FLAG), y = Buttons(rawValue: Y_FLAG)
        public static let menu = Buttons(rawValue: PLAY_FLAG), options = Buttons(rawValue: BACK_FLAG), home = Buttons(rawValue: SPECIAL_FLAG)
        public static let l1 = Buttons(rawValue: LB_FLAG), r1 = Buttons(rawValue: RB_FLAG), l3 = Buttons(rawValue: LS_CLK_FLAG), r3 = Buttons(rawValue: RS_CLK_FLAG)
        public static let touchpad = Buttons(rawValue: TOUCHPAD_FLAG), share = Buttons(rawValue: MISC_FLAG)
        public static let paddle1 = Buttons(rawValue: PADDLE1_FLAG), paddle2 = Buttons(rawValue: PADDLE2_FLAG), paddle3 = Buttons(rawValue: PADDLE3_FLAG), paddle4 = Buttons(rawValue: PADDLE4_FLAG)
    }

    public var buttons: Buttons = []
    public var l2: Float = 0, r2: Float = 0
    public var left = SIMD2<Float>(0, 0), right = SIMD2<Float>(0, 0)
    public init() {}

    /// Ignores a stick's small wander around its centre, and keeps the full range beyond it.
    public static func centred(_ stick: SIMD2<Float>, deadZone: Float) -> SIMD2<Float> {
        let length = (stick.x * stick.x + stick.y * stick.y).squareRoot()
        guard length > deadZone, deadZone < 1 else { return length > deadZone ? stick : .zero }
        return stick / length * min((length - deadZone) / (1 - deadZone), 1)
    }
}

/// Steam's two menus. SteamOS opens them for any controller: its Home button, and Home with A.
public enum SteamMenu: Sendable {
    case steam, quickAccess
    /// What a controller presses for it, one step after the other.
    public var presses: [Pad.Buttons] { self == .steam ? [.home] : [.home, [.home, .a], .home] }
}

/// The two small buttons in a controller's middle, one at a time. A short press is the game's. Held, the left one opens the Steam menu
/// and the right one Quick Access, each on the side where SteamOS shows it.
public struct MiddleButtons: Sendable {
    public static let patience = 0.5
    public var on = true
    /// Pressed, and it isn't known yet what for. The game doesn't see it.
    public private(set) var waiting: Pad.Buttons = []
    private var since = 0.0, last: Pad.Buttons = []
    /// Has opened something, and stays away from the game until it is let go.
    private var spent: Pad.Buttons = []

    public init() {}

    /// What the game gets now, what it gets for a moment as a short press, and which menu is to open.
    public mutating func see(_ now: Pad.Buttons, at time: Double) -> (game: Pad.Buttons, short: Pad.Buttons, menu: SteamMenu?) {
        let middle = now.intersection([.menu, .options]), others = now.subtracting(middle)
        var short: Pad.Buttons = [], menu: SteamMenu?
        spent.formIntersection(middle)
        let new = middle.subtracting(last)
        last = middle
        if on, !new.isEmpty, others.isEmpty { waiting = new; since = time }
        if !waiting.isEmpty {
            if !waiting.isSubset(of: middle) { short = waiting; waiting = [] }
            else if !others.isEmpty { waiting = [] }        // held together with another button: that is something of the game's
            else if time - since >= Self.patience { menu = waiting == .options ? .steam : .quickAccess; spent = waiting; waiting = [] }
        }
        return (now.subtracting(waiting).subtracting(spent), short, menu)
    }
}

/// The same two buttons pressed together. They open the menu at once. Kept down for another second, they leave the game; let go
/// before that, the menu stays. Over an open menu it isn't known at first which of the two is meant, so it waits: let go early,
/// the menu closes, and kept down, the game is left without the menu closing and opening on the way.
public struct BothMiddleButtons: Sendable {
    /// Seconds until the game is left, and for how much of them the ring stays away, so that a short press doesn't make it flash.
    public static let patience = 1.0, quiet = 0.2
    public enum Act: Equatable, Sendable {
        case open, close, leave
        /// Pressed over the open menu: nothing yet but the ring.
        case hold
        /// Let go in time after opening the menu. The ring goes away.
        case stay
    }
    private var since: Double?, overMenu = false, spent = false
    /// Pressed, and not let go since.
    public private(set) var isDown = false

    public init() {}

    /// Told whenever a button changes, and once more when the time is up. `menuIsOpen` counts at the moment they are pressed.
    public mutating func see(_ now: Pad.Buttons, menuIsOpen: Bool, at time: Double) -> Act? {
        guard now.isSuperset(of: [.menu, .options]) else {
            defer { isDown = false; since = nil; spent = false }
            return isDown && !spent ? (overMenu ? .close : .stay) : nil
        }
        guard let since else { isDown = true; since = time; overMenu = menuIsOpen; return menuIsOpen ? .hold : .open }
        guard !spent, time - since >= Self.patience else { return nil }
        spent = true
        return .leave
    }
}

public struct PadTraits: Sendable {
    public enum Family: UInt8, Sendable { case unknown = 0, xbox, playStation, nintendo }
    public var family = Family.unknown
    public var buttons: Pad.Buttons = []
    public var rumble = false, triggerRumble = false, touchpad = false, acceleration = false, rotation = false, battery = false, light = false
    public init() {}

    var bits: UInt16 {
        var bits = LI_CCAP_ANALOG_TRIGGERS
        if rumble { bits |= LI_CCAP_RUMBLE }
        if triggerRumble { bits |= LI_CCAP_TRIGGER_RUMBLE }
        if touchpad { bits |= LI_CCAP_TOUCHPAD }
        if acceleration { bits |= LI_CCAP_ACCEL }
        if rotation { bits |= LI_CCAP_GYRO }
        if battery { bits |= LI_CCAP_BATTERY_STATE }
        if light { bits |= LI_CCAP_RGB_LED }
        return UInt16(bits)
    }
}

/// Sends input to whatever stream is running. Harmless when none is.
public enum GameInput {
    public enum Touch: Sendable { case down, move, up, cancel
        var code: UInt8 { switch self { case .down: UInt8(LI_TOUCH_EVENT_DOWN); case .move: UInt8(LI_TOUCH_EVENT_MOVE); case .up: UInt8(LI_TOUCH_EVENT_UP); case .cancel: UInt8(LI_TOUCH_EVENT_CANCEL) } }
    }

    public static func arrived(_ player: Int, all: UInt16, _ traits: PadTraits) {
        LiSendControllerArrivalEvent(UInt8(player), all, traits.family.rawValue, UInt32(bitPattern: traits.buttons.rawValue), traits.bits)
    }
    public static func send(_ pad: Pad, player: Int, all: UInt16) {
        func axis(_ value: Float) -> Int16 { Int16(max(-1, min(1, value)) * 32767) }
        LiSendMultiControllerEvent(UInt8(player), all, pad.buttons.rawValue, UInt8(max(0, min(1, pad.l2)) * 255), UInt8(max(0, min(1, pad.r2)) * 255),
                                   axis(pad.left.x), axis(pad.left.y), axis(pad.right.x), axis(pad.right.y))
    }
    /// 0 to 1 from the top left of the controller's touchpad.
    public static func touchpad(_ player: Int, _ touch: Touch, finger: UInt32, x: Float, y: Float) {
        LiSendControllerTouchEvent(UInt8(player), touch.code, finger, x, y, touch == .up ? 0 : 1)
    }
    /// Degrees per second, in the engine's axes.
    public static func rotation(_ player: Int, _ x: Float, _ y: Float, _ z: Float) { LiSendControllerMotionEvent(UInt8(player), UInt8(LI_MOTION_TYPE_GYRO), x, y, z) }
    /// Metres per second squared.
    public static func acceleration(_ player: Int, _ x: Float, _ y: Float, _ z: Float) { LiSendControllerMotionEvent(UInt8(player), UInt8(LI_MOTION_TYPE_ACCEL), x, y, z) }
    public static func battery(_ player: Int, level: Float?, charging: Bool, full: Bool) {
        LiSendControllerBatteryEvent(UInt8(player), UInt8(full ? LI_BATTERY_STATE_FULL : charging ? LI_BATTERY_STATE_CHARGING : LI_BATTERY_STATE_DISCHARGING),
                                     level.map { UInt8(max(0, min(1, $0)) * 100) } ?? UInt8(LI_BATTERY_PERCENTAGE_UNKNOWN))
    }
    /// Steam's own keys for its menus, for when there is no controller: Ctrl and 1, Ctrl and 2.
    public static func keys(for menu: SteamMenu) {
        let digit: Int16 = menu == .steam ? 0x31 : 0x32, control: Int16 = 0xA2, with = CChar(MODIFIER_CTRL)
        LiSendKeyboardEvent(control, CChar(KEY_ACTION_DOWN), with); LiSendKeyboardEvent(digit, CChar(KEY_ACTION_DOWN), with)
        LiSendKeyboardEvent(digit, CChar(KEY_ACTION_UP), with); LiSendKeyboardEvent(control, CChar(KEY_ACTION_UP), 0)
    }
    /// The PC's pointer, for the lower half of a folded screen.
    public static func moveMouse(_ dx: Int, _ dy: Int) { LiSendMouseMoveEvent(Int16(clamping: dx), Int16(clamping: dy)) }
    public static func click(_ down: Bool, right: Bool = false) { LiSendMouseButtonEvent(CChar(down ? BUTTON_ACTION_PRESS : BUTTON_ACTION_RELEASE), right ? BUTTON_RIGHT : BUTTON_LEFT) }
    public static func scroll(_ amount: Int) { LiSendHighResScrollEvent(Int16(clamping: amount)) }

    private static let typing = DispatchQueue(label: "Typing", qos: .userInteractive)
    /// Each stroke goes down and up again in one go, so that no key can stay down on the PC whatever happens to the keyboard meanwhile.
    /// What is typed isn't written down anywhere.
    public static func type(_ strokes: [Stroke]) {
        guard !strokes.isEmpty else { return }
        typing.async {
            for stroke in strokes {
                switch stroke {
                case .key(let code, let modifiers):
                    var with: UInt8 = 0
                    for one in modifiers {
                        with |= one.bit
                        LiSendKeyboardEvent(one.code, CChar(KEY_ACTION_DOWN), CChar(bitPattern: with))
                    }
                    LiSendKeyboardEvent(code, CChar(KEY_ACTION_DOWN), CChar(bitPattern: with))
                    // A game that looks at the keys once a frame has to find this one down.
                    usleep(20_000)
                    LiSendKeyboardEvent(code, CChar(KEY_ACTION_UP), CChar(bitPattern: with))
                    for one in modifiers.reversed() {
                        with &= ~one.bit
                        LiSendKeyboardEvent(one.code, CChar(KEY_ACTION_UP), CChar(bitPattern: with))
                    }
                case .text(let words):
                    _ = words.withCString { LiSendUtf8TextEvent($0, UInt32(words.utf8.count)) }
                }
            }
        }
    }
}

/// Held with another key.
public enum Modifier: CaseIterable, Sendable {
    case control, alt, shift
    var code: Int16 { switch self { case .control: 0xA2; case .alt: 0xA4; case .shift: 0xA0 } }
    var bit: UInt8 { switch self { case .control: UInt8(MODIFIER_CTRL); case .alt: UInt8(MODIFIER_ALT); case .shift: UInt8(MODIFIER_SHIFT) } }
}

/// The keys that the system's keyboard doesn't have, and the two that it reports by name.
public enum SpecialKey: Sendable {
    case escape, tab, left, up, down, right, delete, backspace
    var code: Int16 {
        switch self { case .escape: 0x1B; case .tab: 0x09; case .left: 0x25; case .up: 0x26; case .right: 0x27; case .down: 0x28; case .delete: 0x2E; case .backspace: 0x08 }
    }
}

/// What goes to the PC for something typed: a key with what is held, or text for what a US keyboard doesn't have.
public enum Stroke: Equatable, Sendable {
    /// A Windows key code, on a US keyboard's layout. The modifiers in the order in which they go down.
    case key(Int16, [Modifier])
    case text(String)
}

/// Turns typing into strokes. Ctrl, Alt and Shift, once tapped, stay on for the next key.
public struct Typing: Sendable {
    public private(set) var held: Set<Modifier> = []
    public init() {}

    public mutating func toggle(_ one: Modifier) { if held.remove(one) == nil { held.insert(one) } }
    public mutating func clear() { held = [] }

    public mutating func press(_ key: SpecialKey) -> [Stroke] { [.key(key.code, take(shift: false))] }

    /// Games only understand keys, so whatever a US keyboard has goes as one.
    public mutating func type(_ words: String) -> [Stroke] {
        var all: [Stroke] = [], rest = ""
        func flush() {
            if !rest.isEmpty { all.append(.text(rest)); rest = ""; held = [] }
        }
        for letter in words {
            if let key = Self.key(for: letter) { flush(); all.append(.key(key.code, take(shift: key.shift))) } else { rest.append(letter) }
        }
        flush()
        return all
    }

    private mutating func take(shift: Bool) -> [Modifier] {
        let with = Modifier.allCases.filter { held.contains($0) || ($0 == .shift && shift) }
        held = []
        return with
    }

    /// The key of a US keyboard that writes this, and whether Shift goes with it.
    public static func key(for letter: Character) -> (code: Int16, shift: Bool)? {
        guard letter.unicodeScalars.count <= 2, let ascii = letter == "\r\n" ? 10 : letter.asciiValue else { return nil }
        switch ascii {
        case UInt8(ascii: "a")...UInt8(ascii: "z"): return (Int16(ascii) - 32, false)
        case UInt8(ascii: "A")...UInt8(ascii: "Z"): return (Int16(ascii), true)
        case UInt8(ascii: "0")...UInt8(ascii: "9"): return (Int16(ascii), false)
        case 10, 13: return (0x0D, false)
        case 9: return (0x09, false)
        case 32: return (0x20, false)
        default:
            let places: [(plain: Character, shifted: Character, code: Int16)] = [
                (";", ":", 0xBA), ("=", "+", 0xBB), (",", "<", 0xBC), ("-", "_", 0xBD), (".", ">", 0xBE), ("/", "?", 0xBF), ("`", "~", 0xC0),
                ("[", "{", 0xDB), ("\\", "|", 0xDC), ("]", "}", 0xDD), ("'", "\"", 0xDE)]
            if let place = places.first(where: { $0.plain == letter }) { return (place.code, false) }
            if let place = places.first(where: { $0.shifted == letter }) { return (place.code, true) }
            // Above the digits.
            if let digit = Array(")!@#$%^&*(").firstIndex(of: letter) { return (0x30 + Int16(digit), true) }
            return nil
        }
    }
}

/// A touchpad for the PC's pointer, from where the fingers are. One finger moves it, a tap clicks, a tap with two is a right click, two
/// that move scroll, and a finger that rests before it moves holds the button.
public struct Trackpad: Sendable {
    public enum Act: Equatable, Sendable {
        case move(Int, Int)
        /// In the engine's high resolution units, 120 to a notch. Fingers that move down scroll up, as on the device.
        case scroll(Int)
        case click(right: Bool)
        case press, release
    }
    /// How far a finger may wander and still be a tap, in points; how long one rests before it holds; how fast the pointer and the wheel go.
    static let slop = 8.0, hold = 0.45, speed = 1.8, wheel = 3.0

    private var last: [Int: SIMD2<Double>] = [:], first: [Int: SIMD2<Double>] = [:]
    private var since = 0.0, most = 0, moved = false, holding = false
    private var left = SIMD2<Double>(0, 0), turned = 0.0

    public init() {}

    /// Told where every finger is, whenever one comes, moves or goes.
    public mutating func see(_ fingers: [Int: SIMD2<Double>], at time: Double) -> [Act] {
        if last.isEmpty, !fingers.isEmpty { since = time; most = 0; moved = false; holding = false; first = [:]; left = .zero; turned = 0 }
        var acts = rest(at: time)
        most = max(most, fingers.count)
        var by = SIMD2<Double>(0, 0), count = 0
        for (finger, now) in fingers {
            if first[finger] == nil { first[finger] = now }
            if let start = first[finger], hypot(now.x - start.x, now.y - start.y) > Self.slop { moved = true }
            if let before = last[finger] { by += now - before; count += 1 }
        }
        if count > 0, moved {
            by /= Double(count)
            if most == 1 {
                left += by * Self.speed
                let x = left.x.rounded(.towardZero), y = left.y.rounded(.towardZero)
                left -= SIMD2(x, y)
                if x != 0 || y != 0 { acts.append(.move(Int(x), Int(y))) }
            } else if most == 2, count == 2 {
                turned += by.y * Self.wheel
                let whole = turned.rounded(.towardZero)
                turned -= whole
                if whole != 0 { acts.append(.scroll(Int(whole))) }
            }
        }
        if fingers.isEmpty, !last.isEmpty {
            if holding { acts.append(.release) }
            else if !moved, time - since < Self.hold, most <= 2 { acts.append(.click(right: most == 2)) }
            holding = false
        }
        last = fingers
        return acts
    }

    /// Asked when a finger may have rested for long enough.
    public mutating func rest(at time: Double) -> [Act] {
        guard !holding, !moved, most == 1, last.count == 1, time - since >= Self.hold else { return [] }
        holding = true
        return [.press]
    }

    /// The fingers were taken away, or the pad is gone. Nothing stays held.
    public mutating func cancel() -> [Act] {
        defer { last = [:]; holding = false; most = 0 }
        return holding ? [.release] : []
    }
}

/// A DualSense trigger effect, unpacked from the bytes a game writes, into what Apple's controller interface can play.
public enum TriggerEffect: Equatable, Sendable {
    case off
    /// Resistance at each of ten places along the pull, 0 to 1.
    case resist([Float])
    /// Resists between two places, 0 to 1 along the pull, then gives way.
    case snap(from: Float, to: Float, strength: Float)
    /// Shakes at each of ten places, 0 to 1, at a speed in hertz.
    case shake([Float], hertz: Float)

    public init(type: UInt8, _ bytes: [UInt8]) {
        guard bytes.count >= 10 else { self = .off; return }
        let zones = UInt16(bytes[0]) | UInt16(bytes[1]) << 8
        // Three bits of strength for each of ten zones.
        func strengths() -> [Float] {
            let packed = (0..<4).reduce(UInt32(0)) { $0 | UInt32(bytes[2 + $1]) << UInt32(8 * $1) }
            return (0..<10).map { zones >> UInt16($0) & 1 == 1 ? Float(packed >> UInt32($0 * 3) & 7) / 7 * 0.875 + 0.125 : 0 }
        }
        let ends = (0..<10).filter { zones >> UInt16($0) & 1 == 1 }
        switch type {
        case 0x21: self = zones == 0 ? .off : .resist(strengths())
        case 0x25:
            guard let first = ends.first, let last = ends.last, last > first else { self = .off; return }
            self = .snap(from: Float(first) / 9, to: Float(last) / 9, strength: Float(bytes[2] & 7) / 7 * 0.875 + 0.125)
        case 0x22:
            guard let first = ends.first, let last = ends.last, last > first else { self = .off; return }
            self = .snap(from: Float(first) / 9, to: Float(last) / 9, strength: Float(bytes[2] & 7) / 7 * 0.875 + 0.125)
        case 0x26: self = zones == 0 || bytes[8] == 0 ? .off : .shake(strengths(), hertz: Float(bytes[8]))
        case 0x27, 0x23:
            guard let first = ends.first, let last = ends.last else { self = .off; return }
            self = .shake((0..<10).map { $0 >= first && $0 <= last ? 0.6 : 0 }, hertz: Float(max(bytes[3], 10)))
        case 0x01: // one resistance from a place onward
            let start = Int(bytes[0]) * 10 / 256
            self = bytes[1] == 0 ? .off : .resist((0..<10).map { $0 >= start ? Float(bytes[1]) / 255 : 0 })
        case 0x02:
            self = bytes[2] == 0 ? .off : .snap(from: Float(bytes[0]) / 255, to: max(Float(bytes[1]) / 255, Float(bytes[0]) / 255 + 0.1), strength: Float(bytes[2]) / 255)
        case 0x06:
            let start = Int(bytes[2]) * 10 / 256
            self = bytes[0] == 0 || bytes[1] == 0 ? .off : .shake((0..<10).map { $0 >= start ? Float(min(bytes[1], 63)) / 63 : 0 }, hertz: Float(bytes[0]))
        default: self = .off
        }
    }
}
