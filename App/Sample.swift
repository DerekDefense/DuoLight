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
            pictures.add(Picture(.buffer(image), facts: facts, fullRange: false, stamp: stamp, arrived: begun, ready: now), from: figures)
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
}
