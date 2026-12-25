import Foundation

/// What the video itself says it is, read from its own headers rather than from what was agreed.
public struct PictureFacts: Equatable, Sendable {
    public var width = 0, height = 0, bits = 8
    public var fullColour = false
    /// The transfer function's number: 16 is HDR10's PQ.
    public var transfer: Int?
    public var hdr: Bool { transfer == 16 || transfer == 18 }

    public init(width: Int = 0, height: Int = 0, bits: Int = 8, fullColour: Bool = false, transfer: Int? = nil) {
        self.width = width; self.height = height; self.bits = bits; self.fullColour = fullColour; self.transfer = transfer
    }

    /// From an HEVC sequence parameter set, without its start code.
    public init?(hevc sps: [UInt8]) {
        var bits = Bits(sps, removingEscapes: true)
        bits.skip(16 + 4)
        let layers = bits.read(3)
        bits.skip(1 + 88 + 8)
        if layers > 0 {
            var present: [(Bool, Bool)] = []
            for _ in 0..<layers { present.append((bits.flag(), bits.flag())) }
            for _ in layers..<8 { bits.skip(2) }
            for one in present { bits.skip((one.0 ? 88 : 0) + (one.1 ? 8 : 0)) }
        }
        _ = bits.golomb()
        let chroma = bits.golomb()
        if chroma == 3 { bits.skip(1) }
        width = bits.golomb()
        height = bits.golomb()
        if bits.flag() {
            let unit = (chroma == 1 || chroma == 2 ? 2 : 1, chroma == 1 ? 2 : 1)
            width -= unit.0 * (bits.golomb() + bits.golomb())
            height -= unit.1 * (bits.golomb() + bits.golomb())
        }
        self.bits = bits.golomb() + 8
        fullColour = chroma == 3
        guard !bits.failed, width > 0, height > 0, width <= 16384, height <= 16384, self.bits <= 16 else { return nil }
    }

    /// From an H.264 sequence parameter set, without its start code.
    public init?(h264 sps: [UInt8]) {
        var bits = Bits(sps, removingEscapes: true)
        bits.skip(8)
        let profile = bits.read(8)
        bits.skip(16)
        _ = bits.golomb()
        var chroma = 1
        if [100, 110, 122, 244, 44].contains(profile) {
            chroma = bits.golomb()
            if chroma == 3 { bits.skip(1) }
            self.bits = bits.golomb() + 8
            _ = bits.golomb(); bits.skip(1)
            if bits.flag() { return nil }      // its own scaling lists, which no PC here sends
        }
        _ = bits.golomb()
        switch bits.golomb() {
        case 0: _ = bits.golomb()
        case 1: bits.skip(1); for _ in 0..<2 { _ = bits.golomb() }; for _ in 0..<min(bits.golomb(), 255) { _ = bits.golomb() }
        default: break
        }
        _ = bits.golomb(); bits.skip(1)
        width = (bits.golomb() + 1) * 16
        height = (bits.golomb() + 1) * 16
        if !bits.flag() { height *= 2; bits.skip(1) }
        bits.skip(1)
        if bits.flag() {
            width -= (chroma == 3 ? 1 : 2) * (bits.golomb() + bits.golomb())
            height -= (chroma == 1 ? 2 : 1) * (bits.golomb() + bits.golomb())
        }
        fullColour = chroma == 3
        guard !bits.failed, width > 0, height > 0, width <= 16384, height <= 16384, self.bits <= 16 else { return nil }
    }

    /// The bytes DuoShine puts before each PyroWave frame, which PyroWave itself doesn't see.
    public static let pyrowaveHeader = 8

    /// Width, height and whether it is HDR from those bytes. Depth and colour were agreed when the stream began.
    public init?(pyrowave data: UnsafeRawBufferPointer, like agreed: PictureFacts?) {
        guard data.count > Self.pyrowaveHeader else { return nil }
        let word = { Int(UInt16(littleEndian: data.loadUnaligned(fromByteOffset: $0 * 2, as: UInt16.self))) }
        guard word(0) > 0, word(1) > 0, word(0) <= 16384, word(1) <= 16384 else { return nil }
        self.init(width: word(0), height: word(1), bits: agreed?.bits ?? 8, fullColour: agreed?.fullColour ?? false, transfer: word(2) == 1 ? 16 : nil)
    }

