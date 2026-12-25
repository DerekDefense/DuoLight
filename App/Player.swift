import DuoCore
import Observation
import SwiftUI
import UIKit
import VideoToolbox

/// Runs the game: starts it, follows the screen it is on, applies changes, and picks it up again when something goes wrong.
@MainActor @Observable
final class Player {
    enum Phase: Equatable {
        case idle, starting(String), playing
        /// The last picture stays up while something is being changed or found again.
        case holding(String)
        case failed(String)
        /// Another game runs on the PC. Nothing happens until the player says what is to become of it.
        case asking(RunningGame)
        var isUp: Bool { switch self { case .playing, .holding: true; default: false } }
    }

    private(set) var phase = Phase.idle
    private(set) var pc: PC?
    private(set) var game: Game?
    private(set) var plan: Plan?
    private(set) var figures = Figures.Reading()
    private(set) var shine: ShineStatus?
    private(set) var screen = Screen.inner
    private(set) var poor = false
    /// Playing the picture built into the app instead of a PC's.
    private(set) var sample = false
    var setups: Setups { didSet { if setups != oldValue { Saved.write(setups, "setups") } } }

    @ObservationIgnored let pictures = PictureQueue()
    @ObservationIgnored let drawing = Drawing()
    @ObservationIgnored let sound = SoundPlayer()
    let pads: Controllers

    @ObservationIgnored private let engine = DispatchQueue(label: "Stream", qos: .userInitiated)
    @ObservationIgnored private var stream: GameStream?
    @ObservationIgnored private var client: PCClient?
    @ObservationIgnored private var info = PCInfo()
    @ObservationIgnored private var ability = Ability()
    @ObservationIgnored private var turn = 0              // which stream the present one is; older ones' news is ignored
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var clock: Task<Void, Never>?
    @ObservationIgnored private var demo: SamplePlayer?
    @ObservationIgnored private var rescue = Rescue()
    /// A new game waits until its view has said which screen it is on. Only then is it known what to ask the PC for.
    @ObservationIgnored private var awaitingScreen = false
    @ObservationIgnored private var paused = false
    /// The game the player has just agreed to close. The next start takes it, and nothing keeps it.
    @ObservationIgnored private var agreed: Int?

