import AVFoundation
import DuoCore

/// Plays the game's sound: straight to separate speakers where there are enough, around the head in headphones,
/// and mixed down to two channels otherwise.
///
/// Around the head is done by iOS if its Spatial Audio is on for these headphones, and by DuoLight if not. Never by both: iOS would take
/// what DuoLight has placed for ordinary stereo and place it once more.
final class SoundPlayer: SoundSink, @unchecked Sendable {
    enum Way: String { case stereo = "Stereo", system = "Surround by iOS", headphones = "Surround in headphones", speakers = "Separate speakers" }

    private var engine = AVAudioEngine()
    private var system: SystemSurround?
    /// iOS didn't take the channels, so DuoLight places them for the rest of this stream.
    private var isRefused = false
    private let ring = SoundRing()
    private let lock = NSLock()
    private var channels = 2, rate = 48000
    private var observers: [NSObjectProtocol] = []
    private(set) var way = Way.stereo
    var volume: Float = 1 { didSet { applyVolume() } }
    var cushion: Double = 30 { didSet { ring.set(cushion: Int(cushion / 1000 * Double(rate))); system?.cushion = cushion / 1000 } }

    /// Every channel goes to a display or receiver, also if iOS only knows of two.
    var isForced = false { didSet { if isForced != oldValue { DispatchQueue.main.async { [self] in guard !observers.isEmpty else { return }; asked = [:]; rebuild() } } } }
    /// How often iOS was asked for more channels at each place that sound goes to, and when. To ask can itself look like something that was
    /// unplugged and came back, so a return alone doesn't start the count again, only one after a while.
    private var asked: [String: (times: Int, last: Date)] = [:]

