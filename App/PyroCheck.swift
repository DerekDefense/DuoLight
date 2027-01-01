import DuoCore
import Foundation
import Metal
import PyroWave

/// Decodes the same frames with PyroWave's decoder as published and with compressed memory, and compares every pixel. A wrong picture is
/// worse than a slow one, so the device only changes to the other way if every picture is the same, and if it's really faster there.
enum PyroCheck {
    private enum Harm: String { case nothing = "whole", missing = "with pieces missing", damaged = "damaged" }

    /// The times are those with compressed memory, in milliseconds on the graphics chip.
    static func run() -> Probe.Timing {
        // A Mac's simulator doesn't say what its chip can do, so there it is simply tried.
        if Staging.isOn { setenv("PYROWAVE_ANY_GPU", "1", 1) }
        defer { if Staging.isOn { unsetenv("PYROWAVE_ANY_GPU") } }
        let name = "PyroWave with compressed memory"
        guard let ours = Side(compressed: true), let theirs = Side(compressed: false) else {
            return Probe.Timing(name: name, typical: 0, slow: 0, note: "It can't run here.")
        }
        // The decoder works on fields of 32 pixels and more, so sizes that don't fill the last ones belong to it. 4:2:0 needs even ones.
        // The last one also gives the times.
        let sizes: [(Size, Bool)] = [(Size(333, 217), true), (Size(334, 218), false), (Size(1921, 1079), true), (Size(1206, 874), false), (Size(2622, 1206), true)]
        // Pieces with wrong bytes in them don't come out of a stream, which checks them. So a device in use isn't given any.
        let harms: [Harm] = Staging.isOn ? [.nothing, .missing, .damaged] : [.nothing, .missing]
        var same = 0, unclear = 0, all = 0, wrong: [String] = [], mine: [Double] = [], original: [Double] = []
        var dice = Dice(state: 20_261_227)
        for (index, (size, fullColour)) in sizes.enumerated() {
            let pixels = size.width * size.height
            guard let whole = PyroSample.encode(size: size, fullColour: fullColour, bytes: max(pixels / 5, 20_000), piece: 1_400) else { all += 1; wrong.append("no frame of \(size.text)"); continue }
            for harm in harms {
                var pieces = whole
                switch harm {
                case .nothing: break
                case .missing: pieces = whole.filter { _ in dice.below(8) > 0 }
                case .damaged:
                    for i in pieces.indices where dice.below(20) == 0 {
                        let place = dice.below(pieces[i].count), bit = UInt8(1) << dice.below(8)
                        pieces[i][place] ^= bit
                    }
                }
                for bits in [8, 10] {
                    all += 1
                    let title = "\(size.text) \(fullColour ? "4:4:4" : "4:2:0") \(bits)-bit \(harm.rawValue)"
                    // Twice as published: only a frame that always decodes the same can be compared at all.
                    guard let first = theirs.decode(pieces, size, fullColour, bits), let again = theirs.decode(pieces, size, fullColour, bits), first.differs(from: again) == nil else {
                        if harm == .damaged { unclear += 1 } else { wrong.append("\(title): the original doesn't decode it twice the same") }
                        continue
                    }
                    guard let new = ours.decode(pieces, size, fullColour, bits) else { wrong.append("\(title): not decoded"); continue }
                    if let odd = first.differs(from: new) { wrong.append("\(title): \(odd)") } else if first.isFlat { wrong.append("\(title): no picture at all") } else { same += 1 }
                }
            }
            // By turns, so that both have the same clock and the same warmth. The first ones make their textures.
            if index == sizes.count - 1, let a = theirs.open(size, fullColour), let b = ours.open(size, fullColour) {
                defer { pyrowave_decoder_destroy(a); pyrowave_decoder_destroy(b) }
                for i in 0..<60 {
                    // Whoever comes second finds the chip already awake, so they take turns at that as well.
                    let early = i % 2 == 0 ? theirs.decode(whole, size, fullColour, 10, with: a) : nil
                    guard let two = ours.decode(whole, size, fullColour, 10, with: b), let one = early ?? theirs.decode(whole, size, fullColour, 10, with: a) else { break }
                    if i >= 4 { original.append(one.milliseconds); mine.append(two.milliseconds) }
                }
            }
        }
        for one in wrong.prefix(12) { Log.shared.add("PyroWave check: \(one)"); if Staging.isOn { print("CHECK wrong \(one)") } }
        mine.sort(); original.sort()
        func middle(_ t: [Double]) -> Double { t.isEmpty ? 0 : t[t.count / 2] }
        var words = wrong.isEmpty ? "The same picture in all \(same) tests." : "The picture was the same in only \(same) of \(all) tests."
        if unclear > 0 { words += " \(unclear) damaged frames can't be compared, because the original doesn't decode them twice the same." }
        // Less than three in a hundred can be chance.
        let isBetter = wrong.isEmpty && !mine.isEmpty && middle(mine) < middle(original) * 0.97
        if !Staging.isOn { PyroDecoder.compressed = isBetter }
        words += isBetter ? " That's faster, so DuoLight uses it on this device." : " So DuoLight stays with the usual way on this device."
        return Probe.Timing(name: name, typical: middle(mine), slow: mine.last ?? 0, note: String(format: "The usual way needs %.2f ms, %.2f at worst. ", middle(original), original.last ?? 0) + words)
    }

    /// The same throws every time, so that a fault can be found again.
    private struct Dice {
        var state: UInt32
        mutating func below(_ n: Int) -> Int {
            state = state &* 1664525 &+ 1013904223
            return Int(state >> 8) % n
        }
    }

    private struct Result {
        /// What the decoder said to each piece.
        var answers: [Int32]
        var planes: [(buffer: MTLBuffer, width: Int, height: Int, row: Int)]
        var deep: Bool
        var milliseconds: Double

