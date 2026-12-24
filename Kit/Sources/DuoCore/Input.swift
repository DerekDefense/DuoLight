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
    /// The PC's pointer, for the lower half of a folded screen.
    public static func moveMouse(_ dx: Int, _ dy: Int) { LiSendMouseMoveEvent(Int16(clamping: dx), Int16(clamping: dy)) }
    public static func click(_ down: Bool, right: Bool = false) { LiSendMouseButtonEvent(CChar(down ? BUTTON_ACTION_PRESS : BUTTON_ACTION_RELEASE), right ? BUTTON_RIGHT : BUTTON_LEFT) }
    public static func scroll(_ amount: Int) { LiSendHighResScrollEvent(Int16(clamping: amount)) }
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
