import CEngine
import Foundation

/// One frame as it came from the PC, ready for a decoder. It owns its bytes.
public final class EncodedFrame: @unchecked Sendable {
    public let number: Int
    public let isKey: Bool
    /// VPS, SPS and PPS for HEVC, SPS and PPS for H.264, only on key frames.
    public let parameterSets: [[UInt8]]
    public let data: UnsafeMutableRawPointer
    public let length: Int
    public let hdr: Bool
    /// Microseconds on the engine's clock (`GameStream.now`).
    public let firstPacket: UInt64, lastPacket: UInt64
    /// How long the PC took to capture and encode it, when it says so.
    public let pcMilliseconds: Double?
    /// The PC's own clock for the frame, 90,000 to the second.
    public let stamp: UInt32
    /// Bytes as received, headers included.
    public let wireBytes: Int

    init(_ unit: DECODE_UNIT, codec: Codec) {
        number = Int(unit.frameNumber)
        isKey = unit.frameType == FRAME_TYPE_IDR
        hdr = unit.hdrActive
        firstPacket = unit.receiveTimeUs
        lastPacket = unit.enqueueTimeUs
        pcMilliseconds = unit.frameHostProcessingLatency == 0 ? nil : Double(unit.frameHostProcessingLatency) / 10
        stamp = unit.rtpTimestamp
        wireBytes = Int(unit.fullLength)

        var sets: [[UInt8]] = [], entry = unit.bufferList, total = 0
        let whole = UnsafeMutableRawPointer.allocate(byteCount: Int(unit.fullLength), alignment: 16)
        while let e = entry {
            let part = UnsafeRawBufferPointer(start: e.pointee.data, count: Int(e.pointee.length))
            if e.pointee.bufferType == BUFFER_TYPE_PICDATA {
                memcpy(whole + total, part.baseAddress!, part.count)
                total += part.count
            } else {
                let start = part.firstIndex(of: 1).map { $0 + 1 } ?? 0
                sets.append([UInt8](part[start...]))
            }
            entry = e.pointee.next
        }
        parameterSets = sets
        if codec == .hevc || codec == .h264 {
            data = UnsafeMutableRawPointer.allocate(byteCount: total + total / 3 + 4, alignment: 16)
            length = duo_start_codes_to_lengths(whole.assumingMemoryBound(to: UInt8.self), total, data.assumingMemoryBound(to: UInt8.self))
            whole.deallocate()
        } else {
            data = whole
            length = total
        }
    }

    deinit { data.deallocate() }
}

/// Where the video goes. Called on the engine's video thread.
public protocol PictureSink: AnyObject {
    func start(codec: Codec, tenBit: Bool, fullColour: Bool, size: Size, fps: Int) -> Bool
    /// Returns false when the decoder needs a fresh key frame.
    func take(_ frame: EncodedFrame) -> Bool
    func stop()
}

/// Where the sound goes. Called on the engine's audio thread, with interleaved floats.
public protocol SoundSink: AnyObject {
    func start(rate: Int, channels: Int) -> Bool
    func take(_ samples: UnsafePointer<Float>, frames: Int)
    func stop()
}

/// What the game asks of a controller. Called on engine threads.
public protocol ControllerSink: AnyObject {
    func rumble(_ player: Int, low: Double, high: Double)
    func rumbleTriggers(_ player: Int, left: Double, right: Double)
    func motion(_ player: Int, gyro: Bool, hertz: Int)
    func light(_ player: Int, red: Double, green: Double, blue: Double)
    /// A DualSense trigger effect: its number and ten bytes, or nil for a side that doesn't change.
    func triggers(_ player: Int, left: (UInt8, [UInt8])?, right: (UInt8, [UInt8])?)
}

public enum StreamEvent: Sendable {
    case step(String)
    case playing
    case poorConnection(Bool)
    case hdr(Bool)
    case ended(StreamEnd)
}

public enum StreamEnd: Error, Equatable, Sendable {
    case asked, pcEnded
    case failed(String)
    public var message: String {
        switch self { case .asked: "Stopped."; case .pcEnded: "The game was closed on the PC."; case .failed(let why): why }
    }
}