    /// From an AV1 frame that starts with a sequence header. Also gives the header, which Apple's decoder wants on its own.
    public static func av1(_ data: UnsafeRawBufferPointer) -> (facts: PictureFacts, header: [UInt8], profile: Int, level: Int, tier: Int)? {
        var at = 0
        while at < min(data.count, 4096) {
            let head = data[at], start = at
            let kind = Int(head >> 3) & 15
            at += head & 4 != 0 ? 2 : 1
            var size = 0
            if head & 2 != 0 {
                var shift = 0
                while at < data.count, shift < 56 {
                    let byte = data[at]; at += 1
                    size |= Int(byte & 0x7f) << shift; shift += 7
                    if byte & 0x80 == 0 { break }
                }
            } else { size = data.count - at }
            guard size >= 0, at + size <= data.count else { return nil }
            if kind == 1, let read = sequence([UInt8](data[at..<at + size])) {
                return (read.0, [UInt8](data[start..<at + size]), read.1, read.2, read.3)
            }
            at += size
        }
        return nil
    }

    private static func sequence(_ bytes: [UInt8]) -> (PictureFacts, Int, Int, Int)? {
        var b = Bits(bytes, removingEscapes: false), facts = PictureFacts()
        let profile = b.read(3)
        b.skip(1)
        var level = 0, tier = 0
        if b.flag() { level = b.read(5) } else {
            var delayBits = 0, model = false
            if b.flag() {
                b.skip(64)
                if b.flag() { _ = b.unsignedVariable() }
                model = b.flag()
                if model { delayBits = b.read(5) + 1; b.skip(32 + 5 + 5) }
            }
            let display = b.flag(), points = b.read(5) + 1
            for i in 0..<points {
                b.skip(12)
                let l = b.read(5), t = l > 7 ? b.read(1) : 0
                if i == 0 { level = l; tier = t }
                if model, b.flag() { b.skip(delayBits * 2 + 1) }
                if display, b.flag() { b.skip(4) }
            }
        }
        let wideBits = b.read(4) + 1, highBits = b.read(4) + 1
        facts.width = b.read(wideBits) + 1
        facts.height = b.read(highBits) + 1
        // Sunshine never sends reduced still pictures, so the full form follows.
        if b.flag() { b.skip(4 + 3) }          // frame ids
        b.skip(3)                              // superblock size, filter intra, intra edge filter
        b.skip(4)                              // interintra, masked, warped, dual filter
        let ordered = b.flag()                 // order hint, with jnt comp and ref frame mvs
        if ordered { b.skip(2) }
        let screenContent = b.flag() ? 2 : b.read(1)
        if screenContent > 0, !b.flag() { b.skip(1) }
        if ordered { b.skip(3) }
        b.skip(3)                              // superres, cdef, restoration
        let high = b.flag()
        facts.bits = profile == 2 && high ? (b.flag() ? 12 : 10) : (high ? 10 : 8)
        let grey = profile == 1 ? false : b.flag()
        var primaries = 2, matrix = 2
        if b.flag() { primaries = b.read(8); facts.transfer = b.read(8); matrix = b.read(8) }
        if grey { return b.failed ? nil : (facts, profile, level, tier) }
        if primaries == 1 && facts.transfer == 13 && matrix == 0 { facts.fullColour = true }
        else { facts.fullColour = profile == 1 }
        return b.failed ? nil : (facts, profile, level, tier)
    }
}

struct Bits {
    private var bytes: [UInt8]
    private var at = 0
    private(set) var failed = false

    init(_ bytes: [UInt8], removingEscapes: Bool) {
        guard removingEscapes else { self.bytes = bytes; return }
        var clean: [UInt8] = [], zeros = 0
        for byte in bytes {
            if zeros >= 2 && byte == 3 { zeros = 0; continue }
            zeros = byte == 0 ? zeros + 1 : 0
            clean.append(byte)
        }
        self.bytes = clean
    }

    mutating func read(_ count: Int) -> Int {
        guard at + count <= bytes.count * 8 else { failed = true; at = bytes.count * 8; return 0 }
        var value = 0
        for _ in 0..<count { value = value << 1 | Int(bytes[at / 8] >> (7 - at % 8) & 1); at += 1 }
        return value
    }
    mutating func flag() -> Bool { read(1) == 1 }
    mutating func skip(_ count: Int) { at += count; if at > bytes.count * 8 { failed = true; at = bytes.count * 8 } }
    mutating func golomb() -> Int {
        var zeros = 0
        while !failed, zeros < 32, read(1) == 0 { zeros += 1 }
        return zeros == 0 ? 0 : (1 << zeros) - 1 + read(min(zeros, 32))
    }
    mutating func unsignedVariable() -> Int { golomb() }
}