    static func prepareSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, policy: .default)
            try session.setSupportsMultichannelContent(true)
            try session.setPreferredSampleRate(48000)
            try session.setPreferredIOBufferDuration(0.005)
            try session.setActive(true)
        } catch { Log.shared.add("Sound session: \(error.localizedDescription)") }
    }

    func start(rate: Int, channels: Int) -> Bool {
        lock.withLock {
            self.rate = rate; self.channels = channels
            ring.reset(channels: channels, cushion: Int(cushion / 1000 * Double(rate)))
        }
        DispatchQueue.main.async { [self] in
            Self.prepareSession()
            isRefused = false; asked = [:]
            rebuild()
            for name in [AVAudioSession.routeChangeNotification, .AVAudioEngineConfigurationChange, AVAudioSession.spatialPlaybackCapabilitiesChangedNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.rebuild() })
            }
            // After a call or an alarm, and in the rare case that the system's sound starts over.
            observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
                let over = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.ended.rawValue
                Log.shared.add(over ? "Sound: back after an interruption" : "Sound: interrupted")
                if over { Self.prepareSession(); self?.rebuild() }
            })
            observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in Self.prepareSession(); self?.rebuild() })
        }
        return true
    }

    func take(_ samples: UnsafePointer<Float>, frames: Int) { ring.write(samples, frames: frames) }

    func stop() {
        DispatchQueue.main.async { [self] in
            observers.forEach { NotificationCenter.default.removeObserver($0) }
            observers = []
            engine.stop()
            system?.stop(); system = nil
        }
    }

    /// Made again whenever headphones or speakers come and go, or Spatial Audio is switched.
    private func rebuild() {
        engine.stop()
        system?.stop(); system = nil
        engine = AVAudioEngine()
        let session = AVAudioSession.sharedInstance()
        askForMore(session)
        let ports = session.currentRoute.outputs.map(\.portType)
        let inEars = ports.contains { [.headphones, .bluetoothA2DP, .bluetoothLE, .usbAudio].contains($0) }
        let isSpatial = session.currentRoute.outputs.contains(where: \.isSpatialAudioEnabled)
        let most = max(session.outputNumberOfChannels, session.maximumOutputNumberOfChannels)
        if channels > 2, inEars, isSpatial, !isRefused { way = .system }
        else if channels > 2, most >= 6 { way = .speakers }
        // iOS still says stereo. It gets every channel all the same, and passes on what it can.
        else if channels > 2, isForced, hasCable(session), !isRefused { way = .system }
        else if channels > 2, inEars { way = .headphones }
        else { way = .stereo }

        ring.wanted(mixDown: way == .stereo && channels > 2)
        if way == .system {
            system = SystemSurround(ring, rate: rate, channels: channels, latency: session.outputLatency + session.ioBufferDuration) { [weak self] in
                // Not if the game has ended meanwhile.
                guard let self, system != nil else { return }
                isRefused = true
                rebuild()
            }
            system?.cushion = cushion / 1000
            applyVolume()
            system?.start()
            tell(isSpatial, session)
            return
        }
        let plain = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 1)!
        switch way {
        case .system: break
        case .stereo:
            let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 2)!, ring = ring
            let source = AVAudioSourceNode(format: format) { _, _, count, list in ring.read(into: UnsafeMutableAudioBufferListPointer(list).compactMap { $0.mData?.assumingMemoryBound(to: Float.self) }, frames: Int(count)); return noErr }
            engine.attach(source)
            engine.connect(source, to: engine.mainMixerNode, format: format)
        case .speakers:
            // 7.1 for a display or receiver with 5.1 becomes 5.1.
            let there = channels == 8 && most >= 8 ? 8 : 6
            try? session.setPreferredOutputNumberOfChannels(there)
            // The engine's order is left, right, centre, bass, back pair, side pair, the same as in these layouts.
            let layout = AVAudioChannelLayout(layoutTag: there == 8 ? kAudioChannelLayoutTag_WAVE_7_1 : kAudioChannelLayoutTag_MPEG_5_1_A)!
            let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channelLayout: layout), ring = ring
            let source = AVAudioSourceNode(format: format) { _, _, count, list in ring.read(into: UnsafeMutableAudioBufferListPointer(list).compactMap { $0.mData?.assumingMemoryBound(to: Float.self) }, frames: Int(count)); return noErr }
            engine.attach(source)
            engine.connect(source, to: engine.outputNode, format: format)
        case .headphones:
            // What is in front stays as the game made it. A model of the head changes the tone of everything that goes through it, and
            // music and voices then sound thin beside plain stereo. Only what comes from the sides and from behind needs it.
            let two = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 2)!, ring = ring
            let room = AVAudioEnvironmentNode(), sum = AVAudioMixerNode()
            let limiter = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_PeakLimiter, componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0))
            for node in [room, sum, limiter] as [AVAudioNode] { engine.attach(node) }
            room.outputType = .headphones
            room.distanceAttenuationParameters.rolloffFactor = 0
            engine.connect(room, to: sum, format: two)
            engine.connect(sum, to: limiter, format: two)
            engine.connect(limiter, to: engine.mainMixerNode, format: two)
            // Six or eight channels at once can be louder than two can hold. It looks ahead by its attack, so that is kept short.
            AudioUnitSetParameter(limiter.audioUnit, kLimiterParam_AttackTime, kAudioUnitScope_Global, 0, 0.001, 0)
            let front = AVAudioSourceNode(format: two) { _, _, count, list in
                let out = UnsafeMutableAudioBufferListPointer(list).compactMap { $0.mData?.assumingMemoryBound(to: Float.self) }
                if out.count == 2 { ring.readFront(left: out[0], right: out[1], frames: Int(count)) }
                return noErr
            }
            engine.attach(front)
            engine.connect(front, to: sum, format: two)
            // Where the other speakers of a real room would stand, in degrees from straight ahead.
            let places: [Float] = channels == 8 ? [-150, 150, -90, 90] : [-110, 110]
            for (i, angle) in places.enumerated() {
                let source = AVAudioSourceNode(format: plain) { _, _, count, list in if let out = list.pointee.mBuffers.mData { ring.read(channel: 4 + i, into: out.assumingMemoryBound(to: Float.self), frames: Int(count)) }; return noErr }
                engine.attach(source)
                source.renderingAlgorithm = .HRTFHQ
                source.position = AVAudio3DPoint(x: sin(angle * .pi / 180), y: 0, z: -cos(angle * .pi / 180))
                engine.connect(source, to: room, format: plain)
            }
        }
        applyVolume()
        engine.prepare()
        do { try engine.start() } catch { Log.shared.add("Sound: \(error.localizedDescription)") }
        tell(isSpatial, session)
    }

    /// Something at the end of a cable, or anything else that isn't in the device, in the ears or in a car.
    private func hasCable(_ session: AVAudioSession) -> Bool {
        let others: [AVAudioSession.Port] = [.builtInSpeaker, .builtInReceiver, .headphones, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP, .airPlay, .carAudio]
        return session.currentRoute.outputs.contains { !others.contains($0.portType) }
    }

    /// iOS can take a display or receiver for stereo until someone asks for more channels, whatever it says is possible, and the session
    /// begins anew. That is done up to three times for each, the later ones a moment after it was plugged in.
    private func askForMore(_ session: AVAudioSession) {
        let place = session.currentRoute.outputs.map(\.uid).joined(separator: " ")
        if let last = asked[place]?.last, Date.now.timeIntervalSince(last) > 30 { asked[place] = nil }
        let times = (asked[place]?.times ?? 0) + 1
        guard channels > 2, hasCable(session), session.outputNumberOfChannels < 6, times <= 3 else { return }
        asked[place] = (times, .now)
        // Some of it only counts from before a session begins, and some only while it runs. So it is said twice.
        try? session.setActive(false)
        try? session.setPreferredOutputNumberOfChannels(channels)
        Self.prepareSession()
        for count in Set([channels, 6]).sorted(by: >) where session.outputNumberOfChannels < 6 { try? session.setPreferredOutputNumberOfChannels(count) }
        Log.shared.add("Sound: asked for \(channels) channels, time \(times). iOS gives \(session.outputNumberOfChannels) of \(session.maximumOutputNumberOfChannels)")
        guard session.outputNumberOfChannels < 6, times < 3 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(times)) { [weak self] in
            guard let self, !observers.isEmpty, asked[place]?.times == times else { return }
            rebuild()
        }
    }

    private func applyVolume() {
        system?.volume = volume
        ring.set(gain: way == .speakers ? volume : 1)
        // Only to ask for this mixer already makes it, and puts it in front of the output, where the separate speakers' sound goes in.
        if way != .speakers { engine.mainMixerNode.outputVolume = volume }
    }

    private func tell(_ isSpatial: Bool, _ session: AVAudioSession) {
        Log.shared.add("Sound: \(channels) channels, \(way == .system ? way.rawValue : way.rawValue.lowercased()). Spatial Audio \(isSpatial ? "on" : "off"), \(Int(session.outputLatency * 1000)) ms to the ear, \(session.outputNumberOfChannels) of \(session.maximumOutputNumberOfChannels) channels out")
    }
}

