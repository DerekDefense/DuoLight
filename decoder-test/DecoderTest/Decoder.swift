import CoreMedia
import Foundation
import VideoToolbox

struct DecoderError: Error {
    let what: String
    let code: OSStatus
    var text: String { "\(what) (\(code))" }
}

/// A clip loaded and ready to hand to the decoder, frame by frame.
struct LoadedClip {
    let clip: Clip
    let format: CMVideoFormatDescription
    let frames: [CMSampleBuffer]

    init(_ clip: Clip, from folder: URL) throws {
        self.clip = clip
        let sets = clip.parameterSets.map { Self.bytes(hex: $0) }
        format = try Self.describe(sets)
        let data = try Data(contentsOf: folder.appendingPathComponent(clip.file))
        var start = 0
        var frames: [CMSampleBuffer] = []
        for size in clip.frameSizes {
            frames.append(try Self.sample(data.subdata(in: start..<start + size), format))
            start += size
        }
        self.frames = frames
    }

    private static func bytes(hex: String) -> [UInt8] {
        let digits = Array(hex.utf8).map { $0 < 58 ? $0 - 48 : $0 - 87 }
        return stride(from: 0, to: digits.count, by: 2).map { digits[$0] << 4 | digits[$0 + 1] }
    }

    private static func describe(_ sets: [[UInt8]]) throws -> CMVideoFormatDescription {
        // The three sets sit end to end in one block of memory so that one pointer keeps them all alive.
        let all = sets.flatMap { $0 }
        var format: CMFormatDescription?
        let status = all.withUnsafeBufferPointer { block in
            var offset = 0
            var pointers: [UnsafePointer<UInt8>] = []
            for set in sets {
                pointers.append(block.baseAddress! + offset)
                offset += set.count
            }
            return CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                allocator: nil, parameterSetCount: sets.count, parameterSetPointers: pointers, parameterSetSizes: sets.map(\.count),
                nalUnitHeaderLength: 4, extensions: nil, formatDescriptionOut: &format)
        }
        guard let format else { throw DecoderError(what: "The format wasn't accepted", code: status) }
        return format
    }

    private static func sample(_ data: Data, _ format: CMVideoFormatDescription) throws -> CMSampleBuffer {
        var block: CMBlockBuffer?
        var status = CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: data.count, blockAllocator: nil, customBlockSource: nil,
            offsetToData: 0, dataLength: data.count, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        guard let block else { throw DecoderError(what: "No memory for a frame", code: status) }
        status = data.withUnsafeBytes {
            CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: data.count)
        }
        guard status == noErr else { throw DecoderError(what: "A frame couldn't be copied", code: status) }
        var sample: CMSampleBuffer?
        var size = data.count
        status = CMSampleBufferCreateReady(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 0, sampleTimingArray: nil,
            sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample)
        guard let sample else { throw DecoderError(what: "A frame couldn't be wrapped", code: status) }
        return sample
    }
}

/// Apple's video decoder, set up for one clip.
final class Decoder {
    private let session: VTDecompressionSession
    let hardware: Bool

    init(for loaded: LoadedClip) throws {
        // Ask for the video chip first. Only if that is refused, see whether the processor can do it instead.
        let pixels = Self.pixelFormat(loaded.clip)
        if let session = try? Self.makeSession(loaded.format, pixels, needsHardware: true) {
            self.session = session
            hardware = true
        } else {
            session = try Self.makeSession(loaded.format, pixels, needsHardware: false)
            var answer: CFTypeRef?
            VTSessionCopyProperty(session, key: kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder,
                                  allocator: nil, valueOut: &answer)
            hardware = (answer as? Bool) ?? false
        }
        VTSessionSetProperty(session, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)
    }

    deinit { VTDecompressionSessionInvalidate(session) }

    /// The layout the clip already has, so that no time goes into converting it.
    static func pixelFormat(_ clip: Clip) -> OSType {
        switch (clip.chroma, clip.bits) {
        case ("4:4:4", 10): kCVPixelFormatType_444YpCbCr10BiPlanarVideoRange
        case ("4:4:4", _): kCVPixelFormatType_444YpCbCr8BiPlanarVideoRange
        case (_, 10): kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
        default: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        }
    }

    private static func makeSession(_ format: CMVideoFormatDescription, _ pixels: OSType, needsHardware: Bool) throws -> VTDecompressionSession {
        let wanted: [CFString: Any] = [kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder: needsHardware]
        let picture: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: pixels,
            kCVPixelBufferMetalCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [CFString: Any](),
        ]
        var session: VTDecompressionSession?
        let status = VTDecompressionSessionCreate(
            allocator: nil, formatDescription: format, decoderSpecification: wanted as CFDictionary,
            imageBufferAttributes: picture as CFDictionary, outputCallback: nil, decompressionSessionOut: &session)
        guard status == noErr, let session else { throw DecoderError(what: "No decoder for this format", code: status) }
        return session
    }

    /// Hands over one frame without waiting for it. `done` is called on another thread.
    func decode(_ frame: CMSampleBuffer, done: @escaping (OSStatus, CVImageBuffer?) -> Void) -> OSStatus {
        VTDecompressionSessionDecodeFrame(session, sampleBuffer: frame, flags: [._EnableAsynchronousDecompression], infoFlagsOut: nil) {
            status, _, picture, _, _ in done(status, picture)
        }
    }

    func waitForAll() {
        VTDecompressionSessionWaitForAsynchronousFrames(session)
    }
}

/// Adds up the pixels of a decoded picture, plane by plane, to compare with what the clip should show.
func planeSums(_ picture: CVPixelBuffer, bits: Int) -> [Int] {
    CVPixelBufferLockBaseAddress(picture, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(picture, .readOnly) }
    var sums = [0, 0, 0]
    for plane in 0..<min(2, CVPixelBufferGetPlaneCount(picture)) {
        guard let base = CVPixelBufferGetBaseAddressOfPlane(picture, plane) else { continue }
        let parts = plane == 0 ? 1 : 2 // the second plane holds both colour parts, taking turns
        let count = CVPixelBufferGetWidthOfPlane(picture, plane) * parts
        let rowBytes = CVPixelBufferGetBytesPerRowOfPlane(picture, plane)
        for y in 0..<CVPixelBufferGetHeightOfPlane(picture, plane) {
            var row = [0, 0]
            if bits == 8 {
                let pixels = (base + y * rowBytes).assumingMemoryBound(to: UInt8.self)
                for x in 0..<count { row[x % parts] += Int(pixels[x]) }
            } else { // 10 bits sit at the top of 16
                let pixels = (base + y * rowBytes).assumingMemoryBound(to: UInt16.self)
                for x in 0..<count { row[x % parts] += Int(pixels[x] >> 6) }
            }
            sums[plane] += row[0]
            if plane == 1 { sums[2] += row[1] }
        }
    }
    return sums
}