    init(pads: Controllers) {
        self.pads = pads
        setups = Saved.read("setups") ?? Setups()
        ability.av1 = VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1)
        ability.hevcFullColour = Probe.canDecodeFullColour
        ability.pyrowave = PyroDecoder.isSupported
    }

    var gameKey: String? { game?.name }
    var setup: Setup { setups.setup(for: screen, game: gameKey) }
    var pcName: String { pc?.name ?? "" }
    var hasShine: Bool { info.duoShine != nil }

    /// Where the lens looks. Each game has its map, or whatever it is, in a place of its own, so each remembers it.
    var lens: SIMD4<Float> {
        get {
            if let key = gameKey, let a = lenses[key], a.count == 4 { return SIMD4(a[0], a[1], a[2], a[3]) }
            return sample ? [0, 0.065, 0.29, 0.25] : [0.62, 0.05, 0.33, 0.33]
        }
        set { if let key = gameKey { lenses[key] = [newValue.x, newValue.y, newValue.z, newValue.w]; Saved.write(lenses, "lenses") } }
    }
    @ObservationIgnored private lazy var lenses: [String: [Float]] = Saved.read("lenses") ?? [:]

    /// Why something isn't as asked: known before the stream began, or seen in what really arrives.
    func why(_ knob: Knob) -> String? {
        if let note = plan?.notes[knob] { return note }
        guard !sample, let plan, let picture = figures.picture else { return nil }
        switch knob {
        case .hdr where plan.hdr && !picture.hdr:
            return shine?.stream?.capture == "gamescope" ? "The PC sends SDR. In Gaming Mode, turn on “A screen for your device” in DuoShine's panel. The game needs HDR on too."
                : "The PC sends SDR. Turn on HDR for its screen, and in the game."
        case .fullColour where plan.fullColour && !picture.fullColour: return "The PC sends 4:2:0 all the same."
        case .tenBit where plan.tenBit && picture.bits < 10: return "The PC sends 8-bit all the same."
        case .sharpness where picture.width < plan.size.width - 2 || picture.height < plan.size.height - 2:
            return "The PC sends \(picture.width) × \(picture.height). Its own screen may be smaller than this one."
        default: return nil
        }
    }
    var device: Ability { ability }

    // MARK: Starting and stopping

    func play(_ game: Game, on pc: PC, info: PCInfo, identity: Identity, closing: Int?) {
        stop()
        self.pc = pc; self.game = game; self.info = info
        client = PCClient(pc, identity, securePort: info.securePort)
        rescue = Rescue(); paused = false; sample = false; agreed = closing
        phase = .starting("Starting \(game.name)")
        pictures.clear()
        applyLocal()
        awaitingScreen = true
        begin(after: 2)     // in case it never says
    }

    /// Plays the built-in picture, so everything local can be tuned without a PC.
    func playSample() {
        stop()
        sample = true; pc = nil; game = nil; info = PCInfo(); shine = nil
        pictures.clear()
        applyLocal()
        let figures = Figures()
        pictures.begin(fps: 60, style: setup.choice(.pacing) == "soonest" ? .soonest : .even, figures: figures)
        guard let demo = SamplePlayer(pictures: pictures, figures: figures) else { phase = .failed("The sample picture is missing."); return }
        self.demo = demo
        demo.start()
        phase = .playing
        watch(figures, nil)
    }

    func stop() {
        turn += 1
        agreed = nil
        pending?.cancel(); pending = nil; clock?.cancel(); awaitingScreen = false
        figures = Figures.Reading()
        demo?.stop(); demo = nil
        pads.playing = false
        pads.feedback.silence()
        end(stream)
        stream = nil; shine = nil; plan = nil; sample = false; poor = false
        phase = .idle
        UIApplication.shared.isIdleTimerDisabled = false
    }

    /// The player's yes, for the game they were asked about.
    func closeAndPlay() {
        guard case .asking(let other) = phase else { return }
        rescue = Rescue(); phase = .starting("Making room")
        agreed = other.id
        begin()
    }

    /// The app left the screen. The game waits on the PC.
    func pause() {
        guard !sample, !paused, phase.isUp || isStarting else { return }
        paused = true
        drop("Picking up where you left off")
    }
    private var isStarting: Bool { if case .starting = phase { true } else { false } }
    func resume() { if paused { paused = false; begin() } }

    /// Breaks it off at once, and tidies up behind it in its turn.
    private func end(_ stream: GameStream?) {
        guard let stream else { return }
        stream.cancel()
        engine.async { stream.stop() }
    }

    private func begin(after seconds: Double) {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            self.pending = nil
            self.begin()
        }
    }

    private func drop(_ words: String) {
        turn += 1
        agreed = nil
        pending?.cancel(); pending = nil; clock?.cancel()
        pads.playing = false
        end(stream)
        stream = nil
        phase = .holding(words)
    }

    private func makePlan() -> Plan {
        rescue.plan(setup, ability: ability, pc: info)
    }

    private func begin() {
        guard let client, let game else { return }
        turn += 1
        awaitingScreen = false
        clock?.cancel()
        figures = Figures.Reading()      // an earlier stream's figures say nothing about this one
        let turn = turn, plan = makePlan(), old = stream, closing = agreed
        agreed = nil
        self.plan = plan
        UIApplication.shared.isIdleTimerDisabled = true
        Log.shared.add("Asking for \(plan.codec.name) \(plan.size.text) \(plan.fps) fps \(plan.megabits) Mbps, \(plan.hdr ? "HDR" : "SDR") \(plan.tenBit ? 10 : 8)-bit \(plan.fullColour ? "4:4:4" : "4:2:0"), \(plan.channels) channels")
        if Staging.isOn { print("ASKING \(plan.codec.name) \(plan.size.text) \(plan.fps) fps \(plan.megabits) Mbps for \(screen.rawValue)") }
        for (knob, note) in plan.notes { Log.shared.add("Gave way on \(knob.rawValue): \(note)") }

        let holder = FigureHolder()
        let decoder = VideoDecoder(queue: pictures) { holder.figures }
        let stream = GameStream(plan: plan, picture: decoder, sound: sound, controller: pads.feedback) { [weak self] event in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.hear(event, turn) } }
        }
        holder.figures = stream.figures
        self.stream = stream
        pictures.begin(fps: plan.fps, style: setup.choice(.pacing) == "soonest" ? .soonest : .even, figures: stream.figures)
        old?.cancel()
        engine.async { [weak self] in
            old?.stop()
            var client = client
            client.stopper = stream.stopper
            var info = PCInfo()
            do {
                // Ask again: the PC may have started or ended a game since.
                info = try client.info()
                guard info.paired else { throw PCError.notPaired }
                client.securePort = info.securePort
                try stream.start(client, info: info, game: game, closing: closing)
                DispatchQueue.main.async { [info] in MainActor.assumeIsolated { if self?.turn == turn { self?.info = info } } }
            } catch PCError.otherGame(let id) {
                let other = RunningGame(id, games: (try? client.games()) ?? [], pc: info)
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.inTheWay(other, turn) } }
            } catch {
                let words = (error as? PCError)?.message ?? (error as? StreamEnd)?.message ?? error.localizedDescription
                let reached = stream.launched
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.failed(words, turn, reached: reached, final: (error as? PCError) == .notPaired || (error as? PCError) == .stranger) } }
            }
        }
    }

    private func hear(_ event: StreamEvent, _ turn: Int) {
        guard turn == self.turn else { return }
        switch event {
        case .step(let words): if case .starting = phase { phase = .starting(words.prefix(1).uppercased() + words.dropFirst()) }
        case .playing:
            phase = .playing
            pads.playing = true
            pads.use(setup)
            pads.announce()
            if let stream { watch(stream.figures, stream) }
            askShine()
            changed(after: 0.1)     // the screen may have changed while it started
        case .poorConnection(let is_): poor = is_
        case .hdr(let on):
            if on, let bright = stream?.brightest { var d = drawing.now; d.brightest = bright.peak; d.darkest = bright.darkest; drawing.now = d }
        case .ended(.pcEnded): stop()
        case .ended(let end): failed(end.message, turn, reached: true, final: false)
        }
    }

    private func failed(_ words: String, _ turn: Int, reached: Bool, final: Bool) {
        guard turn == self.turn, let plan, phase != .idle else { return }
        Log.shared.add("Stream failed: \(words)")
        pads.playing = false
        clock?.cancel()
        let sawPicture = (stream?.figures.read(now: GameStream.now, roundTrip: nil).decodedFrames ?? 0) > 0
        switch rescue.next(after: plan, sawPicture: sawPicture, reached: reached, final: final) {
        case .less(let words): retry(words, after: 0)
        case .again(let words, let seconds): retry(words, after: seconds)
        case .giveUp:
            end(stream)
            stream = nil
            phase = .failed(words)
        }
    }

    /// Every start that meets another game ends here, whatever began it.
    private func inTheWay(_ other: RunningGame, _ turn: Int) {
        guard turn == self.turn, phase != .idle else { return }
        Log.shared.add("Another game is running, so the player is asked")
        end(stream)
        stream = nil
        phase = .asking(other)
    }
    /// For a picture of the question.
    func ask(about other: RunningGame, before game: Game, on pc: PC) { self.pc = pc; self.game = game; phase = .asking(other) }

    private func retry(_ words: String, after seconds: Double) {
        phase = pictures.latest == nil ? .starting(words) : .holding(words)
        begin(after: seconds)
    }

    func tryAgain() { guard client != nil else { return }; rescue = Rescue(); phase = .starting("Trying again"); begin() }

    // MARK: The screen

    /// Called when the game's view changes: another screen, a fold, another size.
    func shown(on screen: Screen, pixels: Size, hertz: Int, hdr: Bool) {
        let moved = screen != self.screen
        self.screen = screen
        if screen == .table, pixels.height > pixels.width {
            // Held like a book, the game has one upright half: as wide as that, in the screen's own shape.
            ability.pixels = Size(pixels.width, pixels.width * pixels.width / pixels.height)
        } else { ability.pixels = Size(max(pixels.width, pixels.height), min(pixels.width, pixels.height)) }
        ability.hertz = hertz; ability.hdr = hdr
        if moved { applyLocal() }
        if Staging.isOn { print("SCREEN \(screen.rawValue) \(pixels.text) at \(hertz) Hz, detail \(Int(setup.number(.megabits)))") }
        if awaitingScreen { begin(after: 0.2); return }
        changed(after: 0.7)   // a fold passes through many sizes
    }

    // MARK: Changing things

    func set(_ knob: Knob, to value: Setting, everywhere: Bool = false) {
        guard setup[knob] != value || everywhere else { return }
        rescue.chosen(knob)
        setups.set(knob, to: value, on: screen, game: everywhere ? nil : gameKey)
        applyLocal()
        if case .atOnce = Dials.info(knob).effect { return }
        // Keep the picture from before the first of several quick turns.
        if pending == nil || pending!.isCancelled { pictures.keep() }
        changed(after: hasShine ? 0.15 : 0.9)
    }

    func applyAgain() { applyLocal(); changed(after: 0.3) }

    private func applyLocal() {
        let setup = setup
        drawing.use(setup)
        sound.volume = Float(setup.number(.volume) / 100)
        sound.cushion = setup.number(.soundDelay)
        pictures.style = setup.choice(.pacing) == "soonest" ? .soonest : .even
        pads.use(setup)
    }

    private func changed(after seconds: Double) {
        guard !sample, phase.isUp, !paused else { return }
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            self.pending = nil
            self.follow()
        }
    }

    private func follow() {
        let next = makePlan()
        guard let plan, next != plan, phase.isUp else { return }
        var quiet = next
        quiet.notes = plan.notes
        if quiet == plan { self.plan = next; return }
        // Loss protection means nothing to ordinary Sunshine, so it is no reason to reconnect.
        quiet.protection = plan.protection
        if quiet == plan, !hasShine { self.plan = next; return }
        guard hasShine, plan.canBecome(next), let client, phase == .playing else {
            phase = .holding("Changing the picture")
            rescue.settled()
            begin()
            return
        }
        self.plan = next
        let turn = turn
        engine.async { [weak self] in
            let result = Result { try client.change(to: next) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.turn == turn else { return }
                    switch result {
                    case .success(let status): self.shine = status
                    case .failure(let error):
                        Log.shared.add("DuoShine couldn't change it: \((error as? PCError)?.message ?? "")")
                        self.phase = .holding("Changing the picture")
                        self.begin()
                    }
                }
            }
        }
    }

    private func askShine() {
        guard hasShine, let client else { shine = nil; return }
        let turn = turn
        engine.async { [weak self] in
            let status = try? client.shine()
            DispatchQueue.main.async { MainActor.assumeIsolated { if self?.turn == turn { self?.shine = status } } }
        }
    }

    private func watch(_ source: Figures, _ stream: GameStream?) {
        clock?.cancel()
        clock = Task { [weak self] in
            var count = 0, vigil = Vigil(), good = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, !Task.isCancelled else { return }
                let reading = source.read(now: GameStream.now, roundTrip: stream?.roundTrip, repaired: stream?.repaired)
                if reading != self.figures { self.figures = reading }
                if stream != nil {
                    if vigil.isStuck(arrived: reading.arrivedFrames, decoded: reading.decodedFrames, at: Double(GameStream.now) / 1_000_000) {
                        self.failed("The picture arrives, but this device can't put it together.", self.turn, reached: true, final: false)
                        return
                    }
                    if reading.decodedFrames > good, count > 40 { self.rescue.settled() }
                    good = reading.decodedFrames
                }
                count += 1
                if count % 12 == 0 { self.askShine() }
            }
        }
    }
}

private final class FigureHolder: @unchecked Sendable { weak var figures: Figures? }

/// Small files in the app's own folder.
enum Saved {
    private static var folder: URL { URL.applicationSupportDirectory }
    static func write(_ value: some Encodable, _ name: String) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? e.encode(value).write(to: folder.appending(path: name + ".json"), options: .atomic)
    }
    static func read<T: Decodable>(_ name: String) -> T? { (try? Data(contentsOf: folder.appending(path: name + ".json"))).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
}
