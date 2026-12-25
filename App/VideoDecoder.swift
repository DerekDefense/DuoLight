import AVFoundation
import DuoCore
import os
import PyroWave
import VideoToolbox

/// Decodes HEVC, AV1 and H.264 on the media engine, and PyroWave on the graphics chip.
final class VideoDecoder: PictureSink, @unchecked Sendable {
    let queue: PictureQueue
    private let figures: () -> Figures?
    private var codec = Codec.hevc, tenBit = false, fullColour = false
    private var format: CMVideoFormatDescription?, session: VTDecompressionSession?
    private var sets: [[UInt8]] = [], header: [UInt8] = []
    private var pyro: PyroDecoder?
    private let lock = NSLock()
    private var failed = false
    private var facts = PictureFacts()

    init(queue: PictureQueue, figures: @escaping () -> Figures?) { self.queue = queue; self.figures = figures }

    func start(codec: Codec, tenBit: Bool, fullColour: Bool, size: Size, fps: Int) -> Bool {
        stop()
        self.codec = codec; self.tenBit = tenBit; self.fullColour = fullColour
        sets = []; header = []; format = nil
        guard codec == .pyrowave else { return true }
        pyro = PyroDecoder(size: size, fullColour: fullColour, tenBit: tenBit)
        return pyro != nil
    }

    func stop() {
        if let session { VTDecompressionSessionWaitForAsynchronousFrames(session); VTDecompressionSessionInvalidate(session) }
        session = nil
        pyro = nil
    }

