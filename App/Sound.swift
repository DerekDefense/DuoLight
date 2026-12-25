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
            let source = AVAudioSourceNode(format: format) { _, _, count, list in ring.read(into: UnsafeMutableAudioBufferListPointer(list).compactMap { $0.mData?.assumingMemoryBound(to: Float.self) }, frames: Int(count)); return noErr }
            engine.attach(source)
            engine.connect(source, to: engine.mainMixerNode, format: format)
        case .speakers:
            try? session.setPreferredOutputNumberOfChannels(channels)
            // The engine's order is left, right, centre, bass, back pair, side pair, the same as this layout's.
            let layout = AVAudioChannelLayout(layoutTag: channels == 8 ? kAudioChannelLayoutTag_WAVE_7_1 : kAudioChannelLayoutTag_WAVE_5_1_B)!
            let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channelLayout: layout), ring = ring
            let source = AVAudioSourceNode(format: format) { _, _, count, list in ring.read(into: UnsafeMutableAudioBufferListPointer(list).compactMap { $0.mData?.assumingMemoryBound(to: Float.self) }, frames: Int(count)); return noErr }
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
                let source = AVAudioSourceNode(format: plain) { _, _, count, list in if let out = list.pointee.mBuffers.mData { ring.read(channel: channel, into: out.assumingMemoryBound(to: Float.self), frames: Int(count)) }; return noErr }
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
