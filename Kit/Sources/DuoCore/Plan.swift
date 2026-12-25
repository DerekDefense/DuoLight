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
    /// The screen's real pixels, wide side first.
    public var pixels = Size(1920, 1080)
    public init() {}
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
    /// Settings that couldn't be honoured, in words, by knob.
    public var notes: [Knob: String] = [:]

    public init() {}

    public init(_ setup: Setup, ability: Ability, pc: PCInfo) {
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
        // It hands 800 Mbps to the network at most, and the repair data is part of that.
        let most = Int(780 / (1 + Double(protection) / 100)) / 10 * 10
        if pc.duoShine == nil, megabits > most { megabits = most; notes[.megabits] = "Ordinary Sunshine sends about \(most) Mbps at most. DuoShine sends more, if the PC's network cable does." }

        hdr = setup.flag(.hdr)
        tenBit = hdr || setup.flag(.tenBit)
        let ten = switch codec { case .hevc: has(SCM_HEVC_MAIN10); case .av1: has(SCM_AV1_MAIN10); case .pyrowave: has(SCM_PYROWAVE_HDR10); case .h264: false }
        if hdr && !ability.hdr { hdr = false; notes[.hdr] = "This screen can't show HDR." }
        if tenBit && !ten {
            tenBit = false
            let why = codec == .h264 ? "H.264 can't carry it." : "This PC can't make 10-bit \(codec.name)."
            if hdr { hdr = false; notes[.hdr] = why }
            if setup.flag(.tenBit) { notes[.tenBit] = why }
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

    static func size(_ setup: Setup, _ ability: Ability) -> Size {
        let screen = ability.pixels, part = setup.number(.sharpness) / 100
        var width = Double(max(screen.width, screen.height)), height = Double(min(screen.width, screen.height))
        switch setup.choice(.fit) {
        case "wide": if width / height < 16 / 9 { height = width * 9 / 16 } else { width = height * 16 / 9 }
        case "fill": if width / height < 16 / 9 { width = height * 16 / 9 } else { height = width * 9 / 16 }
        default: break
        }
        // Encoders want even sizes.
        func even(_ x: Double) -> Int { max(2, Int((x * part / 2).rounded()) * 2) }
        var size = Size(even(width), even(height))
        let largest = 8192.0
        if Double(size.width) > largest { size = Size(8192, even(largest / width * height / part)) }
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

    /// Which changes the running stream can take from DuoShine without starting over.
    public func canBecome(_ other: Plan) -> Bool {
        var same = other
        same.size = size; same.fps = fps; same.megabits = megabits; same.protection = protection; same.notes = notes
        return same == self
    }
}
