import CEngine
import Foundation

public struct Size: Equatable, Hashable, Codable, Sendable {
    public var width: Int, height: Int
    public init(_ width: Int, _ height: Int) { self.width = width; self.height = height }
    public var text: String { "\(width) × \(height)" }
}

public enum Codec: String, Codable, Sendable, CaseIterable {
    case h264, hevc, av1, pyrowave
    public var name: String {
        switch self { case .h264: "H.264"; case .hevc: "HEVC"; case .av1: "AV1"; case .pyrowave: "PyroWave" }
    }
}

/// What this device can decode and show. Found out by asking the hardware, never assumed.
public struct Ability: Equatable, Sendable {
    public var av1 = false, hevcFullColour = false, av1FullColour = false, pyrowave = false
    public var hdr = false, hertz = 120
    /// How bright its highlights can get, in nits. See `peak(headroom:)`.
    public var peak = 1000
    /// The screen's real pixels, wide side first.
    public var pixels = Size(1920, 1080)
    /// The most that is asked for when nobody has chosen a size. A display can have more than is worth sending.
    public var largest: Size?
    public init() {}

    /// iOS doesn't say how many nits a screen reaches, only how many times brighter than ordinary white it can get: up to 16 on an
    /// iPad Pro with XDR and up to 8 on recent iPhones, and both reach 1,600 nits. White in an HDR picture is 203 nits (ITU-R BT.2408),
    /// so that times the headroom comes close: 8 gives 1,600, and 5 gives 1,000, a common HDR display. The iPad's 16 holds only while
    /// its brightness is turned down, so 1,600 is the most. The least is what the weakest screens reach that are sold as HDR.
    public static func peak(headroom: Double) -> Int {
        guard headroom.isFinite else { return 1000 }
        return min(max(Int((headroom * 203 / 100).rounded()) * 100, 400), 1600)
    }
}

/// What of a screen counts beside its size. A display can say it only a moment after the size.
public struct ScreenTraits: Equatable, Sendable {
    public let hertz: Int
    /// Nil without HDR.
    public let peak: Int?
    public init(hertz: Int, headroom: Double) { self.hertz = hertz; peak = headroom > 1.1 ? Ability.peak(headroom: headroom) : nil }
}

/// The pixels of a device's own screens. The one place that knows the iPhone Duo.
public enum Panel {
    static let duoOuter = Size(2034, 1398), duoInner = Size(2670, 1878)

    /// A screen's own pixels from what the system gives as its `nativeBounds`, the same way round. For the Duo's inner screen that
    /// is 2853 x 2007, which the system draws and then shrinks onto the panel.
    public static func own(_ native: Size) -> Size {
        switch native {
        case Size(2853, 2007): duoInner
        case Size(2007, 2853): Size(duoInner.height, duoInner.width)
        default: native
        }
    }
    /// How many pixels a point has: the long side of the one by the long side of the other, whichever way round either is.
    public static func perPoint(_ pixels: Size, width: Double, height: Double) -> Double {
        Double(max(pixels.width, pixels.height)) / max(width, height)
    }
    /// What a surface on a screen is drawn with, so that a pixel of it is a pixel of the screen. `reported` is the system's figure,
    /// which stays for every screen but the Duo's: for its inner one that can come to 2007 / 951, a short side by a long one.
    public static func scale(native: Size, width: Double, height: Double, reported: Double) -> Double {
        let pixels = own(native), wide = Size(max(pixels.width, pixels.height), min(pixels.width, pixels.height))
        guard wide == duoInner || wide == duoOuter, max(width, height) > 0 else { return reported }
        return perPoint(pixels, width: width, height: height)
    }
}

/// The two screens of a device that folds, which are one to the PC: folding must change nothing that is sent. Whichever is in use, the
/// picture asked for is the inner screen's, with the best that either can show, and the device fits it into the screen it is on.
public struct FoldingScreens: Codable, Equatable, Sendable {
    private var pixels = Size(0, 0), hertz = 0, hdr = false, peak = 0

    public init() {}

    public var isKnown: Bool { pixels.width > 0 }

    /// One of the two, with its own pixels, wide side first.
    public mutating func saw(_ screen: Ability) {
        let size = Panel.own(screen.pixels)
        // A Duo may be folded before its inner screen was ever seen, so either of its screens says what that one has.
        if size == Panel.duoOuter || size == Panel.duoInner { pixels = Panel.duoInner }
        // Any other device: the largest that was seen. A Duo's stays, whatever is said in the middle of a fold.
        else if pixels != Panel.duoInner, size.width * size.height > pixels.width * pixels.height { pixels = size }
        hertz = max(hertz, screen.hertz); hdr = hdr || screen.hdr; peak = max(peak, screen.peak)
    }

    /// What to plan with on a screen of this device. `screen` is what was last known of it, and counts if nothing was seen yet.
    public func ability(_ screen: Ability) -> Ability {
        guard isKnown else { return screen }
        var ability = screen
        ability.pixels = pixels; ability.hertz = hertz; ability.hdr = hdr; ability.peak = peak
        ability.largest = nil
        return ability
    }
}