        private func value(_ plane: Int, _ x: Int, _ y: Int) -> Int {
            let at = planes[plane].buffer.contents() + y * planes[plane].row
            return deep ? Int(at.load(fromByteOffset: x * 2, as: UInt16.self)) : Int(at.load(fromByteOffset: x, as: UInt8.self))
        }

        func differs(from other: Result) -> String? {
            if answers != other.answers { return "other answers to the pieces" }
            var count = 0, most = 0, place = ""
            for (i, plane) in planes.enumerated() {
                let bytes = plane.width * (deep ? 2 : 1)
                for y in 0..<plane.height where memcmp(plane.buffer.contents() + y * plane.row, other.planes[i].buffer.contents() + y * plane.row, bytes) != 0 {
                    for x in 0..<plane.width {
                        let by = abs(value(i, x, y) - other.value(i, x, y))
                        if by > 0 { count += 1; if by > most { most = by; place = "plane \(i), \(x), \(y)" } }
                    }
                }
            }
            return count == 0 ? nil : "\(count) values differ, by up to \(most) at \(place)"
        }

        /// The test picture has shapes. If every value is the same, nothing was decoded, and equal means nothing.
        var isFlat: Bool {
            let plane = planes[0], first = value(0, 0, 0)
            for y in stride(from: 0, to: plane.height, by: 7) { for x in stride(from: 0, to: plane.width, by: 7) where value(0, x, y) != first { return false } }
            return true
        }
    }

    /// One way of decoding.
    private final class Side {
        private let device: pyrowave_device, commands: MTLCommandQueue

        init?(compressed: Bool) {
            var info = pyrowave_device_create_info(mtl_device: Unmanaged.passUnretained(GPU.device).toOpaque(), message_callback: { _, text in
                if let text { Log.shared.add("PyroWave check: " + String(cString: text)); if Staging.isOn { print("CHECK PyroWave says: " + String(cString: text)) } }
            }, message_userdata: nil)
            var made: pyrowave_device?
            guard let commands = GPU.device.makeCommandQueue(), pyrowave_device_create(&info, &made) == PYROWAVE_SUCCESS, let made else { return nil }
            pyrowave_device_set_compressed_wavelets(made, compressed)
            device = made; self.commands = commands
        }
        deinit { pyrowave_device_destroy(device) }

        func open(_ size: Size, _ fullColour: Bool) -> pyrowave_decoder? {
            var info = pyrowave_decoder_create_info(device: device, width: Int32(size.width), height: Int32(size.height), chroma: fullColour ? PYROWAVE_CHROMA_SUBSAMPLING_444 : PYROWAVE_CHROMA_SUBSAMPLING_420)
            var decoder: pyrowave_decoder?
            return pyrowave_decoder_create(&info, &decoder) == PYROWAVE_SUCCESS ? decoder : nil
        }

        /// Without `with`, it gets a decoder of its own, so that nothing is left over from the frame before, and the pixels are read. With one, only the time counts.
        func decode(_ pieces: [Data], _ size: Size, _ fullColour: Bool, _ bits: Int, with kept: pyrowave_decoder? = nil) -> Result? {
            guard let decoder = kept ?? open(size, fullColour) else { return nil }
            defer { if kept == nil { pyrowave_decoder_destroy(decoder) } }
            if kept != nil { pyrowave_decoder_clear(decoder) }
            let answers = pieces.map { piece in piece.withUnsafeBytes { pyrowave_decoder_push_packet(decoder, $0.baseAddress, $0.count).rawValue } }

            let half = fullColour ? 1 : 2, deep = bits > 8, step = deep ? 2 : 1
            var textures: [MTLTexture] = []
            for (width, height) in [(size.width, size.height), (size.width / half, size.height / half), (size.width / half, size.height / half)] {
                let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: deep ? .r16Unorm : .r8Unorm, width: width, height: height, mipmapped: false)
                d.usage = [.shaderRead, .shaderWrite]; d.storageMode = .private
                guard let texture = GPU.device.makeTexture(descriptor: d) else { return nil }
                textures.append(texture)
            }
            guard let work = commands.makeCommandBuffer() else { return nil }
            var out = pyrowave_gpu_buffers()
            out.planes = (Unmanaged.passUnretained(textures[0]).toOpaque(), Unmanaged.passUnretained(textures[1]).toOpaque(), Unmanaged.passUnretained(textures[2]).toOpaque())
            guard pyrowave_decoder_decode_gpu_buffer(decoder, Unmanaged.passUnretained(work).toOpaque(), &out) == PYROWAVE_SUCCESS else { return nil }
            work.commit(); work.waitUntilCompleted()
            guard work.status == .completed else { return nil }
            var result = Result(answers: answers.map { Int32($0) }, planes: [], deep: deep, milliseconds: (work.gpuEndTime - work.gpuStartTime) * 1000)
            if kept != nil { return result }

            guard let copy = commands.makeCommandBuffer(), let blit = copy.makeBlitCommandEncoder() else { return nil }
            for texture in textures {
                let row = (texture.width * step + 255) / 256 * 256
                guard let buffer = GPU.device.makeBuffer(length: row * texture.height, options: .storageModeShared) else { blit.endEncoding(); return nil }
                blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0), sourceSize: MTLSize(width: texture.width, height: texture.height, depth: 1),
                          to: buffer, destinationOffset: 0, destinationBytesPerRow: row, destinationBytesPerImage: row * texture.height)
                result.planes.append((buffer, texture.width, texture.height, row))
            }
            blit.endEncoding()
            copy.commit(); copy.waitUntilCompleted()
            return copy.status == .completed ? result : nil
        }
    }
}
