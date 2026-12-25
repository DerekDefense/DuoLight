import CoreMedia
import QuartzCore
import DuoCore
import VideoToolbox

/// The short scene built into the app, made with thin coloured text, lamps and fine grass so that every setting has
/// something to show. It goes through the same decoder and drawing as a PC's picture.
final class SamplePlayer: @unchecked Sendable {
    private let clip: Clip, session: VTDecompressionSession, facts: PictureFacts
    private let pictures: PictureQueue, figures: Figures
    private var timer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "Sample", qos: .userInteractive)
    private var index = 0, shown: UInt32 = 0

    init?(pictures: PictureQueue, figures: Figures) {
        guard let clip = Clip.named("sample"), let session = VideoDecoder.session(clip.format, bits: clip.bits, fullColour: clip.fullColour) else { return nil }
        self.clip = clip; self.session = session; self.pictures = pictures; self.figures = figures
        var facts = VideoDecoder.facts(clip.format)
        facts.fullColour = clip.fullColour
        self.facts = facts
        figures.playing(sample: facts)
    }

    func start() {
        if Staging.isOn { print("SAMPLE started") }
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        // A simulator decodes in software and can't keep up with more.
        #if targetEnvironment(simulator)
        let fps = 15
        #else
        let fps = clip.fps
        #endif
        timer.schedule(deadline: .now(), repeating: 1.0 / Double(fps), leeway: .microseconds(100))
        timer.setEventHandler { [weak self] in self?.step() }
        timer.resume()
        self.timer = timer
    }
    func stop() { timer?.cancel(); timer = nil }
    deinit { timer?.cancel(); VTDecompressionSessionInvalidate(session) }

    private func step() {
        let frame = clip.frames[index], begun = GameStream.now, stamp = shown &* UInt32(90000 / clip.fps)
        index = (index + 1) % clip.frames.count; shown &+= 1
        figures.sampleArrived(bytes: CMSampleBufferGetTotalSampleSize(frame), at: begun)
        #if targetEnvironment(simulator)
        let flags: VTDecodeFrameFlags = []      // its decoder is software, and hands over pictures it is still working on
        #else
        let flags: VTDecodeFrameFlags = [._EnableAsynchronousDecompression, ._1xRealTimePlayback]
        #endif
        VTDecompressionSessionDecodeFrame(session, sampleBuffer: frame, flags: flags, infoFlagsOut: nil) { [pictures, facts, figures] status, _, image, _, _ in
            guard status == noErr, let image else { return }
            let now = GameStream.now
            pictures.add(Picture(.buffer(image), facts: facts, fullRange: false, stamp: stamp, ready: now, decode: Double(now - begun) / 1000), from: figures)
        }
    }
}

/// HEVC frames from the app's own files. `index.json` says where each frame ends and how the picture is made.
struct Clip {
    struct Entry: Decodable { var file: String, bits: Int, fullColour: Bool, fps: Int, megabits: Int, parameterSets: [String], frameSizes: [Int] }
    let format: CMVideoFormatDescription, frames: [CMSampleBuffer], bits: Int, fullColour: Bool, fps: Int, megabits: Int

    static var all: [String: Entry] {
        Bundle.main.url(forResource: "index", withExtension: "json").flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
    }

    static func named(_ name: String) -> Clip? {
        guard let entry = all[name], let url = Bundle.main.url(forResource: entry.file, withExtension: nil), let data = try? Data(contentsOf: url) else { return nil }
        let sets = entry.parameterSets.map { hex -> [UInt8] in
            let d = Array(hex.utf8).map { $0 < 58 ? $0 - 48 : $0 - 87 }
            return stride(from: 0, to: d.count, by: 2).map { d[$0] << 4 | d[$0 + 1] }
        }
        guard let format = VideoDecoder.describe(sets, .hevc) else { return nil }
        var at = 0, frames: [CMSampleBuffer] = []
        for size in entry.frameSizes {
            var block: CMBlockBuffer?, sample: CMSampleBuffer?, count = size
            guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: size, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: size, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr, let block else { return nil }
            _ = data.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress! + at, blockBuffer: block, offsetIntoDestination: 0, dataLength: size) }
            CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 1, sampleSizeArray: &count, sampleBufferOut: &sample)
            guard let sample else { return nil }
            frames.append(sample); at += size
        }
        return Clip(format: format, frames: frames, bits: entry.bits, fullColour: entry.fullColour, fps: entry.fps, megabits: entry.megabits)
    }
}