/// Exactly what will be asked of the PC, and what had to give way.
public struct Plan: Equatable, Sendable {
    public var size = Size(1920, 1080)
    public var fps = 60, megabits = 100
    public var codec = Codec.hevc
    public var fullColour = false, tenBit = false, hdr = false
    public var channels = 2
    public var encryptPicture = true, soundOnPC = false
    public var protection = 20
    /// Whether the game should get a screen made for this device, and not the TV's.
    public var ownScreen = true
    /// Whether this device reaches the PC by radio. DuoShine sends the more gently then.
    public var wireless = true
    /// The brightest that the picture may get, in nits. Only with HDR.
    public var peak: Int?
    /// Settings that couldn't be honoured, in words, by knob.
    public var notes: [Knob: String] = [:]

    public init() {}

    public init(_ setup: Setup, ability: Ability, pc: PCInfo, way: Way = .wireless) {
        wireless = way == .wireless
        size = Self.size(setup, ability)
        fps = min(Int(setup.number(.speed)), ability.hertz)
        if Int(setup.number(.speed)) > ability.hertz { notes[.speed] = "This screen shows \(ability.hertz) at most." }
        megabits = Int(setup.number(.megabits))
        encryptPicture = setup.flag(.encryptPicture)
        soundOnPC = setup.flag(.soundOnPC)
        protection = Int(setup.number(.protection))
        channels = switch setup.choice(.speakers) { case "7.1": 8; case "5.1": 6; default: 2 }
        if pc.duoShine == nil { notes[.protection] = "Only DuoShine lets this be changed from here." }

        func has(_ bits: Int32) -> Bool { pc.codecs & bits != 0 }
        codec = Codec(rawValue: setup.choice(.codec)) ?? .hevc
        if codec == .pyrowave && !(ability.pyrowave && has(SCM_PYROWAVE)) {
            notes[.codec] = !ability.pyrowave ? "This device can't decode PyroWave. Using HEVC."
                : pc.duoShine == nil ? "PyroWave needs DuoShine on the PC. Using HEVC." : "This PC's graphics can't make PyroWave. Using HEVC."
            codec = .hevc
        }
        if codec == .av1 && !(ability.av1 && has(SCM_AV1_MAIN8)) {
            notes[.codec] = ability.av1 ? "This PC can't make AV1. Using HEVC." : "This device can't decode AV1. Using HEVC."
            codec = .hevc
        }
        if codec == .hevc && !has(SCM_HEVC) {
            if ability.av1 && has(SCM_AV1_MAIN8) { codec = .av1; notes[.codec] = "This PC can't make HEVC. Using AV1." }
            else { codec = .h264; notes[.codec] = "This PC can only make H.264." }
        }

        if codec != .pyrowave, let ordinary = setup.ordinaryMegabits { megabits = Int(ordinary) }
        // It hands 800 Mbps to the network at most. Repair data is already part of what is asked for.
        let most = 780
        if pc.duoShine == nil, megabits > most { megabits = most; notes[.megabits] = "Ordinary Sunshine sends about \(most) Mbps at most. DuoShine sends more, if the PC's network cable does." }

        hdr = setup.flag(.hdr)
        tenBit = hdr || setup.flag(.tenBit)
        let ten = switch codec { case .hevc: has(SCM_HEVC_MAIN10); case .av1: has(SCM_AV1_MAIN10); case .pyrowave: has(SCM_PYROWAVE_HDR10); case .h264: false }
        if hdr && !ability.hdr && !setup.flag(.forceHDR) { hdr = false; notes[.hdr] = "This screen can't show HDR." }
        if tenBit && !ten {
            tenBit = false
            let why = codec == .h264 ? "H.264 can't carry it." : "This PC can't make 10-bit \(codec.name)."
            if hdr { hdr = false; notes[.hdr] = why }
            if setup.flag(.tenBit) { notes[.tenBit] = why }
        }

        ownScreen = setup.choice(.ownScreen) != "tv"
        if ownScreen {
            // Where it isn't possible at all, the setting's own words say what it needs.
            switch pc.ownScreen {
            case .off: notes[.ownScreen] = "Not allowed on the PC yet. In DuoShine's panel, switch on “Let DuoLight change the screen”. Gaming Mode then restarts once."
            case .restart: notes[.ownScreen] = "Allowed on the PC, but Gaming Mode has to restart once before it works."
            case .ready, nil: break
            }
        }
        let wished = Int(setup.number(.peak))
        // A screen that says it has no HDR says nothing about how bright it gets.
        if hdr { peak = wished > 0 ? wished : ability.hdr ? ability.peak : 1000 }
        if wished > 0 {
            if !hdr { notes[.peak] = "Only counts with HDR." }
            else if pc.ownScreen == nil { notes[.peak] = "Only this device follows it. With the newest DuoShine on SteamOS, games do as well." }
        }

        if setup.flag(.fullColour) {
            let (here, there): (Bool, Bool) = switch codec {
            case .h264: (false, has(SCM_H264_HIGH8_444))
            case .hevc: (ability.hevcFullColour, has(tenBit ? SCM_HEVC_REXT10_444 : SCM_HEVC_REXT8_444))
            case .av1: (ability.av1FullColour, has(tenBit ? SCM_AV1_HIGH10_444 : SCM_AV1_HIGH8_444))
            case .pyrowave: (true, has(tenBit ? SCM_PYROWAVE_HDR10_444 : SCM_PYROWAVE_444))
            }
            fullColour = here && there
            if !fullColour {
                notes[.fullColour] = !there ? "This PC's graphics can't make 4:4:4 \(codec.name)." + (has(SCM_PYROWAVE_444) && ability.pyrowave ? " PyroWave can." : "")
                    : "This device can't decode 4:4:4 \(codec.name)."
            }
        }
    }

