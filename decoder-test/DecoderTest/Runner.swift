import CoreMedia
import SwiftUI
import VideoToolbox

/// Seconds since the device started, not counting sleep.
private func now() -> Double { CACurrentMediaTime() }

private let ticksPerSecond: Double = {
    var base = mach_timebase_info_data_t()
    mach_timebase_info(&base)
    return 1e9 * Double(base.denom) / Double(base.numer)
}()

private func sleep(until time: Double) {
    if time > now() { mach_wait_until(UInt64(time * ticksPerSecond)) }
}

/// Collects what the decoder's own thread reports.
private final class Log: @unchecked Sendable {
    private let lock = NSLock()
    private var times: [Double] = []
    private var error: OSStatus = noErr
    private var finished = 0
    private var picture: CVPixelBuffer?

    func add(_ time: Double, _ status: OSStatus, _ image: CVImageBuffer?) {
        lock.withLock {
            finished += 1
            if status != noErr || image == nil { error = status == noErr ? -1 : status }
            times.append(time)
            picture = image
        }
    }

    var state: (times: [Double], error: OSStatus, finished: Int, picture: CVPixelBuffer?) {
        lock.withLock { (times, error, finished, picture) }
    }
}

/// Runs every clip through the decoder. Lives off the main thread so that the screen can't slow it down.
struct Bench {
    let loaded: LoadedClip
    let stopped: () -> Bool

    func run() -> Measurement {
        var result = Measurement()
        do {
            let decoder = try Decoder(for: loaded)
            result.hardware = decoder.hardware
            result.pictureCorrect = try checkPicture(decoder)
            try runAtSpeed(decoder, into: &result)
            result.topSpeed = try runFlatOut(decoder)
        } catch let error as DecoderError {
            result.problem = error.text
        } catch {
            result.problem = error.localizedDescription
        }
        return result
    }

    /// Plays the clip once and compares its last picture with the right answer.
    private func checkPicture(_ decoder: Decoder) throws -> Bool {
        let log = Log()
        for frame in loaded.frames {
            try check(decoder.decode(frame) { log.add(0, $0, $1) })
        }
        decoder.waitForAll()
        try check(log.state.error)
        guard let picture = log.state.picture else { return false }
        return planeSums(picture, bits: loaded.clip.bits) == loaded.clip.planeSums
    }

    /// Hands over a frame every 120th of a second for four seconds, the way a stream does.
    private func runAtSpeed(_ decoder: Decoder, into result: inout Measurement) throws {
        let log = Log()
        let count = 480
        let start = now() + 0.05
        var sent = 0
        while sent < count, !stopped() {
            let due = start + Double(sent) * Measurement.frameTime
            sleep(until: due)
            try check(decoder.decode(loaded.frames[sent % loaded.frames.count]) { log.add(now() - due, $0, $1) })
            sent += 1
            // A quarter of a second behind and still losing ground: it won't recover.
            if now() - due > 0.25 || sent - log.state.finished > 30 {
                result.fellBehind = true
                break
            }
        }
        decoder.waitForAll()
        try check(log.state.error)
        result.setTimes(log.state.times)
        if result.typical > 0.1 { result.fellBehind = true }
    }

    /// Keeps four frames in the decoder at all times for two seconds.
    private func runFlatOut(_ decoder: Decoder) throws -> Double {
        let log = Log()
        let room = DispatchSemaphore(value: 4)
        let start = now()
        var sent = 0
        while now() - start < 2, !stopped() {
            room.wait()
            let status = decoder.decode(loaded.frames[sent % loaded.frames.count]) {
                log.add(0, $0, $1)
                room.signal()
            }
            if status != noErr { room.signal() }
            try check(status)
            sent += 1
        }
        decoder.waitForAll()
        let time = now() - start
        try check(log.state.error)
        return Double(sent) / time
    }

    private func check(_ status: OSStatus) throws {
        if status != noErr { throw DecoderError(what: "Decoding failed", code: status) }
    }
}

@MainActor @Observable
final class Runner {
    enum State: Equatable {
        case ready, running, finished
        case stopped(String)
    }

    private(set) var state = State.ready
    private(set) var results: [Result] = []
    private(set) var list: ClipList?
    private(set) var current: Clip?
    private(set) var notes: [String] = []
    /// Raised to end a run. Each run has its own, so one that is still winding down can't touch the next.
    private var stop = Flag()

    init() {
        do {
            guard let url = Bundle.main.url(forResource: "clips", withExtension: "json") else { throw CocoaError(.fileNoSuchFile) }
            list = try JSONDecoder().decode(ClipList.self, from: Data(contentsOf: url))
        } catch {
            state = .stopped("The clips are missing from the app: \(error.localizedDescription)")
        }
    }

    var formats: [String] { unique(list?.clips.map(\.format) ?? []) }
    var bitrates: [Int] { unique(list?.clips.map(\.mbps) ?? []) }
    var sizeText: String { "\(list?.width ?? 0) × \(list?.height ?? 0)" }
    var progress: Double { Double(results.count) / Double(max(1, list?.clips.count ?? 1)) }
    var summaryLines: [String] { summary(of: results, formats: formats) }
    var reportText: String { report(device: Self.device, notes: notes, results: results, formats: formats, size: sizeText) }

    func result(_ format: String, _ mbps: Int) -> Result? {
        results.first { $0.clip.format == format && $0.clip.mbps == mbps }
    }

    func start() {
        guard state != .running, let clips = list?.clips, let folder = Bundle.main.resourceURL else { return }
        state = .running
        results = []
        notes = ProcessInfo.processInfo.isLowPowerModeEnabled ? ["Low Power Mode was on"] : []
        let stop = Flag()
        self.stop = stop
        UIApplication.shared.isIdleTimerDisabled = true
        let thread = Thread {
            for clip in clips where !stop.isUp {
                DispatchQueue.main.async { if !stop.isUp { self.current = clip } }
                var measurement: Measurement
                do {
                    measurement = Bench(loaded: try LoadedClip(clip, from: folder), stopped: { stop.isUp }).run()
                } catch {
                    measurement = Measurement()
                    measurement.problem = (error as? DecoderError)?.text ?? error.localizedDescription
                }
                measurement.heat = Self.heat
                let result = Result(clip: clip, measurement: measurement)
                DispatchQueue.main.async { if !stop.isUp { self.results.append(result) } }
            }
            DispatchQueue.main.async { if !stop.isUp { self.finish() } }
        }
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    /// The system takes the decoder away from an app that isn't on screen, so results after that mean nothing.
    func leftScreen() {
        guard state == .running else { return }
        stop.isUp = true
        current = nil
        UIApplication.shared.isIdleTimerDisabled = false
        state = .stopped("The test stopped because the app left the screen. Start it again and keep the app open.")
    }

    private func finish() {
        UIApplication.shared.isIdleTimerDisabled = false
        current = nil
        state = .finished
        print(reportText)
    }

    nonisolated private static var heat: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: "cool"
        case .fair: "warm"
        case .serious: "hot"
        case .critical: "very hot"
        @unknown default: "unknown"
        }
    }

    static var device: String {
        var info = utsname()
        uname(&info)
        let model = withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return "\(model), \(UIDevice.current.systemName) \(UIDevice.current.systemVersion)"
    }

    private func unique<T: Hashable>(_ items: [T]) -> [T] {
        var seen = Set<T>()
        return items.filter { seen.insert($0).inserted }
    }
}

/// A yes or no shared between threads.
private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isUp: Bool {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}
