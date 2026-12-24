import AVFoundation
import DuoCore

/// Plays the game's sound: straight to separate speakers where there are enough, around the head in headphones,
/// and mixed down to two channels otherwise.
final class SoundPlayer: SoundSink, @unchecked Sendable {
    enum Way: String { case stereo = "Stereo", headphones = "Surround in headphones", speakers = "Separate speakers" }

    private var engine = AVAudioEngine()
    private let ring = SoundRing()
    private let lock = NSLock()
    private var channels = 2, rate = 48000
    private var observers: [NSObjectProtocol] = []
    private(set) var way = Way.stereo
    var volume: Float = 1 { didSet { engine.mainMixerNode.outputVolume = volume } }
    var cushion: Double = 30 { didSet { ring.set(cushion: Int(cushion / 1000 * Double(rate))) } }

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
            rebuild()
            for name in [AVAudioSession.routeChangeNotification, .AVAudioEngineConfigurationChange] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.rebuild() })
            }
        }
        return true
    }

    func take(_ samples: UnsafePointer<Float>, frames: Int) { ring.write(samples, frames: frames) }

    func stop() {
        DispatchQueue.main.async { [self] in
            observers.forEach { NotificationCenter.default.removeObserver($0) }
            observers = []
            engine.stop()
        }
    }

    /// Made again whenever headphones or speakers come and go.
    private func rebuild() {
        engine.stop()
        engine = AVAudioEngine()
        let session = AVAudioSession.sharedInstance(), ports = session.currentRoute.outputs.map(\.portType)
        let inEars = ports.contains { [.headphones, .bluetoothA2DP, .bluetoothLE, .usbAudio].contains($0) }
        if channels > 2, session.maximumOutputNumberOfChannels >= channels { way = .speakers }
        else if channels > 2, inEars { way = .headphones }
        else { way = .stereo }

        ring.wanted(mixDown: way == .stereo && channels > 2)
        let plain = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 1)!
        switch way {
        case .stereo:
            let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 2)!, ring = ring
            let source = AVAudioSourceNode(format: format) { _, _, count, list in ring.read(into: UnsafeMutableAudioBufferListPointer(list), frames: Int(count)); return noErr }
            engine.attach(source)
            engine.connect(source, to: engine.mainMixerNode, format: format)
        case .speakers:
            try? session.setPreferredOutputNumberOfChannels(channels)
            // The engine's order is left, right, centre, bass, back pair, side pair, the same as this layout's.
            let layout = AVAudioChannelLayout(layoutTag: channels == 8 ? kAudioChannelLayoutTag_WAVE_7_1 : kAudioChannelLayoutTag_WAVE_5_1_B)!
            let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channelLayout: layout), ring = ring
            let source = AVAudioSourceNode(format: format) { _, _, count, list in ring.read(into: UnsafeMutableAudioBufferListPointer(list), frames: Int(count)); return noErr }
            engine.attach(source)
            engine.connect(source, to: engine.outputNode, format: format)
        case .headphones:
            let room = AVAudioEnvironmentNode()
            engine.attach(room)
            room.renderingAlgorithm = .HRTFHQ
            room.distanceAttenuationParameters.rolloffFactor = 0
            engine.connect(room, to: engine.mainMixerNode, format: AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 2)!)
            // Where each speaker of a real room would stand, in degrees from straight ahead.
            let places: [Float?] = channels == 8 ? [-30, 30, 0, nil, -150, 150, -90, 90] : [-30, 30, 0, nil, -110, 110]
            for (channel, angle) in places.enumerated() {
                let ring = ring
                let source = AVAudioSourceNode(format: plain) { _, _, count, list in ring.read(channel: channel, into: UnsafeMutableAudioBufferListPointer(list), frames: Int(count)); return noErr }
                engine.attach(source)
                if let angle {
                    source.renderingAlgorithm = .HRTFHQ
                    source.position = AVAudio3DPoint(x: sin(angle * .pi / 180), y: 0, z: -cos(angle * .pi / 180))
                    engine.connect(source, to: room, format: plain)
                } else { engine.connect(source, to: engine.mainMixerNode, format: plain) }  // deep bass has no direction
            }
        }
        engine.mainMixerNode.outputVolume = volume
        engine.prepare()
        do { try engine.start() } catch { Log.shared.add("Sound: \(error.localizedDescription)") }
        Log.shared.add("Sound: \(channels) channels, \(way.rawValue.lowercased())")
    }
}