    func take(_ frame: EncodedFrame) -> Bool {
        if codec == .pyrowave {
            guard let pyro else { return true }
            let begun = GameStream.now
            return pyro.decode(frame) { [queue, figures] planes, facts in
                let now = GameStream.now
                queue.add(Picture(.separate(planes), facts: facts, fullRange: false, stamp: frame.stamp, ready: now, decode: Double(now - begun) / 1000), from: figures())
            }
        }
        if frame.isKey, !prepare(frame) { return false }
        guard let session, let format, let sample = Self.sample(frame, format) else { return false }
        let begun = GameStream.now
        let status = VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [._EnableAsynchronousDecompression, ._1xRealTimePlayback], infoFlagsOut: nil) { [weak self] status, _, image, _, _ in
            guard let self else { return }
            guard status == noErr, let image else {
                Log.shared.add("Decoder: frame \(frame.number) failed (\(status))")
                self.lock.withLock { self.failed = true }
                return
            }
            let now = GameStream.now
            self.queue.add(Picture(.buffer(image), facts: self.lock.withLock { self.facts }, fullRange: Self.isFullRange(image), stamp: frame.stamp, ready: now, decode: Double(now - begun) / 1000), from: self.figures())
        }
        let broke = lock.withLock { defer { failed = false }; return failed }
        if status != noErr { Log.shared.add("Decoder: refused frame \(frame.number) (\(status))") }
        if status == kVTInvalidSessionErr { self.session = nil; sets = []; header = [] }
        return status == noErr && !broke
    }

    private static func isFullRange(_ image: CVPixelBuffer) -> Bool {
        switch CVPixelBufferGetPixelFormatType(image) {
        case kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, kCVPixelFormatType_444YpCbCr8BiPlanarFullRange,
             kCVPixelFormatType_420YpCbCr10BiPlanarFullRange, kCVPixelFormatType_444YpCbCr10BiPlanarFullRange: true
        default: false
        }
    }

    /// Reads a key frame's headers and, when they changed, makes a session for them. A new size in the middle of a game lands here.
    private func prepare(_ frame: EncodedFrame) -> Bool {
        var new: CMVideoFormatDescription?
        switch codec {
        case .av1:
            guard let av1 = PictureFacts.av1(UnsafeRawBufferPointer(start: frame.data, count: frame.length)) else { return format != nil }
            if av1.header == header, session != nil { return true }
            new = Self.describe(av1)
            header = av1.header
        default:
            if frame.parameterSets == sets, session != nil { return true }
            new = Self.describe(frame.parameterSets, codec)
            sets = frame.parameterSets
        }
        guard let new else { Log.shared.add("Decoder: headers weren't understood"); return false }
        format = new
        var seen = Self.facts(new)
        if codec != .h264 { seen.fullColour = fullColour }
        lock.withLock { facts = seen }
        figures()?.seen(seen)
        if let session, VTDecompressionSessionCanAcceptFormatDescription(session, formatDescription: new) { return true }
        if let session { VTDecompressionSessionWaitForAsynchronousFrames(session); VTDecompressionSessionInvalidate(session) }
        session = Self.session(new, bits: seen.bits, fullColour: seen.fullColour)
        Log.shared.add("Decoder: \(codec.name) \(seen.width)x\(seen.height) \(seen.bits)-bit \(seen.fullColour ? "4:4:4" : "4:2:0") \(seen.hdr ? "HDR" : "SDR"), \(session == nil ? "refused" : "ready")")
        return session != nil
    }

    static func session(_ format: CMVideoFormatDescription, bits: Int, fullColour: Bool) -> VTDecompressionSession? {
        let pixels = fullColour ? (bits > 8 ? kCVPixelFormatType_444YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_444YpCbCr8BiPlanarVideoRange)
            : (bits > 8 ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        let output: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: pixels, kCVPixelBufferMetalCompatibilityKey: true]
        var session: VTDecompressionSession?
        let status = VTDecompressionSessionCreate(allocator: nil, formatDescription: format, decoderSpecification: nil,
                                                  imageBufferAttributes: output as CFDictionary, outputCallback: nil, decompressionSessionOut: &session)
        guard status == noErr, let session else { Log.shared.add("Decoder: no session (\(status))"); return nil }
        VTSessionSetProperty(session, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        return session
    }

    static func describe(_ sets: [[UInt8]], _ codec: Codec) -> CMVideoFormatDescription? {
        guard sets.count >= 2 else { return nil }
        // End to end in one block, so one pointer keeps them all alive.
        let all = sets.flatMap { $0 }
        var format: CMVideoFormatDescription?
        all.withUnsafeBufferPointer { block in
            var at = 0
            let pointers = sets.map { set in defer { at += set.count }; return block.baseAddress! + at }
            if codec == .hevc {
                CMVideoFormatDescriptionCreateFromHEVCParameterSets(allocator: nil, parameterSetCount: sets.count, parameterSetPointers: pointers, parameterSetSizes: sets.map(\.count), nalUnitHeaderLength: 4, extensions: nil, formatDescriptionOut: &format)
            } else {
                CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator: nil, parameterSetCount: sets.count, parameterSetPointers: pointers, parameterSetSizes: sets.map(\.count), nalUnitHeaderLength: 4, formatDescriptionOut: &format)
            }
        }
        return format
    }

    /// Apple wants AV1's headers in the box an MP4 file would have.
    static func describe(_ av1: (facts: PictureFacts, header: [UInt8], profile: Int, level: Int, tier: Int)) -> CMVideoFormatDescription? {
        let deep = av1.facts.bits > 8, subsampled = !av1.facts.fullColour
        let third = UInt8(av1.tier << 7 | (deep ? 0x40 : 0) | (av1.facts.bits > 10 ? 0x20 : 0) | (subsampled ? 0x0c : 0))
        let box = Data([0x81, UInt8(av1.profile << 5 | av1.level), third, 0] + av1.header)
        let hdr = av1.facts.hdr
        let extensions: [CFString: Any] = [
            kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms: ["av1C": box],
            kCMFormatDescriptionExtension_BitsPerComponent: av1.facts.bits,
            kCMFormatDescriptionExtension_FullRangeVideo: false,
            kCMFormatDescriptionExtension_ColorPrimaries: hdr ? kCMFormatDescriptionColorPrimaries_ITU_R_2020 : kCMFormatDescriptionColorPrimaries_ITU_R_709_2,
            kCMFormatDescriptionExtension_TransferFunction: hdr ? kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ : kCMFormatDescriptionTransferFunction_ITU_R_709_2,
            kCMFormatDescriptionExtension_YCbCrMatrix: hdr ? kCMFormatDescriptionYCbCrMatrix_ITU_R_2020 : kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2,
        ]
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreate(allocator: nil, codecType: kCMVideoCodecType_AV1, width: Int32(av1.facts.width), height: Int32(av1.facts.height), extensions: extensions as CFDictionary, formatDescriptionOut: &format)
        return format
    }

    static func facts(_ format: CMVideoFormatDescription) -> PictureFacts {
        let size = CMVideoFormatDescriptionGetDimensions(format)
        func word(_ key: CFString) -> CFString? { CMFormatDescriptionGetExtension(format, extensionKey: key).map { $0 as! CFString } }
        let bits = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_BitsPerComponent) as? Int ?? 8
        let transfer: Int? = switch word(kCMFormatDescriptionExtension_TransferFunction) {
        case kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ: 16
        case kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG: 18
        case nil: nil
        default: 1
        }
        return PictureFacts(width: Int(size.width), height: Int(size.height), bits: bits, transfer: transfer)
    }

    private static func sample(_ frame: EncodedFrame, _ format: CMVideoFormatDescription) -> CMSampleBuffer? {
        // The block points at the frame's own bytes and keeps the frame alive until the decoder is done with them.
        var source = CMBlockBufferCustomBlockSource(version: kCMBlockBufferCustomBlockSourceVersion, AllocateBlock: nil, FreeBlock: { reference, _, _ in
            Unmanaged<EncodedFrame>.fromOpaque(reference!).release()
        }, refCon: Unmanaged.passRetained(frame).toOpaque())
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: frame.data, blockLength: frame.length, blockAllocator: nil, customBlockSource: &source,
                                                 offsetToData: 0, dataLength: frame.length, flags: 0, blockBufferOut: &block) == noErr, let block else {
            Unmanaged.passUnretained(frame).release()
            return nil
        }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMTime(value: CMTimeValue(frame.stamp), timescale: 90000), decodeTimeStamp: .invalid)
        var size = frame.length, sample: CMSampleBuffer?
        CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                  sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample)
        return sample
    }
}

