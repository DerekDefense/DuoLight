import AVFoundation
import CoreVideo
import DuoCore
import Metal
import QuartzCore

/// The way to a connected display that films take.
///
/// iPadOS puts a display's picture together at twice its points, whatever size the display has: a 4K TV of 3008 x 1692 points gets 6016 x 3384
/// pixels, which are then shrunk. An app's drawing of 3840 x 2160 is enlarged and shrunk again on the way, and fine lines turn wavy. A video
/// layer's pictures can go to the display beside that. So the game is drawn as a video's picture, and handed to such a layer.
final class VideoWay: @unchecked Sendable {
    /// A picture to draw on. Brightness, and the two colours, which have half the size each way unless the colour is full.
    struct Canvas: @unchecked Sendable {
        let buffer: CVPixelBuffer, light: MTLTexture, colour: MTLTexture
        fileprivate let held: [CVMetalTexture]
    }

    let layer = AVSampleBufferDisplayLayer()
    private let renderer: AVSampleBufferVideoRenderer
    /// Everything that is handed over goes through here, one after the other.
    private let queue = DispatchQueue(label: "Video layer", qos: .userInteractive)
    private var cache: CVMetalTextureCache?
    private var pool: CVPixelBufferPool?, poolSize = CGSize.zero, poolIsFull = false
    // Only used on the queue.
    private var format: CMVideoFormatDescription?, failingSince: CFTimeInterval?, count = 0
    /// Called once it has failed for longer than a moment.
    var failed: (@Sendable () -> Void)?

    init() {
        renderer = layer.sampleBufferRenderer
        layer.videoGravity = .resize
        layer.isOpaque = true
        layer.isHidden = true
        layer.preferredDynamicRange = .high
        // The shader has already fitted the picture to the screen: see `Highlights`.
        layer.toneMapMode = .never
        let usage = [kCVMetalTextureUsage: NSNumber(value: MTLTextureUsage([.renderTarget, .shaderRead]).rawValue)] as CFDictionary
        CVMetalTextureCacheCreate(nil, nil, GPU.device, usage, &cache)
    }

    /// Nil when all of them are still on their way to the display.
    func canvas(_ size: CGSize, full: Bool, hdr: Bool) -> Canvas? {
        if pool == nil || poolSize != size || poolIsFull != full {
            let format = full ? kCVPixelFormatType_444YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
            let wanted: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: format, kCVPixelBufferWidthKey: Int(size.width), kCVPixelBufferHeightKey: Int(size.height),
                                           kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any], kCVPixelBufferMetalCompatibilityKey: true]
            if let cache { CVMetalTextureCacheFlush(cache, 0) }
            pool = nil; poolSize = size; poolIsFull = full
            CVPixelBufferPoolCreate(nil, nil, wanted as CFDictionary, &pool)
            if pool == nil { Log.shared.add("Video: there is no memory for \(Int(size.width)) x \(Int(size.height))") }
        }
        guard let pool, let cache else { return nil }
        var made: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nil, pool, [kCVPixelBufferPoolAllocationThresholdKey: 6] as CFDictionary, &made)
        guard let buffer = made else { return nil }
        // The PC's desktop is drawn for an ordinary (sRGB) screen.
        let says: [(CFString, CFString)] = [
            (kCVImageBufferColorPrimariesKey, hdr ? kCVImageBufferColorPrimaries_ITU_R_2020 : kCVImageBufferColorPrimaries_ITU_R_709_2),
            (kCVImageBufferTransferFunctionKey, hdr ? kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ : kCVImageBufferTransferFunction_sRGB),
            (kCVImageBufferYCbCrMatrixKey, hdr ? kCVImageBufferYCbCrMatrix_ITU_R_2020 : kCVImageBufferYCbCrMatrix_ITU_R_709_2),
            (kCVImageBufferChromaLocationTopFieldKey, kCVImageBufferChromaLocation_Center),
        ]
        for (key, value) in says { CVBufferSetAttachment(buffer, key, value, .shouldPropagate) }
        var textures: [MTLTexture] = [], held: [CVMetalTexture] = []
        for plane in 0..<2 {
            var texture: CVMetalTexture?
            CVMetalTextureCacheCreateTextureFromImage(nil, cache, buffer, nil, plane == 0 ? .r16Unorm : .rg16Unorm, CVPixelBufferGetWidthOfPlane(buffer, plane), CVPixelBufferGetHeightOfPlane(buffer, plane), plane, &texture)
            guard let texture, let metal = CVMetalTextureGetTexture(texture) else { return nil }
            textures.append(metal); held.append(texture)
        }
        return Canvas(buffer: buffer, light: textures[0], colour: textures[1], held: held)
    }

    /// Hands over a picture that has been drawn. It is shown with the next refresh, and the system doesn't say when that was.
    func show(_ canvas: Canvas, then: @escaping @Sendable (Bool) -> Void) {
        queue.async { then(self.hand(over: canvas.buffer)) }
    }

    private func hand(over buffer: CVPixelBuffer) -> Bool {
        let now = CACurrentMediaTime()
        if renderer.status == .failed || renderer.requiresFlushToResumeDecoding {
            if failingSince == nil { Log.shared.add("Video: the system stopped taking pictures. \(renderer.error.map { "\($0)" } ?? "It gives no reason")") }
            let since = failingSince ?? now
            failingSince = since
            if now - since > 3 { failed?(); failed = nil; return false }
            renderer.flush()
        } else if renderer.status == .rendering { failingSince = nil }

        if format.map({ CMVideoFormatDescriptionMatchesImageBuffer($0, imageBuffer: buffer) }) != true {
            format = nil
            CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: buffer, formatDescriptionOut: &format)
        }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid), sample: CMSampleBuffer?
        guard let format, CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: buffer, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample) == noErr, let sample else { return false }
        if let all = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true), CFArrayGetCount(all) > 0 {
            let first = unsafeBitCast(CFArrayGetValueAtIndex(all, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(first, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(), Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        renderer.enqueue(sample)
        count += 1
        // Soon after the start, and then every 20 seconds or so.
        if count == 240 || count % 2400 == 0 { tell() }
        return true
    }

    /// Whether the pictures went to the display by themselves, for reports.
    private func tell() {
        renderer.loadVideoPerformanceMetrics { metrics in
            guard let metrics else { return }
            Log.shared.add("Video: \(metrics.totalNumberOfFrames) pictures, \(metrics.numberOfFramesDisplayedUsingOptimizedCompositing) of them not put together with anything else, \(metrics.numberOfDroppedFrames) dropped, \(metrics.numberOfCorruptedFrames) broken")
        }
    }

    /// Takes the last picture away, so that it isn't what is seen first the next time.
    func end() { queue.async { self.renderer.flush(removingDisplayedImage: true, completionHandler: nil); self.failingSince = nil; self.count = 0 } }
}