/// Hands the channels to iOS as they are. It places them around the head, follows the head, and uses the shape of the ears if they were scanned.
///
/// iOS takes sound with a time on it, and the time is when it reaches the ear. So every piece has to be there earlier by the way to the ear,
/// which is long with Bluetooth, and by a little more for iOS's own work.
private final class SystemSurround: @unchecked Sendable {
    private let renderer = AVSampleBufferAudioRenderer(), clock = AVSampleBufferRenderSynchronizer()
    private let queue = DispatchQueue(label: "Surround by iOS", qos: .userInteractive)
    private let ring: SoundRing, rate: Int, channels: Int, latency: Double, format: CMAudioFormatDescription?, refused: () -> Void
    private let order: [Int]
    private var timer: DispatchSourceTimer?, flushed: NSObjectProtocol?
    /// The first frame that hasn't been handed over yet, counted from the clock's zero.
    private var next = 0, late = 0
    private var ahead = 0.04
    private static let piece = 240
    private let apart: UnsafeMutablePointer<Float>, together: UnsafeMutablePointer<Float>

    var volume: Float { get { renderer.volume } set { renderer.volume = newValue } }
    /// Someone who hears gaps can turn up *Sound cushion*, and it helps here as well.
    var cushion: Double { get { queue.sync { ahead - 0.01 } } set { queue.async { [self] in ahead = newValue + 0.01 } } }