/// Holds a few milliseconds of sound between the network and the speakers.
final class SoundRing: @unchecked Sendable {
    private let lock = NSLock()
    private var data = [Float](repeating: 0, count: 48000 * 2), channels = 2, capacity = 48000
    private var written = 0, taken = 0, cushion = 1440, filling = true, mix = false
    /// Where each channel of the present round has read to, when every channel is its own source.
    private var perChannel = [Int](repeating: 0, count: 8)

    func reset(channels: Int, cushion: Int) {
        lock.withLock {
            self.channels = channels; self.cushion = cushion
            capacity = 48000; data = [Float](repeating: 0, count: capacity * channels)
            written = 0; taken = 0; filling = true; perChannel = [Int](repeating: 0, count: 8)
        }
    }
    func set(cushion: Int) { lock.withLock { self.cushion = cushion; filling = true } }
    func wanted(mixDown: Bool) { lock.withLock { mix = mixDown; filling = true } }

    func write(_ samples: UnsafePointer<Float>, frames: Int) {
        lock.withLock {
            for i in 0..<frames {
                let at = (written + i) % capacity * channels
                for c in 0..<channels { data[at + c] = samples[i * channels + c] }
            }
            written += frames
            // The PC's clock and this one differ slightly. When too much has piled up, catch up in one small step.
            if written - taken > cushion * 2 + 960 { taken = written - cushion; perChannel = perChannel.map { max($0, taken) } }
        }
    }

    private func ready(_ from: Int, _ frames: Int) -> Bool {
        if filling, written - from >= cushion { filling = false }
        if !filling, written - from < frames { filling = true }
        return !filling
    }

    func read(into list: UnsafeMutableAudioBufferListPointer, frames: Int) {
        lock.withLock {
            guard ready(taken, frames) else { for b in list { memset(b.mData, 0, Int(b.mDataByteSize)) }; return }
            let out = list.map { $0.mData!.assumingMemoryBound(to: Float.self) }
            for i in 0..<frames {
                let at = (taken + i) % capacity * channels
                if mix {
                    // Standard proportions: centre and surrounds 3 dB down, scaled so nothing clips.
                    var l = data[at] + 0.707 * data[at + 2] + 0.5 * data[at + 3] + 0.707 * data[at + 4]
                    var r = data[at + 1] + 0.707 * data[at + 2] + 0.5 * data[at + 3] + 0.707 * data[at + 5]
                    if channels == 8 { l += 0.707 * data[at + 6]; r += 0.707 * data[at + 7] }
                    out[0][i] = max(-1, min(1, l * 0.5)); out[1][i] = max(-1, min(1, r * 0.5))
                } else { for c in 0..<min(out.count, channels) { out[c][i] = data[at + c] } }
            }
            taken += frames
        }
    }

    func read(channel: Int, into list: UnsafeMutableAudioBufferListPointer, frames: Int) {
        lock.withLock {
            guard let out = list.first?.mData?.assumingMemoryBound(to: Float.self) else { return }
            let from = max(perChannel[channel], taken)
            // The first channel to ask decides for all, so they never drift apart.
            if channel == 0 { _ = ready(from, frames) }
            guard !filling, written - from >= frames else { memset(out, 0, frames * 4); return }
            for i in 0..<frames { out[i] = data[(from + i) % capacity * channels + channel] }
            perChannel[channel] = from + frames
            if channel == channels - 1 { taken = perChannel[0..<channels].min() ?? taken }
        }
    }
}
