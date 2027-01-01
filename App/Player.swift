import DuoCore
import Network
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

    private(set) var phase = Phase.idle { didSet { pads.atHome = phase == .idle } }
    private(set) var pc: PC?
    private(set) var game: Game?
    private(set) var plan: Plan?
    private(set) var figures = Figures.Reading()
    /// What the figures over the game say. Nil without a picture from a PC.
    private(set) var board: Board?
    /// By which way the game comes, or would come. Bitrate and codec go by it.
    private(set) var way = Way.wireless
    /// There is no way out of this device at all. Nothing is tried then.
    private(set) var offline = false
    private static let noNetwork = "No network. Turn on Wi-Fi or plug in the cable."
    var byCable: Bool { way == .cable }
    /// Said for a few seconds, as after the way has changed.
    private(set) var wayNote: String?
    /// While Wi-Fi is slow: what the menu has for it, and the offer while its note lies over the game.
    private(set) var slowChoice: SlowWifi.Choice?
    private(set) var slowNote: Int?
    private(set) var shine: ShineStatus?
    private(set) var screen = Screen.inner
    /// How many pixels a point has where the game is drawn. The figures are drawn in the same.
    var drawnScale: CGFloat = 2
    private(set) var poor = false
    /// Playing the picture built into the app instead of a PC's.
    private(set) var sample = false
    var setups: Setups { didSet { if setups != oldValue { Saved.write(setups, "setups") } } }

    @ObservationIgnored let pictures = PictureQueue()
    @ObservationIgnored let drawing = Drawing()
    @ObservationIgnored let sound = SoundPlayer()
    let pads: Controllers
    /// The brightness of this device's screen while there is HDR.
    let light = ScreenLight()

    @ObservationIgnored private let engine = DispatchQueue(label: "Stream", qos: .userInitiated)
    @ObservationIgnored private var stream: GameStream?
    @ObservationIgnored private var client: PCClient?
    @ObservationIgnored private var info = PCInfo()
    @ObservationIgnored private var ability = Ability()
    /// The two screens of a device that folds, as far as they have been seen.
    @ObservationIgnored private var folding: FoldingScreens = Saved.read("folding") ?? FoldingScreens()
    @ObservationIgnored private let monitors = [NWPathMonitor(), NWPathMonitor(requiredInterfaceType: .wiredEthernet), NWPathMonitor(requiredInterfaceType: .wifi)]
    /// The interfaces that each of them lists.
    @ObservationIgnored private var listed: [[(name: String, kind: Way.Kind)]] = [[], [], []]
    private var interfaces: [(name: String, kind: Way.Kind)] { listed.flatMap { $0 } }
    /// The running stream is just going over to another way.
    @ObservationIgnored private var isMoving = false
    /// When a way that didn't work is tried again.
    @ObservationIgnored private var retry = Retry()
    /// Whether the system knows a way to the internet.
    @ObservationIgnored private var pathSatisfied = true
    /// Since when there has been no network, and what looks for one.
    @ObservationIgnored private var offlineSince = Date.distantPast
    @ObservationIgnored private var search: Task<Void, Never>?
    /// The way to the PC that the present stream was asked over.
    @ObservationIgnored private var askedRoute: Route?
    /// Asks the connected display, if there is one, for the mode that fits a picture of this height. Nil is what the display is best at.
    @ObservationIgnored var displayWish: @MainActor (Int?) -> Void = { _ in }
    /// Whether the game has been on this screen at all, so that its pixels are known.
    @ObservationIgnored private var sawScreen = false
    /// Whether a big display is about to take the game. The PC is asked once that has said its size.
    @ObservationIgnored var awaitsDisplay: @MainActor () -> Bool = { false }
    @ObservationIgnored private var chosen = Date.distantPast
    /// The brightest that this stream's PC was told, each time.
    @ObservationIgnored private var toldPeaks: Set<Int> = []
    @ObservationIgnored private var posing: ((inout Figures.Reading) -> Void)?
    @ObservationIgnored private var slow = SlowWifi()
    /// The network test's advice for Wi-Fi, above which losses are no news.
    @ObservationIgnored private var wifiAdvice: Int?
    /// Told when the menu gets or loses its entry for a slow Wi-Fi.
    @ObservationIgnored var slowChanged: (Bool) -> Void = { _ in }
    /// Once is enough to hear that Wi-Fi seems narrow, until the app starts anew.
    private static var toldNarrow = false
    @ObservationIgnored private var turn = 0              // which stream the present one is; older ones' news is ignored
    @ObservationIgnored private var pending: Task<Void, Never>?
    /// Whether what waits in `pending` is a start.
    @ObservationIgnored private var startsSoon = false
    @ObservationIgnored private var clock: Task<Void, Never>?
    @ObservationIgnored private var demo: SamplePlayer?
    @ObservationIgnored private var rescue = Rescue()
    /// A new game waits until its view has said which screen it is on. Only then is it known what to ask the PC for.
    @ObservationIgnored private var awaitingScreen = false
    @ObservationIgnored private var paused = false
    /// The game the player has just agreed to close. The next start takes it, and nothing keeps it.
    @ObservationIgnored private var agreed: Int?
    /// The turn that the engine has got to. While that is an earlier one, it is still busy with what was before.
    @ObservationIgnored private var takenUp = 0
    /// How long the engine may be busy with what was before, in seconds. A PC that is gone is given up sooner.
    private static let longestWait = 15.0
    /// When the present stream was asked for, and when its picture came.
    @ObservationIgnored private var asked = Date.distantPast
    @ObservationIgnored private var came = Date.distantPast
    /// What is on its way to DuoShine in the running stream.
    @ObservationIgnored private var changes: Changes?
    /// The codec that a running stream was last asked for, and when, until it shows. For the log.
    @ObservationIgnored private var turnedTo: (codec: Codec, at: Double)?
    /// What the log last said of DuoShine's stream.
    @ObservationIgnored private var toldStream = ""
    /// The screen of a big display that has the game.
    @ObservationIgnored weak var bigScreen: UIScreen?
    private static var now: Double { ProcessInfo.processInfo.systemUptime }
    /// What the codec and its kin were set to before the player turned them, until the PC has done it.
    @ObservationIgnored private var before: [Knob: Setting] = [:]
    /// What the PC couldn't do after all, and why.
    private var declined: [Knob: String] = [:]
    private static let codecKnobs: [Knob] = [.codec, .hdr, .forceHDR, .tenBit, .fullColour]

    init(pads: Controllers) {
        self.pads = pads
        setups = Saved.read("setups") ?? Setups()
        ability.av1 = VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1)
        ability.hevcFullColour = Probe.canDecodeFullColour
        ability.pyrowave = PyroDecoder.isSupported
        for (i, monitor) in monitors.enumerated() {
            monitor.pathUpdateHandler = { [weak self] path in
                let now = path.availableInterfaces.map { (name: $0.name, kind: $0.type == .wifi ? Way.Kind.wireless : $0.type == .wiredEthernet ? .cable : .other) }
                let satisfied = path.status == .satisfied
                MainActor.assumeIsolated {
                    self?.listed[i] = now
                    if i == 0 { self?.pathSatisfied = satisfied }
                    self?.lookAtWay()
                }
            }
            monitor.start(queue: .main)
        }
    }

    var gameKey: String? { game?.name }
    var place: Place { Place(screen, way) }
    var setup: Setup { setups.setup(at: place, game: gameKey) }
    var pcName: String { pc?.name ?? "" }
    var hasShine: Bool { info.duoShine != nil }
    /// What the way to the PC and this device are called beside the figures.
    var networkName: String { byCable ? "Network" : "Wi-Fi" }
    var deviceName: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }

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
        if let words = declined[knob] { return words }
        if knob == .ownScreen, plan?.ownScreen == true, let words = shine?.refused?["screen"] { return words }
        if let note = plan?.notes[knob] { return note }
        if knob == .ownScreen, plan?.ownScreen == true, info.ownScreen == .ready, shine?.stream?.screen == "tv" { return "The game is still on the TV's screen." }
        guard !sample, let plan, let picture = figures.picture else { return nil }
        switch knob {
        case .hdr where plan.hdr && !picture.hdr:
            guard shine?.stream?.capture == "gamescope" else { return "The PC sends SDR. Turn on HDR for its screen, and in the game." }
            guard info.ownScreen != nil else { return "The PC sends SDR. In Gaming Mode, turn on “A screen for your device” in DuoShine's panel. The game needs HDR on too." }
            return plan.ownScreen ? why(.ownScreen) ?? "The PC sends SDR. Turn on HDR in the game."
                : "The PC sends SDR, as its TV does. A screen made for this device can have HDR: see The PC's screen, under Resolution."
        case .fullColour where plan.fullColour && !picture.fullColour: return "The PC sends 4:2:0 all the same."
        case .tenBit where plan.tenBit && picture.bits < 10: return "The PC sends 8-bit all the same."
        case .resolution where picture.width < plan.size.width - 2 || picture.height < plan.size.height - 2:
            return "The PC sends \(picture.width) × \(picture.height). Its own screen may be smaller than this one."
        default: return nil
        }
    }
    var device: Ability { ability }

    /// What this device can do on the screen it is on now, for the tests, which have no game to say it.
    func ability(on screen: UIScreen, folds: Bool) -> Ability {
        var ability = ability
        ability.pixels = AboutView.panel(screen)
        ability.largest = nil
        // For a picture, a simulator passes for the real screen.
        ability.hertz = Staging.isOn ? 120 : screen.maximumFramesPerSecond
        let headroom = Staging.isOn ? 16 : Double(screen.potentialEDRHeadroom)
        ability.hdr = headroom > 1.1; ability.peak = Ability.peak(headroom: headroom)
        guard folds else { return ability }
        var seen = folding
        seen.saw(ability)
        return seen.ability(ability)
    }
    /// The size that a resolution comes to on a screen, in words. Nil where that isn't known.
    func sizeWords(_ setup: Setup, on screen: Screen) -> String? {
        var ability = ability
        if screen != self.screen || !sawScreen {
            if screen != .display && folding.isKnown { ability = folding.ability(ability) }
            else {
                guard screen == .iPad && UIDevice.current.userInterfaceIdiom == .pad else { return nil }
                ability.pixels = AboutView.panel(UIScreen.main)
                ability.largest = nil
            }
        }
        return Plan.size(setup, ability).text
    }
    /// The height that was chosen for the display, if any.
    var displayHeight: Int? { setups.setup(at: Place(.display, way), game: gameKey).pictureHeight }
    /// What to look for while a setting is turned, and what Automatic comes to here.
    func look(_ info: KnobInfo) -> String {
        if info.knob == .resolution || info.knob == .ownHeight, let size = sizeWords(setup, on: screen) { return info.look + " Now \(size)." }
        if info.knob == .accurate, setup.flag(.accurate), let words = light.words { return words }
        guard info.knob == .peak, setup.number(.peak) == 0, ability.hdr || setup.flag(.forceHDR) else { return info.look }
        guard ability.hdr else { return info.look.replacingOccurrences(of: "Automatic is worked out from this screen.", with: "Automatic is 1000 nits here, as the system doesn't say what this screen reaches.") }
        return info.look.dropLast() + ": \(ability.peak) nits."
    }

    /// Whether this device's screen should be as bright as HDR is made for.
    private var wishForLight: ScreenLight.Wish {
        guard phase.isUp, setup.flag(.accurate) else { return .nothing }
        guard let picture = figures.picture else { return .same }
        guard picture.hdr else { return .nothing }
        // Half folded or open, it is the same screen.
        return screen == .display ? .other : .own(screen == .table ? .inner : screen)
    }
    private func followLight() { light.begin { [weak self] in self?.wishForLight ?? .nothing } }

    // MARK: Starting and stopping

    func play(_ game: Game, on pc: PC, info: PCInfo, identity: Identity, closing: Int?) {
        stop()
        self.pc = pc; self.game = game; self.info = info
        client = PCClient(pc, identity, securePort: info.securePort)
        wifiAdvice = (Saved.read("network") as NetworkHistory?)?.latest(.wireless)?.advice
        rescue = Rescue(); paused = false; sample = false; agreed = closing; before = [:]; declined = [:]
        chosen = .now
        phase = .starting("Starting \(game.name)")
        pictures.clear()
        applyLocal()
        awaitingScreen = true
        followLight()
        begin(after: awaitsDisplay() ? 2.5 : 2)     // in case it never says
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
        followLight()
    }

    func stop() {
        turn += 1
        agreed = nil; posing = nil
        isMoving = false; retry = Retry(); wayNote = nil
        slow = SlowWifi(); slowChoice = nil; slowNote = nil
        offline = false; search?.cancel(); search = nil; askedRoute = nil
        pending?.cancel(); pending = nil; clock?.cancel(); awaitingScreen = false
        figures = Figures.Reading(); board = nil
        demo?.stop(); demo = nil
        light.end()
        pads.playing = false
        pads.feedback.silence()
        end(stream, leaving: true)
        stream = nil; shine = nil; plan = nil; changes = nil; sample = false; poor = false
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
    /// Like a first start, this waits a moment if the game is about to have another screen, so that the PC is asked for its size at once:
    /// a big display that was just asked for, or this device's, when the display has been unplugged meanwhile.
    func resume() {
        guard paused else { return }
        paused = false; chosen = .now
        if awaitsOtherScreen { awaitingScreen = true; begin(after: 2.5) } else { begin() }
    }
    private var awaitsOtherScreen: Bool { (screen == .display) != awaitsDisplay() }

    /// Breaks it off at once, and tidies up behind it in its turn. `leaving`: for good, which DuoShine hears before the goodbye.
    private func end(_ stream: GameStream?, leaving: Bool = false) {
        guard let stream else { return }
        // The stream has its name only until it is broken off.
        let session = leaving && shine?.hearsLeaving == true ? stream.session : nil, client = client
        stream.cancel()
        engine.async {
            if let session { try? client?.leave(session) }
            stream.stop()
        }
    }

    private func begin(after seconds: Double) {
        pending?.cancel()
        startsSoon = true
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            self.pending = nil
            self.begin()
        }
    }

    private func drop(_ words: String) {
        turn += 1
        agreed = nil; isMoving = false; awaitingScreen = false; changes = nil
        pending?.cancel(); pending = nil; clock?.cancel()
        pads.playing = false
        end(stream, leaving: true)
        stream = nil
        phase = .holding(words)
    }

    /// As the settings have it, and as it is asked for.
    private func setPlan() -> Plan { rescue.plan(setup, ability: ability, pc: info, way: way) }
    private func makePlan() -> Plan { slow.apply(setPlan()) }

    private func begin() {
        guard let client, let game else { return }
        guard let now = wayToPC() else { loseNetwork(); return }
        if offline { offline = false; search?.cancel(); search = nil; rescue.network(true) }
        turn += 1
        awaitingScreen = false; isMoving = false
        way = now
        askedRoute = pc.flatMap { Route(to: $0.address) }
        clock?.cancel()
        figures = Figures.Reading(); board = nil      // an earlier stream's figures say nothing about this one
        slow.anew()
        let turn = turn, plan = makePlan(), old = stream, closing = agreed
        agreed = nil
        asked = .now; came = .distantPast; toldPeaks = []; turnedTo = nil; toldStream = ""
        self.plan = plan; changes = Changes(plan)
        UIApplication.shared.isIdleTimerDisabled = true
        Log.shared.add("Asking for \(plan.codec.name) \(plan.size.text) \(plan.fps) fps \(plan.megabits) Mbps, \(plan.hdr ? "HDR" : "SDR") \(plan.tenBit ? 10 : 8)-bit \(plan.fullColour ? "4:4:4" : "4:2:0"), \(plan.channels) channels\(hasShine ? ", screen \(plan.ownScreen ? "of its own" : "as the TV")" : "")\(plan.peak.map { ", up to \($0) nits" } ?? ""), by \(way.name)")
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
        noticeIfHeldUp(turn)
        engine.async { [weak self] in
            old?.stop()
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.takenUp = turn } }
            var client = client
            client.stopper = stream.stopper
            var info = PCInfo()
            do {
                // Ask again: the PC may have started or ended a game since.
                let asked = Date()
                info = try client.info()
                Log.shared.add(String(format: "Asking the PC took %.2f s", Date().timeIntervalSince(asked)))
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

    /// The engine runs one stream at a time and can't be left behind. If the last one never ends, only a fresh start of the app helps.
    private func noticeIfHeldUp(_ turn: Int) {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.longestWait))
            guard let self, turn == self.turn, self.takenUp < turn else { return }
            self.failed("DuoLight is still busy with the last game. Close DuoLight completely in the app switcher and open it again.", turn, reached: false, final: true)
        }
    }

    private func hear(_ event: StreamEvent, _ turn: Int) {
        guard turn == self.turn else { return }
        switch event {
        case .step(let words): if case .starting = phase { phase = .starting(words.prefix(1).uppercased() + words.dropFirst()) }
        case .playing:
            phase = .playing
            came = .now
            pads.playing = true
            pads.use(setup)
            pads.announce()
            sayIfNarrow()
            if let stream { watch(stream.figures, stream) }
            askShine()
            changed(after: 0.1)     // the screen may have changed while it started
        case .poorConnection(let is_): poor = is_
        case .hdr(let on):
            if on { brighten() }
        case .ended(.pcEnded): stop()
        case .ended(let end): failed(end.message, turn, reached: true, final: false)
        }
    }

    /// Tells the screen how bright this picture may get, which is what the PC says. One that says our own figure back goes by it, so
    /// a new one counts at once, without waiting for it to make the round.
    private func brighten() {
        guard let said = stream?.brightest else { return }
        if info.ownScreen != nil, let peak = plan?.peak { toldPeaks.insert(peak) }
        var d = drawing.now
        d.brightest = toldPeaks.contains(Int(said.peak)) ? plan?.peak.map(Float.init) ?? said.peak : said.peak
        drawing.now = d
    }

    private func failed(_ words: String, _ turn: Int, reached: Bool, final: Bool) {
        guard turn == self.turn, let plan, phase != .idle else { return }
        let frames = stream?.figures.read(now: GameStream.now, roundTrip: nil).decodedFrames ?? 0
        Log.shared.add(String(format: "Stream failed after %.1f s, %d frames decoded: ", Date().timeIntervalSince(asked), frames) + words)
        pads.playing = false
        clock?.cancel()
        let sawPicture = frames > 0
        // Its goodbye has to take the way that there is, or the PC goes on sending.
        stream?.turnToNewWay()
        if wayToPC() == nil { end(self.stream); self.stream = nil; loseNetwork(); return }
        switch rescue.next(after: plan, sawPicture: sawPicture, reached: reached, final: final) {
        case .less(let words): startAgain(words, after: 0)
        case .again(let words, let seconds): startAgain(words, after: seconds)
        case .wait: end(self.stream); self.stream = nil; loseNetwork()
        case .giveUp:
            end(stream, leaving: true)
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

    private func startAgain(_ words: String, after seconds: Double) {
        phase = pictures.latest == nil ? .starting(words) : .holding(words)
        begin(after: seconds)
    }

    func tryAgain() { guard client != nil else { return }; rescue = Rescue(); phase = .starting("Trying again"); begin() }

    // MARK: The screen

    /// Called when the game's view changes: another screen, a fold, another size.
    /// `headroom`: how many times brighter than ordinary white the screen can get. `panel`: the screen's own pixels, only on a device
    /// that folds, which goes by those of its inner screen whatever room the game has.
    func shown(on screen: Screen, pixels: Size, hertz: Int, headroom: Double, panel: Size? = nil) {
        let moved = screen != self.screen
        self.screen = screen
        sawScreen = true
        ability.largest = screen == .display ? DisplayMode.largest : nil
        let own = panel ?? pixels
        ability.pixels = Size(max(own.width, own.height), min(own.width, own.height))
        // For a picture, a simulator passes for the real screen.
        let headroom = posing == nil ? headroom : 16
        ability.hertz = hertz; ability.hdr = headroom > 1.1; ability.peak = Ability.peak(headroom: headroom)
        if panel != nil {
            var seen = folding
            seen.saw(ability)
            if seen != folding { folding = seen; Saved.write(seen, "folding") }
            ability = folding.ability(ability)
        }
        if moved { applyLocal() }
        if Staging.isOn { print("SCREEN \(screen.rawValue) \(pixels.text) at \(hertz) Hz, detail \(Int(setup.number(.megabits)))") }
        if awaitingScreen {
            // A display that has just been asked for takes a moment to come. Without it the game would begin in this screen's size.
            begin(after: awaitsOtherScreen ? max(2.5 - Date.now.timeIntervalSince(chosen), 0.2) : 0.2)
            return
        }
        // A fold passes through many sizes. A start that waits its turn takes the screen as it is then, and isn't to be called off.
        if posing != nil { hold() } else if pending == nil || !startsSoon { changed(after: 0.7) }
    }

    // MARK: Changing things

    func set(_ knob: Knob, to value: Setting, everywhere: Bool = false) {
        guard setup[knob] != value || everywhere else { return }
        change(knob) { setups.set(knob, to: value, at: place, game: everywhere ? nil : gameKey) }
    }

    /// Whether this game has a value of its own here, and what the setting goes back to without it.
    func back(_ knob: Knob) -> Setting? {
        guard let gameKey, setups.source(of: knob, at: place, game: gameKey) == .game else { return nil }
        var without = setups
        without.forget(knob, at: place, game: gameKey)
        return without.setup(at: place, game: gameKey)[knob]
    }
    func forget(_ knob: Knob) {
        guard let gameKey, setups.source(of: knob, at: place, game: gameKey) == .game else { return }
        change(knob) { setups.forget(knob, at: place, game: gameKey) }
    }

    private func change(_ knob: Knob, _ act: () -> Void) {
        rescue.chosen(knob)
        declined = [:]
        if Self.codecKnobs.contains(knob), before[knob] == nil { before[knob] = setup[knob] }
        act()
        slow.changed(knob)
        tellSlow()
        if knob == .accurate { light.startOver() }
        applyLocal()
        if case .atOnce = Dials.info(knob).effect { return }
        // Keep the picture from before the first of several quick turns.
        if pending == nil || pending!.isCancelled { pictures.keep() }
        // On the way to one codec, a controller steps over others.
        changed(after: !hasShine ? 0.9 : !Self.codecKnobs.contains(knob) ? 0.15 : 0.9)
    }

    private func applyLocal() {
        let setup = setup
        drawing.use(setup, own: ability.hdr ? ability.peak : 1000)
        sound.volume = Float(setup.number(.volume) / 100)
        sound.cushion = setup.number(.soundDelay)
        sound.isForced = setup.flag(.everyChannel)
        pictures.style = setup.choice(.pacing) == "soonest" ? .soonest : .even
        pads.use(setup)
        displayWish(displayHeight)
    }

    private func changed(after seconds: Double) {
        // A start that waits for the screen takes what is set by then, and isn't to be called off.
        guard !sample, posing == nil, phase.isUp, !paused, !awaitingScreen else { return }
        pending?.cancel()
        startsSoon = false
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            self.pending = nil
            self.follow()
        }
    }

    private func follow() {
        // One after the other: what the PC sends changes once the way has.
        if isMoving { changed(after: 0.3); return }
        let next = makePlan()
        guard let plan, phase.isUp else { return }
        // Loss protection means nothing to ordinary Sunshine, for instance, so it is no reason to reconnect.
        if next != plan, plan.isSame(as: next, for: info) { self.plan = next; return }
        guard hasShine, phase == .playing, next == plan || plan.canBecome(next, codec: shine?.changesCodec == true), let client, var changes else {
            guard next != plan else { return }
            // Starting over before the last start is through only makes the PC slower. Once the picture is there, this is looked at again.
            if phase != .playing, stream != nil, Date.now.timeIntervalSince(asked) < 6 { return }
            if phase == .playing, Date.now.timeIntervalSince(came) < 0.8 { changed(after: 0.8); return }
            startOver()
            return
        }
        let step = changes.next(next, now: Self.now)
        self.changes = changes
        switch step {
        case .nothing: break
        case .send(let plan): send(plan, with: client)
        case .keyFrame: stream?.askForKeyFrame()
        case .again(let plan):
            Log.shared.add("No picture in the new codec yet. Asking for \(plan.codec.name) once more")
            stream?.askForKeyFrame()
            send(plan, with: client)
        case .ask: ask(with: client)
        case .restart:
            Log.shared.add("No picture in \(next.codec.name), so the stream begins anew")
            startOver()
        }
    }

    private func startOver() {
        phase = .holding("Changing the picture")
        rescue.settled()
        begin()
    }

    private func send(_ next: Plan, with client: PCClient) {
        let turnsCodec = plan?.isCoded(like: next) == false
        // Another screen on the PC takes longer than another encoder.
        let patience: UInt32 = plan?.size == next.size && plan?.ownScreen == next.ownScreen ? 2000 : 4000
        if let plan, plan.codec != next.codec { turnedTo = (next.codec, Self.now) }
        plan = next
        brighten()
        stream?.expect(next)
        let turn = turn, session = shine?.followsDevice == true ? stream?.session : nil, client = quick(client)
        engine.async { [weak self] in
            let result = Result { try client.change(to: next, session: session, timeout: patience) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.turn == turn else { return }
                    switch result {
                    case .success(let status):
                        self.changes?.answered(now: Self.now)
                        self.heard(status)
                        // Whether the new codec works shows a moment later.
                        if turnsCodec { Task { try? await Task.sleep(for: .seconds(0.7)); if self.turn == turn { self.askShine() } } }
                    case .failure(let error):
                        // The picture may well be fine, so it stays. DuoShine is asked in a moment.
                        Log.shared.add("DuoShine didn't answer a change: \((error as? PCError)?.message ?? "")")
                        self.changes?.missed(now: Self.now)
                    }
                    // What was turned meanwhile. Not while a knob is still being turned.
                    if self.pending == nil, !self.offline { self.follow() }
                }
            }
        }
    }

    /// For requests about the running stream: they end with it, so that nothing that comes after has to wait for their answer.
    private func quick(_ client: PCClient) -> PCClient {
        var client = client
        client.stopper = stream?.stopper
        return client
    }

    /// After a change that got no answer: whether it arrived all the same.
    private func ask(with client: PCClient) {
        let turn = turn, client = quick(client)
        engine.async { [weak self] in
            let status = try? client.shine(timeout: 2000)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.turn == turn else { return }
                    if let status {
                        self.changes?.found(status.stream, wanted: self.makePlan(), now: Self.now)
                        self.plan = self.changes?.asked
                        self.brighten()
                        self.heard(status)
                    } else { self.changes?.missed(now: Self.now) }
                    if self.pending == nil, !self.offline { self.follow() }
                }
            }
        }
    }

    private func askShine() {
        guard hasShine, let client = client.map(quick) else { shine = nil; return }
        let turn = turn
        engine.async { [weak self] in
            let status = try? client.shine()
            DispatchQueue.main.async { MainActor.assumeIsolated { if self?.turn == turn { self?.heard(status) } } }
        }
    }

    private func heard(_ status: ShineStatus?) {
        // One question without an answer says nothing about what DuoShine can do.
        guard let status else { return }
        shine = status
        if let now = status.stream {
            let words = "\(now.codec) by \(now.encoder), \(now.bits)-bit\(now.hdr ? " HDR" : "")\(now.fullColour ? " 4:4:4" : ""), \(now.width) x \(now.height) at \(now.fps) from \(now.sourceWidth ?? 0) x \(now.sourceHeight ?? 0), \(now.screen == "own" ? "a screen of its own" : "the PC's screen")"
            if words != toldStream { toldStream = words; Log.shared.add("DuoShine \(status.version) sends \(words)") }
        }
        // Allowed on the PC meanwhile.
        if status.changesScreen, info.ownScreen != .ready { info.ownScreen = .ready; changed(after: 0.3) }
        if let why = status.refused?["codec"], !before.isEmpty {
            // Only about what was sent last: a newer choice gets an answer of its own.
            guard let no = changes?.refused() else { return }
            Log.shared.add("DuoShine: \(why)")
            plan = changes?.asked
            guard makePlan().isCoded(like: no) else { return }
            // The game goes on as it was, so the settings say so too.
            for (knob, value) in before { setups.set(knob, to: value, at: place, game: gameKey); declined[knob] = why }
            before = [:]
        } else if let stream = status.stream, let plan, makePlan().isCoded(like: plan), stream.codec == plan.codec.rawValue, stream.fullColour == plan.fullColour, stream.bits == (plan.tenBit ? 10 : 8) { before = [:] }
    }

    // MARK: Another way to the PC

    /// Nil when there is no way out of this device at all.
    private func wayToPC() -> Way? {
        let interface = pc.flatMap { Route(to: $0.address) }?.interface
        return Way.through(interface, of: interfaces, connected: Way.isConnected(addressed: Route.addressed(), path: pathSatisfied, route: interface))
    }

    /// The way that leads to this PC now, for the tests.
    func way(to pc: PC) -> Way {
        let interface = Route(to: pc.address)?.interface
        return Way.through(interface, of: interfaces) ?? .wireless
    }

    /// Without a network there is nothing to try. The last picture stays, and a stream that runs is left to run: the network may be
    /// back in a moment. It is looked for every second, as not every return is announced.
    private func loseNetwork() {
        if !offline {
            offline = true; offlineSince = .now; isMoving = false; retry = Retry(); wayNote = nil
            rescue.network(false)
            changes?.lost(now: Self.now)
            Log.shared.add("No network")
        }
        // Also a start that is waiting for its turn, or for the PC.
        pending?.cancel(); pending = nil; awaitingScreen = false
        if stream != nil, came == .distantPast { turn += 1; end(stream); stream = nil }
        switch phase {
        case .starting, .playing, .holding: phase = pictures.latest == nil ? .starting(Self.noNetwork) : .holding(Self.noNetwork)
        default: break
        }
        guard search == nil else { return }
        search = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                self.lookAtWay()
            }
        }
    }

    /// At once, and not at the next turn of a timer.
    private func findNetwork() {
        offline = false; search?.cancel(); search = nil
        rescue.network(true)
        let gone = Date.now.timeIntervalSince(offlineSince)
        Log.shared.add(String(format: "A network is back after %.1f s", gone))
        switch phase {
        case .starting, .holding: break
        default: return
        }
        // A stream that was only cut off for a moment goes on. After longer the PC has given it up.
        if let stream, gone < 5 {
            phase = .playing
            stream.askForKeyFrame()
        } else if !awaitingScreen {
            phase = pictures.latest == nil ? .starting("Finding the PC again") : .holding("Finding the PC again")
            begin()
        }
    }

    /// Looks which way leads to the PC now. A running game goes along when it is another one.
    private func lookAtWay() {
        guard !sample, posing == nil, !paused else { return }
        guard let now = wayToPC() else {
            if phase != .idle { loseNetwork() }
            return
        }
        if offline { findNetwork() }
        guard !isMoving else { return }
        guard let stream, phase == .playing else {
            if stream == nil, now != way { way = now }
            // The way changed while the PC was being looked for: what was asked over the old one may never be answered.
            let looking = switch phase { case .starting, .holding: true; default: false }
            if looking, client != nil, !awaitingScreen, came == .distantPast, let pc, let route = Route(to: pc.address), route != askedRoute { begin() }
            return
        }
        guard let next = stream.newWay else {
            // The stream decides, should it have taken another way than was expected.
            if let route = stream.route, let taken = Way.through(route.interface, of: interfaces), taken != way {
                way = taken; changed(after: 0.3)
            }
            return
        }
        guard next.isBetter(interfaces) else { return }
        let key = next.address + " " + next.interface + " " + Set(interfaces.map(\.name)).sorted().joined(separator: " ")
        guard next.isOnly || retry.isDue(key, at: ProcessInfo.processInfo.systemUptime) else { return }
        goOver(to: next, stream)
    }

    /// The game goes on by another way, and with the settings for it. Wi-Fi gets its smaller picture at once, and a cable its larger one
    /// when it is there, so that neither ever has to carry too much.
    private func goOver(to next: Route, _ stream: GameStream) {
        guard let client, let plan else { return }
        // What DuoShine can do is known a moment after the picture came.
        guard !hasShine || shine != nil || next.isOnly else { return }
        let to = Way.through(next.interface, of: interfaces) ?? way, kind = Way.kind(of: next.interface, in: interfaces), turn = turn
        var fresh = rescue
        fresh.chosen(.codec)
        let last = slow.apply(fresh.plan(setups.setup(at: Place(screen, to), game: gameKey), ability: ability, pc: info, way: to))
        let isLive = shine?.followsDevice == true && plan.canBecome(last, codec: shine?.changesCodec == true)
        var first = to == .cable ? plan : last
        first.wireless = last.wireless
        Log.shared.add("Another way to the PC: \(way.name) to \(to.name)\(next.isOnly ? ", the old one is gone" : "")\(isLive ? "" : ", with a new start")")
        isMoving = true
        let sent = first
        engine.async { [weak self] in
            var status: ShineStatus?, problem: MoveProblem?
            if isLive {
                do throws(MoveProblem) { status = try stream.goOver(with: client, plan: sent) } catch { problem = error }
            } else if !next.isOnly, (try? client.info()) == nil {
                problem = .notNow("The PC isn't reached there.")
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.turn == turn else { return }
                    self.isMoving = false
                    guard self.phase.isUp else { return }
                    if case .notNow(let why) = problem {
                        Log.shared.add("Stays as it is: \(why)")
                        self.retry.failed(at: ProcessInfo.processInfo.systemUptime)
                        return
                    }
                    if to != self.way { self.say(to, kind, last) }
                    self.way = to
                    self.retry = Retry()
                    self.rescue.chosen(.codec); self.declined = [:]; self.before = [:]
                    guard isLive, problem == nil else {
                        if case .broken(let why) = problem { Log.shared.add("Couldn't go over: \(why)") }
                        self.stream?.turnToNewWay()
                        // The words name a cable only if there is one.
                        self.phase = .holding(kind == .cable ? "Going over to the cable" : kind == .wireless ? "Going over to Wi-Fi" : "Finding the PC again")
                        self.rescue.settled()
                        self.begin()
                        return
                    }
                    self.changes?.send(sent, now: Self.now)
                    self.changes?.answered(now: Self.now)
                    self.plan = sent
                    self.heard(status)
                    self.follow()
                }
            }
        }
    }

    private func say(_ way: Way, _ kind: Way.Kind, _ plan: Plan) {
        let name = kind == .cable ? "cable" : kind == .wireless ? "Wi-Fi" : "another way"
        say("Now by \(name): \(plan.codec.name), \(plan.megabits) Mbps")
    }
    /// Nothing but Metal unpacks PyroWave, so it can't go past it.
    var needsOtherCodec: Bool { phase == .playing && !sample && setup.choice(.output) == "direct" && plan?.codec == .pyrowave }
    func sayOtherCodec() {
        Log.shared.add("Straight through isn't possible with PyroWave, so the picture goes the standard way")
        say("Straight through doesn’t work with PyroWave. Choose HEVC for it.", for: 7)
    }

    private func say(_ words: String, for seconds: Double = 5) {
        wayNote = words
        Task { try? await Task.sleep(for: .seconds(seconds)); if wayNote == words { wayNote = nil } }
    }

    // MARK: A slow Wi-Fi

    private func sayIfNarrow() {
        guard way == .wireless, !Self.toldNarrow, let speed: WifiSpeed = Saved.read("wifi"), speed.warns() else { return }
        Self.toldNarrow = true
        say("Wi-Fi seems to run at 80 MHz. PyroWave may need a lower bitrate.", for: 7)
    }

    private func tellSlow() {
        let now = Double(GameStream.now) / 1_000_000
        let set = sample || game == nil ? nil : setPlan()
        let choice = set.flatMap { slow.choice(for: $0, now: now) }, note = set.flatMap { slow.note(for: $0, now: now) }
        if note != slowNote { slowNote = note }
        guard choice != slowChoice else { return }
        let came = slowChoice == nil, went = choice == nil
        slowChoice = choice
        if came || went { slowChanged(came) }
    }

    /// Takes the offer, or goes back to what is set. No setting is changed.
    func actOnSlow() {
        switch slowChoice {
        case .use: slow.take()
        case .back: slow.release()
        case nil: return
        }
        tellSlow()
        changed(after: 0.1)
    }

    private func watch(_ source: Figures, _ stream: GameStream?) {
        clock?.cancel()
        clock = Task { [weak self] in
            var count = 0, vigil = Vigil(), good = 0, judge = Judge(), recent = RecentRate(), onBigScreen = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, !Task.isCancelled else { return }
                let reading = source.read(now: GameStream.now, roundTrip: stream?.roundTrip, repaired: stream?.repaired, received: stream?.received)
                if reading != self.figures { self.figures = reading }
                // Neither a move nor a network that is gone is the stream's fault.
                if self.isMoving || self.offline { vigil = Vigil() }
                if stream != nil, !self.isMoving, !self.offline {
                    if vigil.isStuck(arrived: reading.arrivedFrames, decoded: reading.decodedFrames, at: Double(GameStream.now) / 1_000_000) {
                        self.failed("The picture arrives, but this device can't put it together.", self.turn, reached: true, final: false)
                        return
                    }
                    if let received = stream?.received, vigil.isDry(received: received, arrived: reading.arrivedFrames, at: Double(GameStream.now) / 1_000_000) {
                        self.failed("The picture stopped. Something arrives, but no whole frame.", self.turn, reached: true, final: false)
                        return
                    }
                    if reading.decodedFrames > good {
                        let ownScreen = self.info.ownScreen == .ready && self.plan?.ownScreen == true && self.shine?.stream?.screen != "tv"
                        self.rescue.saw(reading.codec, reading.picture, ownScreen: ownScreen)
                        if count > 40 { self.rescue.settled() }
                    }
                    good = reading.decodedFrames
                    self.changes?.saw(reading.decodedCodec)
                    if let turned = self.turnedTo, reading.decodedCodec == turned.codec {
                        self.turnedTo = nil
                        Log.shared.add(String(format: "%@ shows %.1f s after it was asked for", turned.codec.name, Self.now - turned.at))
                    }
                }
                count += 1
                if stream != nil, !self.isMoving, !self.offline, self.phase == .playing, let plan = self.plan {
                    _ = self.slow.look(at: reading, plan: plan, now: Double(GameStream.now) / 1_000_000, advice: self.wifiAdvice, slow: self.setup.number(.slowMegabits))
                }
                if stream != nil { self.tellSlow() }
                if stream != nil, let plan = self.plan {
                    // What was lost before a change, or because of it, says nothing about what comes after.
                    if judge.look(at: reading, plan: plan, now: Double(GameStream.now) / 1_000_000) == .settling { source.forgetTroubles() }
                    if count % 2 == 0 {
                        if reading.shownLately > 0 || !recent.values.isEmpty { recent.add(reading.shownLately) }
                        let board = Board(reading, plan: plan, verdict: judge.verdict, recent: recent)
                        if board != self.board { self.board = board }
                    }
                }
                if count % 12 == 0, !self.isMoving { self.askShine() }
                if stream != nil, count % 4 == 0 { self.lookAtWay() }
                // The figures end with the game. A few lines stay for the report.
                if stream != nil, count % 80 == 0, reading.picture != nil {
                    Log.shared.add("Playing: \(reading.playing)" + (judge.verdict.place.map { ". Held back by the \($0)" } ?? ""))
                    self.pictures.measure()
                }
                // Once, about two seconds after the first picture on a big display: what the system says of it by then.
                if stream != nil, self.screen == .display, reading.decodedFrames > 0, let screen = self.bigScreen {
                    onBigScreen += 1
                    if onBigScreen == 8 { Log.shared.add("Playing on a big display: \(BigDisplay.hdrWords(screen)). HDR asked for: \(self.plan?.hdr == true), received: \(reading.picture?.hdr == true)") }
                }
                // What is under way with DuoShine has times of its own.
                if stream != nil, !self.isMoving, self.phase == .playing, self.pending == nil, self.changes?.isOpen == true { self.follow() }
            }
        }
    }
}