    /// `refused` is called on the main thread.
    init(_ ring: SoundRing, rate: Int, channels: Int, latency: Double, refused: @escaping () -> Void) {
        self.ring = ring; self.rate = rate; self.channels = channels; self.latency = latency; self.refused = refused
        // The engine's order is left, right, centre, bass, back pair, side pair. The usual order for 7.1 has the sides first.
        order = channels == 8 ? [0, 1, 2, 3, 6, 7, 4, 5] : Array(0..<channels)
        apart = .allocate(capacity: Self.piece * channels); together = .allocate(capacity: Self.piece * channels)
        let bytes = UInt32(channels * MemoryLayout<Float>.size)
        var kind = AudioStreamBasicDescription(mSampleRate: Double(rate), mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                                               mBytesPerPacket: bytes, mFramesPerPacket: 1, mBytesPerFrame: bytes, mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 32, mReserved: 0)
        var layout = AudioChannelLayout()
        layout.mChannelLayoutTag = channels == 8 ? kAudioChannelLayoutTag_MPEG_7_1_C : kAudioChannelLayoutTag_MPEG_5_1_A
        var made: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &kind, layoutSize: MemoryLayout<AudioChannelLayout>.size, layout: &layout, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &made)
        format = made
    }

    deinit { apart.deallocate(); together.deallocate() }

    func start() {
        guard format != nil else { DispatchQueue.main.async(execute: refused); return }
        renderer.allowedAudioSpatializationFormats = .multichannel
        clock.delaysRateChangeUntilHasSufficientMediaData = false
        clock.addRenderer(renderer)
        // iOS throws away what it has when something about the headphones changes. Then go on from the present.
        flushed = NotificationCenter.default.addObserver(forName: .AVSampleBufferAudioRendererWasFlushedAutomatically, object: renderer, queue: nil) { [weak self] _ in
            self?.queue.async { self?.next = 0 }
        }
        clock.setRate(1, time: .zero)
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(5), leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in self?.fill() }
        self.timer = timer
        timer.resume()
    }

    func stop() {
        timer?.cancel(); timer = nil
        flushed.map(NotificationCenter.default.removeObserver); flushed = nil
        queue.sync { if late > 1 { Log.shared.add("Sound: iOS had to wait \(late - 1) times") } }
        clock.setRate(0, time: clock.currentTime())
        renderer.flush()
    }

    private func fill() {
        if renderer.status == .failed {
            Log.shared.add("Sound: iOS didn't take the channels. \(renderer.error?.localizedDescription ?? "")")
            timer?.cancel()
            DispatchQueue.main.async(execute: refused)
            return
        }
        let now = clock.currentTime().seconds
        guard now.isFinite else { return }
        if Double(next) / Double(rate) < now { next = Int((now + latency) * Double(rate)); late += 1 }
        while Double(next) / Double(rate) < now + latency + ahead { hand() }
    }

    private func hand() {
        let frames = Self.piece
        ring.read(into: (0..<channels).map { apart + $0 * frames }, frames: frames)
        for (to, from) in order.enumerated() { for i in 0..<frames { together[i * channels + to] = apart[from * frames + i] } }
        let bytes = frames * channels * MemoryLayout<Float>.size
        var block: CMBlockBuffer?, sample: CMSampleBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: bytes, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        guard let block, let format else { return }
        CMBlockBufferReplaceDataBytes(with: together, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes)
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: frames, presentationTimeStamp: CMTime(value: CMTimeValue(next), timescale: CMTimeScale(rate)), packetDescriptions: nil, sampleBufferOut: &sample)
        next += frames
        if let sample { renderer.enqueue(sample) }
    }
}
