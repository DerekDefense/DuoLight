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
    @ObservationIgnored private var blocked: [Knob: String] = [:]
    @ObservationIgnored private var tries = 0
    @ObservationIgnored private var paused = false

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

    func play(_ game: Game, on pc: PC, info: PCInfo, identity: Identity) {
        stop()
        self.pc = pc; self.game = game; self.info = info
        client = PCClient(pc, identity, securePort: info.securePort)
        blocked = [:]; tries = 0; paused = false; sample = false
        phase = .starting("Starting \(game.name)")
        pictures.clear()
        applyLocal()
        begin()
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
        pending?.cancel(); clock?.cancel()
        demo?.stop(); demo = nil
        pads.playing = false
        pads.feedback.silence()
        if let stream { engine.async { stream.stop() } }
        stream = nil; shine = nil; plan = nil; sample = false; poor = false
        phase = .idle
        UIApplication.shared.isIdleTimerDisabled = false
    }

    /// Ends the game on the PC as well.
    func quit() {
        let client = client
        stop()
        engine.async { try? client?.quit() }
    }

    /// The app left the screen. The game waits on the PC.
    func pause() {
        guard !sample, !paused, phase.isUp || isStarting else { return }
        paused = true
        drop("Picking up where you left off")
    }
    private var isStarting: Bool { if case .starting = phase { true } else { false } }
    func resume() { if paused { paused = false; begin() } }

    private func drop(_ words: String) {
        turn += 1
        clock?.cancel()
        pads.playing = false
        if let stream { engine.async { stream.stop() } }
        stream = nil
        phase = .holding(words)
    }

    private func makePlan() -> Plan {
        var setup = setup, notes = blocked
        if blocked[.codec] != nil { setup[.codec] = .choice("hevc") }
        if blocked[.fullColour] != nil { setup[.fullColour] = .flag(false) }
        var plan = Plan(setup, ability: ability, pc: info)
        notes.merge(plan.notes) { mine, _ in mine }
        plan.notes = notes
        return plan
    }

    private func begin() {
        guard let client, let game else { return }
        turn += 1
        let turn = turn, plan = makePlan(), old = stream
        self.plan = plan
        UIApplication.shared.isIdleTimerDisabled = true
        Log.shared.add("Asking for \(plan.codec.name) \(plan.size.text) \(plan.fps) fps \(plan.megabits) Mbps, \(plan.hdr ? "HDR" : "SDR") \(plan.tenBit ? 10 : 8)-bit \(plan.fullColour ? "4:4:4" : "4:2:0"), \(plan.channels) channels")
        for (knob, note) in plan.notes { Log.shared.add("Gave way on \(knob.rawValue): \(note)") }

        let holder = FigureHolder()
        let decoder = VideoDecoder(queue: pictures) { holder.figures }
        let stream = GameStream(plan: plan, picture: decoder, sound: sound, controller: pads.feedback) { [weak self] event in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.hear(event, turn) } }
        }
        holder.figures = stream.figures
        self.stream = stream
        pictures.begin(fps: plan.fps, style: setup.choice(.pacing) == "soonest" ? .soonest : .even, figures: stream.figures)
        engine.async { [weak self] in
            old?.stop()
            do {
                // Ask again: the PC may have started or ended a game since.
                let info = try client.info()
                guard info.paired else { throw PCError.notPaired }
                try stream.start(client, info: info, game: game)
                DispatchQueue.main.async { MainActor.assumeIsolated { if self?.turn == turn { self?.info = info } } }
            } catch {
                let words = (error as? PCError)?.message ?? (error as? StreamEnd)?.message ?? error.localizedDescription
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.failed(words, turn, final: (error as? PCError) == .notPaired || (error as? PCError) == .stranger) } }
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
        case .poorConnection(let is_): poor = is_
        case .hdr(let on):
            if on, let bright = stream?.brightest { var d = drawing.now; d.brightest = bright.peak; d.darkest = bright.darkest; drawing.now = d }
        case .ended(.pcEnded): stop()
        case .ended(let end): failed(end.message, turn, final: false)
        }
    }

    private func failed(_ words: String, _ turn: Int, final: Bool) {
        guard turn == self.turn else { return }
        Log.shared.add("Stream failed: \(words)")
        pads.playing = false
        let sawPicture = figures.arrivingFPS > 0
        // If the bolder choices never produced a picture, step back to the safe one and say so.
        if !final, !sawPicture, let plan, phase != .idle {
            if plan.fullColour, blocked[.fullColour] == nil { blocked[.fullColour] = "4:4:4 was tried and no picture came."; retry("Trying without 4:4:4"); return }
            if plan.codec == .av1 || plan.codec == .pyrowave, blocked[.codec] == nil { blocked[.codec] = "\(plan.codec.name) was tried and no picture came. Using HEVC."; retry("Trying HEVC"); return }
        }
        if !final, tries < 3, sawPicture || tries > 0 { tries += 1; retry("Finding the PC again"); return }
        if let stream { engine.async { stream.stop() } }
        stream = nil
        clock?.cancel()
        phase = .failed(words)
    }

    private func retry(_ words: String) {
        phase = pictures.latest == nil ? .starting(words) : .holding(words)
        pending?.cancel()
        pending = Task { try? await Task.sleep(for: .seconds(Double(tries))); if !Task.isCancelled { begin() } }
    }

    func tryAgain() { guard client != nil else { return }; tries = 0; phase = .starting("Trying again"); begin() }

    // MARK: The screen

    /// Called when the game's view changes: another screen, a fold, another size.
    func shown(on screen: Screen, pixels: Size, hertz: Int, hdr: Bool) {
        let moved = screen != self.screen
        self.screen = screen
        ability.pixels = Size(max(pixels.width, pixels.height), min(pixels.width, pixels.height))
        ability.hertz = hertz; ability.hdr = hdr
        if moved { applyLocal() }
        if Staging.isOn { print("SCREEN \(screen.rawValue) \(pixels.text) at \(hertz) Hz, detail \(Int(setup.number(.megabits)))") }
        changed(after: 0.7)   // a fold passes through many sizes
    }

    // MARK: Changing things

    func set(_ knob: Knob, to value: Setting, everywhere: Bool = false) {
        guard setup[knob] != value || everywhere else { return }
        blocked[.codec] = knob == .codec ? nil : blocked[.codec]
        blocked[.fullColour] = knob == .codec || knob == .fullColour ? nil : blocked[.fullColour]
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
            tries = 0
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
            var count = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, !Task.isCancelled else { return }
                let reading = source.read(now: GameStream.now, roundTrip: stream?.roundTrip, repaired: stream?.repaired)
                if reading != self.figures { self.figures = reading }
                if reading.arrivingFPS > 0, count > 40 { self.tries = 0 }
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