extension Player {
    /// For pictures of the app: the built-in scene as if a PC had sent it. `change` says what isn't well.
    func pose(_ game: Game, on pc: PC, info: PCInfo, _ change: @escaping (inout Figures.Reading) -> Void) {
        playSample()
        clock?.cancel()
        sample = false
        self.pc = pc; self.game = game; self.info = info
        posing = change
        light.end()
        if Staging.words.contains("cable") { way = .cable }
        if Staging.words.contains("moved") { way = .cable; wayNote = "Now by cable: PyroWave, 800 Mbps" }
        if Staging.words.contains("note") { light.poseNote() }
        if Staging.words.first == "slow" { slowChoice = .use(400); slowNote = 400 }
        if Staging.knob == .accurate { light.pose(Staging.words.dropFirst(2).first { ["finding", "yours", "unknown"].contains($0) } ?? "right") }
        hold()
    }

    private func hold() {
        guard let posing else { return }
        let plan = makePlan(), fps = Double(plan.fps)
        var r = Figures.Reading()
        r.codec = plan.codec
        r.picture = PictureFacts(width: plan.size.width, height: plan.size.height, bits: plan.tenBit ? 10 : 8, fullColour: plan.fullColour, transfer: plan.hdr ? 16 : 1)
        r.arrivedFrames = 1000; r.madeFPS = fps; r.arrivingFPS = fps; r.shownFPS = fps; r.megabits = 350
        r.pc = 6; r.network = 3; r.gather = 5; r.decode = 3.4; r.screen = 9.6
        posing(&r)
        var judge = Judge(), recent = RecentRate()
        for i in 0..<RecentRate.count {
            _ = judge.look(at: r, plan: plan, now: Double(i))
            recent.add(i < 24 ? fps : r.shownFPS + Double(i * 7 % 5) - 2)
        }
        self.plan = plan; figures = r
        board = Board(r, plan: plan, verdict: judge.verdict, recent: recent)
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
    static func delete(_ name: String) { try? FileManager.default.removeItem(at: folder.appending(path: name + ".json")) }
    static func read<T: Decodable>(_ name: String) -> T? { (try? Data(contentsOf: folder.appending(path: name + ".json"))).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
}