/// PyroWave frames are complete in themselves, so a lost one is gone at the next.
final class PyroDecoder: @unchecked Sendable {
    private static let shared: pyrowave_device? = {
        var info = pyrowave_device_create_info(mtl_device: Unmanaged.passUnretained(GPU.device).toOpaque(), message_callback: { _, text in
            if let text { Log.shared.add("PyroWave: " + String(cString: text)) }
        }, message_userdata: nil)
        var device: pyrowave_device?
        return pyrowave_device_create(&info, &device) == PYROWAVE_SUCCESS ? device : nil
    }()
    static var isSupported: Bool { pyrowave_device_is_supported(Unmanaged.passUnretained(GPU.device).toOpaque()) }

    private var decoder: pyrowave_decoder?
    private let commands = GPU.device.makeCommandQueue()!
    private var facts: PictureFacts
    private let pool = PlanePool()

    init?(size: Size, fullColour: Bool, tenBit: Bool) {
        facts = PictureFacts(width: size.width, height: size.height, bits: tenBit ? 10 : 8, fullColour: fullColour, transfer: nil)
        guard make(size) else { return nil }
    }

    private func make(_ size: Size) -> Bool {
        guard let device = Self.shared else { return false }
        if let decoder { pyrowave_decoder_destroy(decoder) }
        decoder = nil
        var info = pyrowave_decoder_create_info(device: device, width: Int32(size.width), height: Int32(size.height),
                                                chroma: facts.fullColour ? PYROWAVE_CHROMA_SUBSAMPLING_444 : PYROWAVE_CHROMA_SUBSAMPLING_420)
        facts.width = size.width; facts.height = size.height
        pool.empty()
        return pyrowave_decoder_create(&info, &decoder) == PYROWAVE_SUCCESS
    }

