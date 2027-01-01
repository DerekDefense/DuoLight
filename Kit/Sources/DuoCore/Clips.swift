import CEngine
import Foundation

// Clips for a test of the decoder: a few frames that the PC's encoder made, handed over exactly as a stream would give them.

/// What the PC is asked to encode.
public struct ClipWish: Equatable, Encodable, Sendable {
    let action = "clip"
    public var codec: Codec
    public var width: Int, height: Int, fps: Int
    /// What the encoder is given, for the picture alone. See `picture(megabits:protection:channels:)`.
    public var kilobits: Int
    public var bits: Int, fullColour: Bool, hdr: Bool
    public var frames: Int

    public static let largest = 200_000_000

    public init(codec: Codec, size: Size, fps: Int, kilobits: Int, bits: Int = 8, fullColour: Bool = false, hdr: Bool = false, frames: Int = 32) {
        self.codec = codec; width = size.width; height = size.height; self.fps = fps
        self.kilobits = min(max(kilobits, 500), 2_400_000)
        self.bits = bits; self.fullColour = fullColour; self.hdr = hdr
        // Together at most 200 MB, so fewer frames where each is large.
        self.frames = max(8, min(frames, 64, Self.largest / max(1, self.kilobits * 125 / max(1, fps))))
    }

    /// What a stream of this plan would have the encoder make, at this bitrate.
    public init(_ plan: Plan, megabits: Int? = nil, frames: Int = 32) {
        self.init(codec: plan.codec, size: plan.size, fps: plan.fps, kilobits: Self.picture(megabits: megabits ?? plan.megabits, protection: plan.protection, channels: plan.channels),
                  bits: plan.tenBit ? 10 : 8, fullColour: plan.fullColour, hdr: plan.hdr, frames: frames)
    }

    /// What is left for the picture of a bitrate that counts everything, in kilobits, as DuoShine reckons it.
    public static func picture(megabits: Int, protection: Int, channels: Int) -> Int {
        let configured = megabits * 1000
        var left = protection <= 80 ? configured * (100 - protection) / 100 : configured
        left -= min((configured >= 15000 && channels > 2 ? 256 : 96) * channels, left / 5)
        left -= min(500, left / 10)
        return left
    }
}

public enum Clip {
    /// The frames of the PC's answer: "DUOC", a count, and each frame with its length and whether it is a key frame.
    public static func read(_ data: Data, codec: Codec, fps: Int, hdr: Bool) -> [EncodedFrame]? {
        data.withUnsafeBytes { bytes -> [EncodedFrame]? in
            var at = 8
            func word(_ i: Int) -> Int { Int(UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: i, as: UInt32.self))) }
            guard bytes.count >= 8, bytes.prefix(4).elementsEqual("DUOC".utf8) else { return nil }
            let count = word(4)
            guard count > 0, count <= 64 else { return nil }
            var frames: [EncodedFrame] = []
            for i in 0..<count {
                guard at + 8 <= bytes.count else { return nil }
                let length = word(at), flags = word(at + 4)
                at += 8
                guard length > 0, length <= bytes.count - at else { return nil }
                guard let frame = EncodedFrame(clip: UnsafeRawBufferPointer(rebasing: bytes[at..<at + length]), number: i + 1, isKey: flags & 1 != 0, hdr: hdr, codec: codec, fps: fps) else { return nil }
                frames.append(frame)
                at += length
            }
            return frames
        }
    }
}

extension PCClient {
    /// Has the PC make a clip, which takes it some seconds, up to 40. `stopper` breaks it off.
    /// The frames are ready for a decoder, and the first is a key frame.
    public func clip(_ wish: ClipWish, stopper: Stopper? = nil) throws(PCError) -> [EncodedFrame] {
        guard pc.paired else { throw .notPaired }
        let answer = try send("/duoshine/trial", pinned: pc.id, post: try? JSONEncoder().encode(wish), timeout: 40000, stopper: stopper, largest: ClipWish.largest + (10 << 20))
        if answer.status == 404 { throw .refused(Self.tooOld) }
        if answer.status == 401 { throw .notPaired }
        guard answer.status == 200 else { throw .refused("DuoShine answered \(answer.status).") }
        if let frames = Clip.read(answer.body, codec: wish.codec, fps: wish.fps, hdr: wish.hdr) { return frames }
        if let why = (try? JSONSerialization.jsonObject(with: answer.body) as? [String: Any])?["refused"] as? String { throw .refused(why) }
        throw .confused("DuoShine's clip")
    }
}