/// One running stream. The engine allows one at a time, so starting waits for the last one to finish.
public final class GameStream: @unchecked Sendable {
    /// Taken from start to finish of a stream. Not a lock, because the end may come from another thread than the start.
    fileprivate static let gate = DispatchSemaphore(value: 1)
    fileprivate static var current: GameStream?

    public let plan: Plan
    public let figures = Figures()
    let picture: PictureSink, sound: SoundSink
    weak var controller: ControllerSink?
    let events: @Sendable (StreamEvent) -> Void
    fileprivate var codec = Codec.hevc
    fileprivate var opus: OpaquePointer?
    fileprivate var pcm: [Float] = [], channels = 2
    private let lock = NSLock()
    private var stopping = false, running = false, finished = false
    fileprivate var failedStep: (Int32, Int32)?
    /// Ends whatever is being asked of the PC while the stream starts.
    public let stopper = Stopper()

    public static var now: UInt64 { LiGetMicroseconds() }

    public init(plan: Plan, picture: PictureSink, sound: SoundSink, controller: ControllerSink?, events: @escaping @Sendable (StreamEvent) -> Void) {
        self.plan = plan; self.picture = picture; self.sound = sound; self.controller = controller; self.events = events
    }

    /// Whether the PC has started the game for this stream. Until then nothing about the picture can be to blame.
    public private(set) var launched: Bool { get { launchLock.withLock { hasLaunched } } set { launchLock.withLock { hasLaunched = newValue } } }
    private let launchLock = NSLock()
    private var hasLaunched = false

    enum Way: Equatable { case launch, resume, close(Int), ask(Int) }
    /// The one rule about a game that is in the way: it is closed only with a yes for exactly that game.
    static func way(to game: Int, running: Int?, closing: Int?) -> Way {
        guard let running else { return .launch }
        return running == game ? .resume : running == closing ? .close(running) : .ask(running)
    }