/// Asks this device what it can do, with real frames.
enum Probe {
    /// There is no question to ask the system about 4:4:4, so one real frame is tried.
    static let canDecodeFullColour: Bool = {
        guard let clip = Clip.named("444-10-150"), let session = VideoDecoder.session(clip.format, bits: 10, fullColour: true) else { return false }
        defer { VTDecompressionSessionInvalidate(session) }
        var good = false
        VTDecompressionSessionDecodeFrame(session, sampleBuffer: clip.frames[0], flags: [], infoFlagsOut: nil) { status, _, image, _, _ in good = status == noErr && image != nil }
        VTDecompressionSessionWaitForAsynchronousFrames(session)
        return good
    }()

    struct Timing: Sendable { var name: String, typical: Double, slow: Double, note: String? }

    /// Hands frames over at 120 a second, as a game would, and times each.
    static func hevc(_ name: String, seconds: Double = 2) -> Timing {
        let clip = Clip.named(name), title = "HEVC 4:4:4 10-bit, \(clip?.megabits ?? 0) Mbps"
        guard let clip, let session = VideoDecoder.session(clip.format, bits: clip.bits, fullColour: clip.fullColour) else { return Timing(name: title, typical: 0, slow: 0, note: "This device refused it.") }
        defer { VTDecompressionSessionInvalidate(session) }
        let times = Times(), count = Int(seconds * 120), start = CACurrentMediaTime()
        for i in 0..<count {
            let due = start + Double(i) / 120
            if due > CACurrentMediaTime() { Thread.sleep(forTimeInterval: due - CACurrentMediaTime()) }
            let begun = CACurrentMediaTime()
            VTDecompressionSessionDecodeFrame(session, sampleBuffer: clip.frames[i % clip.frames.count], flags: [._EnableAsynchronousDecompression, ._1xRealTimePlayback], infoFlagsOut: nil) { status, _, _, _, _ in
                if status == noErr { times.add((CACurrentMediaTime() - begun) * 1000) } else { times.fail() }
            }
        }
        VTDecompressionSessionWaitForAsynchronousFrames(session)
        return times.timing(title)
    }

    /// Encodes one frame here with PyroWave, then decodes it again and again.
    static func pyrowave(size: Size, fullColour: Bool, bitsPerPixel: Double, frames: Int = 240) -> Timing {
        let title = "PyroWave \(fullColour ? "4:4:4" : "4:2:0"), \(size.text), \(Int(bitsPerPixel * Double(size.width * size.height) * 120 / 1e6)) Mbps"
        guard PyroDecoder.isSupported else { return Timing(name: title, typical: 0, slow: 0, note: "This device's graphics can't run it.") }
        let bytes = Int(bitsPerPixel * Double(size.width * size.height) / 8)
        guard let packet = PyroSample.encode(size: size, fullColour: fullColour, bytes: bytes), let decoder = PyroDecoder(size: size, fullColour: fullColour, tenBit: true) else {
            return Timing(name: title, typical: 0, slow: 0, note: "The test frame couldn't be made.")
        }
        let times = Times(), start = CACurrentMediaTime(), done = DispatchSemaphore(value: 0)
        let facts = PictureFacts(width: size.width, height: size.height, bits: 10, fullColour: fullColour)
        for i in 0..<frames {
            let due = start + Double(i) / 120
            if due > CACurrentMediaTime() { Thread.sleep(forTimeInterval: due - CACurrentMediaTime()) }
            let begun = CACurrentMediaTime()
            decoder.restart()
            packet.withUnsafeBytes { bytes in
                _ = decoder.decode(bytes.baseAddress!, bytes.count, facts) { _, _ in times.add((CACurrentMediaTime() - begun) * 1000); done.signal() }
            }
            if i >= 4 { _ = done.wait(timeout: .now() + 1) }
        }
        Thread.sleep(forTimeInterval: 0.1)
        return times.timing(title)
    }

    private final class Times: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [Double] = [], failures = 0
        func add(_ t: Double) { lock.withLock { all.append(t) } }
        func fail() { lock.withLock { failures += 1 } }
        func timing(_ name: String) -> Timing {
            lock.withLock {
                let sorted = all.sorted()
                guard !sorted.isEmpty else { return Timing(name: name, typical: 0, slow: 0, note: "Nothing was decoded.") }
                return Timing(name: name, typical: sorted[sorted.count / 2], slow: sorted[min(sorted.count - 1, sorted.count * 99 / 100)], note: failures > 0 ? "\(failures) frames failed." : nil)
            }
        }
    }
}