    func decode(_ frame: EncodedFrame, done: @escaping @Sendable (PlaneSet, PictureFacts) -> Void) -> Bool {
        guard let new = PictureFacts(pyrowave: UnsafeRawBufferPointer(start: frame.data, count: frame.length), like: facts) else { return fault("a frame without its size") }
        if new.width != facts.width || new.height != facts.height { guard make(Size(new.width, new.height)) else { return fault("no decoder for \(new.width)x\(new.height)") } }
        facts = new
        return decode(frame.data + PictureFacts.pyrowaveHeader, frame.length - PictureFacts.pyrowaveHeader, facts, done: done)
    }

    func decode(_ data: UnsafeRawPointer, _ length: Int, _ facts: PictureFacts, done: @escaping @Sendable (PlaneSet, PictureFacts) -> Void) -> Bool {
        guard let decoder else { return fault("no decoder") }
        let taken = pyrowave_decoder_push_packet(decoder, data, length)
        guard taken == PYROWAVE_SUCCESS else { return fault("a frame wasn't understood (\(taken))") }
        guard let planes = takePlanes(), let buffer = commands.makeCommandBuffer() else { return fault("no room for a picture") }
        var out = pyrowave_gpu_buffers()
        out.planes = (Unmanaged.passUnretained(planes.textures[0]).toOpaque(), Unmanaged.passUnretained(planes.textures[1]).toOpaque(), Unmanaged.passUnretained(planes.textures[2]).toOpaque())
        let begun = pyrowave_decoder_decode_gpu_buffer(decoder, Unmanaged.passUnretained(buffer).toOpaque(), &out)
        guard begun == PYROWAVE_SUCCESS else { return fault("a frame couldn't be decoded (\(begun))") }
        buffer.addCompletedHandler { [weak self] buffer in
            if buffer.status == .completed { done(planes, facts) } else { _ = self?.fault("the graphics chip gave up: \(buffer.error?.localizedDescription ?? "?")") }
        }
        buffer.commit()
        return true
    }

    /// Every frame stands alone, so there is no use in asking for a key frame. But it is written down, and `Vigil` notices.
    private func fault(_ words: String) -> Bool {
        let count = faults.withLock { $0 += 1; return $0 }
        if count == 1 || count % 300 == 0 { Log.shared.add("PyroWave: \(words)" + (count > 1 ? ", the \(count)th fault" : "")) }
        return true
    }
    private let faults = OSAllocatedUnfairLock(initialState: 0)

    private func takePlanes() -> PlaneSet? {
        let wanted = facts
        if let free = pool.take(where: { $0[0].width == wanted.width && $0[0].height == wanted.height }) { return PlaneSet(free, pool) }
        let half = wanted.fullColour ? 1 : 2
        let set = [(wanted.width, wanted.height), (wanted.width / half, wanted.height / half), (wanted.width / half, wanted.height / half)].compactMap { width, height -> MTLTexture? in
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: wanted.bits > 8 ? .r16Unorm : .r8Unorm, width: width, height: height, mipmapped: false)
            d.usage = [.shaderRead, .shaderWrite]; d.storageMode = .private
            return GPU.device.makeTexture(descriptor: d)
        }
        return set.count == 3 ? PlaneSet(set, pool) : nil
    }

    /// Forgets the frame before, so the same one can be decoded again in the speed check.
    func restart() { if let decoder { pyrowave_decoder_clear(decoder) } }

    deinit { if let decoder { pyrowave_decoder_destroy(decoder) } }
}

/// Three textures that go back to be used again once nobody shows or keeps them.
final class PlaneSet: @unchecked Sendable {
    let textures: [MTLTexture]
    private let pool: PlanePool
    init(_ textures: [MTLTexture], _ pool: PlanePool) { self.textures = textures; self.pool = pool }
    deinit { pool.give(textures) }
}

final class PlanePool: @unchecked Sendable {
    private let lock = NSLock()
    private var free: [[MTLTexture]] = []
    func take(where fits: ([MTLTexture]) -> Bool) -> [MTLTexture]? { lock.withLock { free.firstIndex(where: fits).map { free.remove(at: $0) } } }
    func give(_ set: [MTLTexture]) { lock.withLock { if free.count < 8 { free.append(set) } } }
    func empty() { lock.withLock { free = [] } }
}

enum GPU {
    static let device = MTLCreateSystemDefaultDevice()!
}