    /// Launches or resumes `game`, then connects. Blocks for a second or two. `stop()` from elsewhere ends it early.
    ///
    /// `closing` is the game the player has just agreed to close, and counts for this start alone. If another one is running,
    /// nothing is touched, and `PCError.otherGame` says which it is.
    public func start(_ client: PCClient, info: PCInfo, game: Game, closing: Int? = nil) throws {
        GameStream.gate.wait()
        var held = true
        defer { if held { GameStream.gate.signal() } }
        guard !isStopping else { throw StreamEnd.asked }

        var secure = client
        secure.securePort = info.securePort
        secure.stopper = stopper
        var key = [UInt8](repeating: 0, count: 16), iv = [UInt8](repeating: 0, count: 4)
        guard duo_random(&key, 16), duo_random(&iv, 4) else { throw StreamEnd.failed("Couldn't make a key for the connection.") }
        let audio: Int32 = switch plan.channels { case 8: 0x63F << 16 | 8 << 8 | 0xCA; case 6: 0x3F << 16 | 6 << 8 | 0xCA; default: 0x3 << 16 | 2 << 8 | 0xCA }
        let ivNumber = Int32(bitPattern: iv.reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
        var query: [(String, String)] = [
            ("appid", "\(game.id)"), ("mode", "\(plan.size.width)x\(plan.size.height)x\(plan.fps)"), ("additionalStates", "1"), ("sops", "1"),
            ("rikey", key.map { String(format: "%02X", $0) }.joined()), ("rikeyid", "\(ivNumber)"),
            ("localAudioPlayMode", plan.soundOnPC ? "1" : "0"),
            ("surroundAudioInfo", "\((audio >> 16 & 0xffff) << 16 | (audio >> 8 & 0xff))"),
            ("remoteControllersBitmap", "1"), ("gcmap", "1"), ("gcpersist", "1"),
        ]
        if plan.hdr {
            query += [("hdrMode", "1"), ("clientHdrCapVersion", "0"), ("clientHdrCapSupportedFlagsInUint32", "0"),
                      ("clientHdrCapMetaDataId", "NV_STATIC_METADATA_TYPE_1"), ("clientHdrCapDisplayData", "0x0x0x0x0x0x0x0x0x0x0")]
        }
        for part in String(cString: LiGetLaunchUrlQueryParameters()).split(separator: "&") {
            let pair = part.split(separator: "=", maxSplits: 1)
            if pair.count == 2 { query.append((String(pair[0]), String(pair[1]))) }
        }

        let way = Self.way(to: game.id, running: info.runningGame, closing: closing)
        switch way {
        case .ask(let other): throw PCError.otherGame(other)
        case .close(let other):
            events(.step("Making room"))
            try secure.close(other)
        case .launch, .resume: break
        }
        events(.step(way == .resume ? "Going back to \(game.name)" : "Starting \(game.name)"))
        let answer: XML
        do { answer = try secure.ask(way == .resume ? "/resume" : "/launch", query, timeout: 60000) }
        catch PCError.refused(let why) {
            // The PC starts nothing while something runs, and that may have begun a moment ago.
            guard way != .resume, let now = (try? secure.running()) ?? nil else { throw PCError.refused(why) }
            guard now == game.id else { throw PCError.otherGame(now) }
            answer = try secure.ask("/resume", query, timeout: 60000)
        }
        guard answer["sessionUrl0"] != nil || answer["gamesession"] == "1" || answer["resume"] == "1" else {
            throw StreamEnd.failed("The PC didn't start the game.")
        }
        launched = true

        var config = STREAM_CONFIGURATION()
        LiInitializeStreamConfiguration(&config)
        config.width = Int32(plan.size.width)
        config.height = Int32(plan.size.height)
        config.fps = Int32(plan.fps)
        config.bitrate = Int32(plan.megabits * 1000)
        config.packetSize = 1392
        config.streamingRemotely = STREAM_CFG_LOCAL
        config.audioConfiguration = audio
        config.supportedVideoFormats = plan.formats
        config.clientRefreshRateX100 = Int32(plan.fps * 100)
        config.colorSpace = plan.hdr ? COLORSPACE_REC_2020 : COLORSPACE_REC_709
        config.colorRange = COLOR_RANGE_LIMITED
        config.encryptionFlags = plan.encryptPicture ? Int32(bitPattern: UInt32.max) : ENCFLG_NONE
        withUnsafeMutableBytes(of: &config.remoteInputAesKey) { $0.copyBytes(from: key) }
        withUnsafeMutableBytes(of: &config.remoteInputAesIv) { $0.copyBytes(from: iv) }

        GameStream.current = self
        var server = SERVER_INFORMATION()
        LiInitializeServerInformation(&server)
        let strings = [secure.pc.address, info.version, info.gfeVersion, answer["sessionUrl0"] ?? ""].map { strdup($0)! }
        defer { strings.forEach { free($0) } }
        server.address = UnsafePointer(strings[0])
        server.serverInfoAppVersion = UnsafePointer(strings[1])
        server.serverInfoGfeVersion = info.gfeVersion.isEmpty ? nil : UnsafePointer(strings[2])
        server.rtspSessionUrl = answer["sessionUrl0"] == nil ? nil : UnsafePointer(strings[3])
        server.serverCodecModeSupport = info.codecs

        var listener = Self.listener, video = Self.video, audioCalls = Self.audio
        let error = LiStartConnection(&server, &config, &listener, &video, &audioCalls, nil, 0, nil, 0)
        guard error == 0 else {
            GameStream.current = nil
            if isStopping { throw StreamEnd.asked }
            let step = failedStep.map { String(cString: LiGetStageName($0.0)) } ?? "connecting"
            throw StreamEnd.failed("Connecting stopped at “\(step)” (\(error)). If this keeps happening, a firewall on the PC may be blocking it.")
        }
        lock.withLock { self.running = true }
        held = false
        if isStopping { stop() } else { events(.playing) }
    }

    var isStopping: Bool { lock.withLock { stopping } }

    /// Breaks off a stream that is still starting, from any thread and at once. `stop()` must follow, for one that already runs.
    public func cancel() {
        let starting = lock.withLock { stopping = true; return !running && !finished }
        stopper.stop()
        if starting, GameStream.current === self { LiInterruptConnection() }
    }

    /// Ends the stream. The game keeps running on the PC. Blocks until the engine has let go.
    public func stop() {
        cancel()
        let wasRunning = lock.withLock { () -> Bool in
            defer { if running { running = false; finished = true } }
            return running
        }
        if wasRunning {
            LiStopConnection()
            GameStream.current = nil
            GameStream.gate.signal()
        }
    }

    public func askForKeyFrame() { LiRequestIdrFrame() }

    /// Round trip to the PC in milliseconds.
    public var roundTrip: Double? {
        var time: UInt32 = 0, spread: UInt32 = 0
        return LiGetEstimatedRttInfo(&time, &spread) ? Double(time) : nil
    }

    /// Pieces of the picture that went missing on the way and were rebuilt from the extra data.
    public var repaired: (pieces: Int, of: Int) {
        var s = RTP_VIDEO_STATS()
        LiGetRTPVideoStats(&s)
        return (Int(s.packetCountFecRecovered), Int(s.packetCountVideo))
    }

    /// How bright the PC says its picture can get, in nits.
    public var brightest: (peak: Float, darkest: Float)? {
        var data = SS_HDR_METADATA()
        guard LiGetHdrMetadata(&data), data.maxDisplayLuminance > 0 else { return nil }
        return (Float(data.maxDisplayLuminance), Float(data.minDisplayLuminance) / 10000)
    }

    /// Sends the engine's own words to the log, for reports.
    public static func startLogging() { duo_set_log { if let line = $0 { Log.shared.add(String(cString: line)) } } }

    // MARK: The engine's callbacks

    private static let listener: CONNECTION_LISTENER_CALLBACKS = {
        var c = CONNECTION_LISTENER_CALLBACKS()
        LiInitializeConnectionCallbacks(&c)
        c.stageStarting = { stage in
            guard let stream = GameStream.current else { return }
            // Broken off just before the engine began, which then doesn't know it yet.
            if stream.isStopping { LiInterruptConnection() } else { stream.events(.step(String(cString: LiGetStageName(stage)))) }
        }
        c.stageFailed = { stage, code in GameStream.current?.failedStep = (stage, code) }
        c.connectionTerminated = { code in
            guard let stream = GameStream.current, !stream.isStopping else { return }
            stream.events(.ended(code == ML_ERROR_GRACEFUL_TERMINATION ? .pcEnded : .failed(GameStream.words(for: code))))
        }
        c.connectionStatusUpdate = { GameStream.current?.events(.poorConnection($0 == CONN_STATUS_POOR)) }
        c.setHdrMode = { GameStream.current?.events(.hdr($0)) }
        c.rumble = { GameStream.current?.controller?.rumble(Int($0), low: Double($1) / 65535, high: Double($2) / 65535) }
        c.rumbleTriggers = { GameStream.current?.controller?.rumbleTriggers(Int($0), left: Double($1) / 65535, right: Double($2) / 65535) }
        c.setMotionEventState = { GameStream.current?.controller?.motion(Int($0), gyro: $1 == UInt8(LI_MOTION_TYPE_GYRO), hertz: Int($2)) }
        c.setControllerLED = { GameStream.current?.controller?.light(Int($0), red: Double($1) / 255, green: Double($2) / 255, blue: Double($3) / 255) }
        c.setAdaptiveTriggers = { player, flags, typeLeft, typeRight, left, right in
            func side(_ flag: Int32, _ type: UInt8, _ bytes: UnsafeMutablePointer<UInt8>?) -> (UInt8, [UInt8])? {
                guard Int32(flags) & flag != 0, let bytes else { return nil }
                return (type, Array(UnsafeBufferPointer(start: bytes, count: Int(DS_EFFECT_PAYLOAD_SIZE))))
            }
            GameStream.current?.controller?.triggers(Int(player), left: side(DS_EFFECT_LEFT_TRIGGER, typeLeft, left), right: side(DS_EFFECT_RIGHT_TRIGGER, typeRight, right))
        }
        return c
    }()

    static func words(for code: Int32) -> String {
        switch code {
        case ML_ERROR_NO_VIDEO_TRAFFIC: "No picture arrived. A firewall on the PC may be blocking UDP ports 47998 to 48000."
        case ML_ERROR_NO_VIDEO_FRAME: "The picture never arrived whole. The Wi-Fi may be too weak for this much detail."
        case ML_ERROR_UNEXPECTED_EARLY_TERMINATION: "The PC stopped before the first picture. Is its screen on and unlocked?"
        case ML_ERROR_PROTECTED_CONTENT: "The PC is showing something protected, which can't be sent."
        case ML_ERROR_FRAME_CONVERSION: "The PC couldn't convert its picture. Try with HDR off."
        default: "The connection was lost (\(code))."
        }
    }

    private static let video: DECODER_RENDERER_CALLBACKS = {
        var c = DECODER_RENDERER_CALLBACKS()
        LiInitializeVideoCallbacks(&c)
        c.setup = { format, width, height, fps, _, _ in
            guard let stream = GameStream.current else { return -1 }
            let (codec, ten, full) = Plan.describe(format: format)
            stream.codec = codec
            stream.figures.began(codec: codec, tenBit: ten, fullColour: full)
            return stream.picture.start(codec: codec, tenBit: ten, fullColour: full, size: Size(Int(width), Int(height)), fps: Int(fps)) ? 0 : -1
        }
        c.stop = { GameStream.current?.picture.stop() }
        c.submitDecodeUnit = { unit in
            guard let stream = GameStream.current, let unit else { return DR_OK }
            let frame = EncodedFrame(unit.pointee, codec: stream.codec)
            stream.figures.arrived(frame, codec: stream.codec)
            return stream.picture.take(frame) ? DR_OK : DR_NEED_IDR
        }
        c.capabilities = CAPABILITY_REFERENCE_FRAME_INVALIDATION_HEVC | CAPABILITY_REFERENCE_FRAME_INVALIDATION_AV1
        return c
    }()

    private static let audio: AUDIO_RENDERER_CALLBACKS = {
        var c = AUDIO_RENDERER_CALLBACKS()
        LiInitializeAudioCallbacks(&c)
        c.`init` = { _, opus, _, _ in
            guard let stream = GameStream.current, let o = opus?.pointee else { return -1 }
            stream.channels = Int(o.channelCount)
            stream.pcm = [Float](repeating: 0, count: 5760 * stream.channels)
            stream.opus = withUnsafeBytes(of: o.mapping) { duo_opus_new(o.sampleRate, o.channelCount, o.streams, o.coupledStreams, $0.bindMemory(to: UInt8.self).baseAddress) }
            stream.figures.sound(channels: stream.channels)
            return stream.opus != nil && stream.sound.start(rate: Int(o.sampleRate), channels: stream.channels) ? 0 : -1
        }
        c.stop = { GameStream.current?.sound.stop() }
        c.cleanup = {
            guard let stream = GameStream.current else { return }
            duo_opus_free(stream.opus)
            stream.opus = nil
        }
        c.decodeAndPlaySample = { data, length in
            guard let stream = GameStream.current, let opus = stream.opus else { return }
            let frames = data.map { $0.withMemoryRebound(to: UInt8.self, capacity: Int(length)) { duo_opus_decode(opus, $0, length, &stream.pcm, 5760) } }
                ?? duo_opus_decode(opus, nil, 0, &stream.pcm, 240)
            if frames > 0 { stream.pcm.withUnsafeBufferPointer { stream.sound.take($0.baseAddress!, frames: Int(frames)) } }
        }
        c.capabilities = CAPABILITY_SUPPORTS_ARBITRARY_AUDIO_DURATION
        return c
    }()
}