    /// The short side is what was chosen, and the long side follows the shape.
    public static func size(_ setup: Setup, _ ability: Ability) -> Size {
        let screen = ability.pixels
        var width = Double(max(screen.width, screen.height)), height = Double(min(screen.width, screen.height))
        switch setup.choice(.fit) {
        case "wide": if width / height < 16 / 9 { height = width * 9 / 16 } else { width = height * 16 / 9 }
        case "fill": if width / height < 16 / 9 { width = height * 16 / 9 } else { height = width * 9 / 16 }
        default: break
        }
        var scale = 1.0
        if let wanted = setup.pictureHeight { scale = Double(wanted) / height }
        else if let most = ability.largest { scale = min(1, (Double(most.width * most.height) / (width * height)).squareRoot()) }
        // Encoders want even sizes.
        func even(_ x: Double) -> Int { max(2, Int((x / 2).rounded()) * 2) }
        var size = Size(even(width * scale), even(height * scale))
        let widest = 8192.0
        if Double(size.width) > widest { size = Size(8192, even(widest / width * height)) }
        return size
    }

    var formats: Int32 {
        switch codec {
        case .h264: return VIDEO_FORMAT_H264
        case .hevc: return fullColour ? (tenBit ? VIDEO_FORMAT_H265_REXT10_444 : VIDEO_FORMAT_H265_REXT8_444) : (tenBit ? VIDEO_FORMAT_H265_MAIN10 : VIDEO_FORMAT_H265)
        case .av1: return fullColour ? (tenBit ? VIDEO_FORMAT_AV1_HIGH10_444 : VIDEO_FORMAT_AV1_HIGH8_444) : (tenBit ? VIDEO_FORMAT_AV1_MAIN10 : VIDEO_FORMAT_AV1_MAIN8)
        case .pyrowave: return fullColour ? (tenBit ? VIDEO_FORMAT_PYROWAVE_HDR10_444 : VIDEO_FORMAT_PYROWAVE_444) : (tenBit ? VIDEO_FORMAT_PYROWAVE_HDR10 : VIDEO_FORMAT_PYROWAVE)
        }
    }

    public static func describe(format: Int32) -> (codec: Codec, tenBit: Bool, fullColour: Bool) {
        let codec: Codec = format & VIDEO_FORMAT_MASK_H265 != 0 ? .hevc : format & VIDEO_FORMAT_MASK_AV1 != 0 ? .av1 : format & VIDEO_FORMAT_MASK_PYROWAVE != 0 ? .pyrowave : .h264
        let ten = format & (VIDEO_FORMAT_MASK_10BIT | VIDEO_FORMAT_PYROWAVE_HDR10 | VIDEO_FORMAT_PYROWAVE_HDR10_444) != 0
        let full = format & (VIDEO_FORMAT_MASK_YUV444 | VIDEO_FORMAT_PYROWAVE_444 | VIDEO_FORMAT_PYROWAVE_HDR10_444) != 0
        return (codec, ten, full)
    }

    /// Which changes the running stream can take from DuoShine without starting over. Since 1.2.2 it can also change the codec.
    public func canBecome(_ other: Plan, codec changesCodec: Bool = false) -> Bool {
        var same = other
        if changesCodec { same.codec = codec; same.hdr = hdr; same.tenBit = tenBit; same.fullColour = fullColour }
        same.size = size; same.fps = fps; same.megabits = megabits; same.protection = protection; same.notes = notes
        same.ownScreen = ownScreen; same.peak = peak; same.wireless = wireless
        return same == self
    }

    /// Whether another plan means nothing new to this PC. What it doesn't understand is no reason to disturb the game.
    public func isSame(as other: Plan, for pc: PCInfo) -> Bool {
        var same = other
        same.notes = notes
        if pc.duoShine == nil { same.protection = protection; same.wireless = wireless }
        if pc.ownScreen == nil { same.ownScreen = ownScreen; same.peak = peak }
        return same == self
    }
}
