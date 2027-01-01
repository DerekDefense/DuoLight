import DuoCore
import Observation
import UIKit

/// Runs the tests of *Test your setup*, one at a time, and holds what they found during this visit. What is kept beyond it are the
/// network tests, and what was told about Wi-Fi.
@MainActor @Observable
final class Tester {
    enum Job { case best, network, decoder }
    /// What *Find the best settings* came to.
    struct Card { var advice: DuoCore.Advice?, words: String, way: Way, used = false }
    /// One run of the decoder, in words.
    struct Run: Identifiable { let id: Int, title: String, sentence: String, details: String, holds: Bool }

    private(set) var job: Job?
    /// What is tried now, and how far along it is, where that is known.
    private(set) var doing = ""
    private(set) var fraction: Double?
    /// The steps of the last network test, or of the one that runs.
    private(set) var steps: [StepResult] = []
    private(set) var card: Card?
    private(set) var runs: [Run] = []
    /// Why the last job didn't finish.
    private(set) var problem: (job: Job, words: String)?
    private(set) var history: NetworkHistory = Saved.read("network") ?? NetworkHistory()
    private(set) var speed: WifiSpeed? = Saved.read("wifi")
    /// Why the tests that need the PC can't run, and whether the PC has been asked.
    private(set) var missing: String?
    private(set) var asked = false

    @ObservationIgnored private var pc: PC?
    @ObservationIgnored private var info: PCInfo?
    @ObservationIgnored private var stopper: Stopper?
    @ObservationIgnored private var posedWay: Way?

    private var model: Model { .shared }

    // MARK: What is tested

    var screen: DuoCore.Screen { UIDevice.current.userInterfaceIdiom == .pad ? .iPad : model.hinge == .closed ? .outer : .inner }
    /// By which way the PC is reached now.
    var way: Way { posedWay ?? pc.map { model.player.way(to: $0) } ?? model.player.way }
    var setup: Setup { model.player.setups.setup(at: Place(screen, way), game: nil) }
    var ability: Ability { model.player.ability(on: AboutView.screen, folds: model.hinge != nil) }
    var codecs: [Codec] { DuoCore.Advice.codecs(ability, info ?? PCInfo()) }

    /// Asks the PC whether it can be tested with.
    func look(at pc: PC?) async {
        // A picture's PC isn't there to be asked.
        guard job == nil, posedWay == nil, !Staging.isOn else { return }
        self.pc = pc
        info = pc.flatMap { model.info($0) }
        var shine: ShineStatus?
        if let pc, let info, info.duoShine != nil, var client = model.client(pc) {
            client.securePort = info.securePort
            let asking = client
            shine = try? await Self.off { try asking.shine() }
        }
        missing = TestNeeds.missing(pc: pc, info: info, shine: shine)
        asked = true
    }

    /// What was told about Wi-Fi may be newer than the page.
    func readWifi() { if posedWay == nil { speed = Saved.read("wifi") } }

    // MARK: Jobs

    private func begin(_ job: Job, _ work: @escaping @MainActor (PCClient, PCInfo, Stopper) async throws -> Void) {
        guard self.job == nil, model.player.phase == .idle, let pc, let info, var client = model.client(pc) else { return }
        client.securePort = info.securePort
        let asking = client, stopper = Stopper()
        self.stopper = stopper
        self.job = job
        problem = nil; doing = ""; fraction = nil
        model.testing = true
        UIApplication.shared.isIdleTimerDisabled = true
        Task {
            do { try await work(asking, info, stopper) } catch {
                if self.stopper === stopper, (error as? PCError) != .cancelled {
                    let words = (error as? PCError)?.message ?? error.localizedDescription
                    Log.shared.add("Test: \(words)")
                    self.problem = (job, words)
                }
            }
            if self.stopper === stopper { self.end() }
        }
    }

    private func end() {
        stopper = nil; job = nil; doing = ""; fraction = nil
        model.testing = false
        if model.player.phase == .idle { UIApplication.shared.isIdleTimerDisabled = false }
    }

    func stop() {
        guard job != nil else { return }
        stopper?.stop()
        Log.shared.add("Test stopped")
        end()
    }

    /// The network test, then the decoder with PyroWave up to what the network carries.
    func findBest() {
        begin(.best) { client, info, stopper in
            self.card = nil
            let way = self.way, setup = self.setup, ability = self.ability
            let result = try await self.network(client, info, way, setup, ability, stopper)
            guard result.held > 0 else { self.card = Card(advice: nil, words: result.words, way: way); return }
            var find = BestFind(network: result.advice, codecs: DuoCore.Advice.codecs(ability, info))
            while let ask = find.next {
                var wish = DecoderWish(setup)
                wish.codec = ask.codec; wish.megabits = ask.megabits
                self.fraction = nil
                let result = try await self.decode(wish, client, info, setup, ability, stopper)
                find.saw(holds: result.holds)
            }
            self.card = Card(advice: find.advice, words: find.words, way: way)
            Log.shared.add("Best settings by \(way.name): \(find.advice.map { "\($0.codec.name), \($0.megabits) Mbps" } ?? "none"). \(find.words)")
        }
    }

    func testNetwork() {
        begin(.network) { client, info, stopper in
            _ = try await self.network(client, info, self.way, self.setup, self.ability, stopper)
        }
    }

    private func network(_ client: PCClient, _ info: PCInfo, _ way: Way, _ setup: Setup, _ ability: Ability, _ stopper: Stopper) async throws -> NetworkResult {
        steps = []
        doing = "Testing the network"
        let fps = DecoderWish(setup).plan(setup, ability: ability, pc: info).fps, protection = Int(setup.number(.protection))
        let result = try await Self.off {
            try NetworkTest.run(client, info: info, way: way, fps: fps, protection: protection, stopper: stopper) { progress in
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    guard self.stopper === stopper else { return }
                    self.doing = progress.holding ? "Holding \(progress.megabits) Mbps to make sure" : "Trying \(progress.megabits) Mbps"
                    self.fraction = progress.fraction
                    self.steps = progress.steps
                } }
            }
        }
        guard self.stopper === stopper else { throw PCError.cancelled }
        history.add(result)
        Saved.write(history, "network")
        steps = result.steps
        return result
    }

    /// The decoder alone, as the knobs of the page say.
    func run(_ wish: DecoderWish) {
        begin(.decoder) { client, info, stopper in
            _ = try await self.decode(wish, client, info, self.setup, self.ability, stopper)
        }
    }

    /// The largest bitrate of PyroWave that this device holds, with the other knobs as they are.
    func findMost(_ wish: DecoderWish) {
        begin(.decoder) { client, info, stopper in
            let setup = self.setup, ability = self.ability
            var climb = DecoderClimb(start: wish.megabits), last: Plan?
            while let megabits = climb.next {
                var one = wish
                one.codec = .pyrowave; one.megabits = megabits
                last = one.plan(setup, ability: ability, pc: info)
                let result = try await self.decode(one, client, info, setup, ability, stopper)
                climb.saw(holds: result.holds)
            }
            guard let last else { return }
            self.add(title: "PyroWave, \(Self.shape(last))", sentence: climb.held > 0 ? "Holds up to \(climb.held) Mbps" : "Doesn’t hold \(DuoCore.Advice.leastForPyroWave) Mbps",
                     details: "The most that was found", holds: climb.held > 0)
        }
    }

    /// Has the PC make a clip for this wish, and decodes it: for as long as it is to last, and then shortly as fast as it goes.
    private func decode(_ wish: DecoderWish, _ client: PCClient, _ info: PCInfo, _ setup: Setup, _ ability: Ability, _ stopper: Stopper) async throws -> DecodeResult {
        let plan = wish.plan(setup, ability: ability, pc: info), what = "\(plan.codec.name) at \(plan.megabits) Mbps"
        // Which of PyroWave's two ways this device gets has to be known before it can be timed.
        if plan.codec == .pyrowave, UserDefaults.standard.object(forKey: "pyrowaveCompressed") == nil {
            doing = "Checking PyroWave on this device first"
            _ = try await Self.off { PyroCheck.run() }
        }
        guard self.stopper === stopper else { throw PCError.cancelled }
        doing = "The PC makes a clip of \(what)"
        let frames = try await Self.off { try client.clip(ClipWish(plan), stopper: stopper) }
        guard self.stopper === stopper else { throw PCError.cancelled }
        doing = "Decoding \(what)"
        let seconds = wish.seconds
        let result = try await Self.off { () -> DecodeResult in
            guard let paced = DecodeRun.run(frames, plan: plan, count: Int(seconds * Double(plan.fps)), paced: true, stopper: stopper, progress: { done in
                DispatchQueue.main.async { MainActor.assumeIsolated { if self.stopper === stopper { self.fraction = done } } }
            }), let fast = DecodeRun.run(frames, plan: plan, count: min(plan.fps * 2, 240), paced: false, stopper: stopper) else {
                throw PCError.refused("This device couldn't decode the clip of \(plan.codec.name).")
            }
            return DecodeJudge.judge(paced, fps: plan.fps, fast: fast)
        }
        guard self.stopper === stopper else { throw PCError.cancelled }
        fraction = nil
        let title = "\(plan.codec.name), \(Self.shape(plan)), \(plan.megabits) Mbps\(wish.long ? ", 1 minute" : "")"
        Log.shared.add("Decoder test: \(title): \(result.sentence). \(result.words)")
        add(title: title, sentence: result.sentence, details: ([result.words] + plan.notes.values.sorted()).joined(separator: ". "), holds: result.holds)
        return result
    }

    private static func shape(_ plan: Plan) -> String {
        "\(plan.size.text), \(plan.fps) fps, \(plan.fullColour ? "4:4:4" : "4:2:0")\(plan.hdr ? ", HDR" : "")"
    }
    private func add(title: String, sentence: String, details: String, holds: Bool) {
        runs.insert(Run(id: runs.count, title: title, sentence: sentence, details: details, holds: holds), at: 0)
    }

    private nonisolated static func off<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { done in DispatchQueue.global(qos: .userInitiated).async { done.resume(with: Result { try work() }) } }
    }

    // MARK: Setting

    func useCard() {
        guard let card, let advice = card.advice else { return }
        model.player.setups.use(advice.codec, megabits: advice.megabits, by: card.way)
        self.card?.used = true
    }

    /// The codec that is set on this way, and the bitrate that the network test advises for it.
    func advised(_ result: NetworkResult) -> (codec: Codec, megabits: Int) {
        let codec = Codec(rawValue: model.player.setups.setup(at: Place(screen, result.way), game: nil).choice(.codec)) ?? .hevc
        return (codec, DuoCore.Advice.megabits(network: result.advice, for: codec))
    }
    func use(_ result: NetworkResult) {
        let advised = advised(result)
        model.player.setups.use(advised.codec, megabits: advised.megabits, by: result.way)
    }
    func useWhenSlow(_ result: NetworkResult) {
        model.player.setups.set(.slowMegabits, to: .number(Double(advised(result).megabits)), at: Place(screen, .wireless), game: nil)
    }
    /// Whether it is set so already, for every game.
    func isUsed(_ result: NetworkResult) -> Bool {
        Int(model.player.setups.setup(at: Place(screen, result.way), game: nil).number(.megabits)) == advised(result).megabits
    }
    func isUsedWhenSlow(_ result: NetworkResult) -> Bool {
        Int(model.player.setups.setup(at: Place(screen, .wireless), game: nil).number(.slowMegabits)) == advised(result).megabits
    }

    // MARK: For pictures

    /// Made-up results. `words`: see `Staging`.
    func pose(_ words: [String]) {
        posedWay = .cable
        asked = true; missing = nil
        var info = PCInfo()
        info.duoShine = 1; info.codecs = -1; info.paired = true
        self.info = info
        func step(_ megabits: Int, lost: Double = 0, delay: Double = 1.2, good: Bool = true, held: Bool = false) -> StepResult {
            var step = StepResult()
            step.megabits = megabits; step.seconds = held ? 8 : 1; step.lost = lost; step.delay = delay; step.worst = delay + 0.9; step.pause = 9; step.good = good; step.held = held
            return step
        }
        let ladder = [step(100), step(200), step(300), step(450), step(600), step(800), step(1000), step(1200), step(1500), step(1800, lost: 2.41, delay: 4.8, good: false), step(1650, held: true)]
        var result = NetworkResult()
        result.way = .cable; result.held = 1650; result.advice = 1600; result.limit = .lost; result.top = 2300; result.pcLink = 2500; result.deviceLink = 2500; result.steps = ladder
        history = NetworkHistory()
        switch words.dropFirst().first {
        case "network":
            job = .network; doing = "Trying 1000 Mbps"; fraction = 0.45
            steps = Array(ladder.prefix(6))
        case "decoder":
            add(title: "PyroWave, 2420 × 1668, 120 fps, 4:4:4, HDR, 1600 Mbps", sentence: "Holds 120 fps, with 3.4 ms to spare", details: "4.9 ms a frame, 5.8 at worst, 0 of 600 late, 236 a second", holds: true)
            add(title: "PyroWave, 3840 × 2160, 120 fps, 4:4:4, HDR, 2000 Mbps", sentence: "Too slow for 120 fps: about 96", details: "24.1 ms a frame, 33.0 at worst, 121 of 600 late, 96 a second", holds: false)
        case "wifi":
            speed = WifiSpeed(rate: "2882", channel: "44", signal: "-48", date: Date(timeIntervalSinceNow: -180))
        default:
            history.add(result)
            steps = ladder
            card = Card(advice: DuoCore.Advice(network: 1600, decoder: [.pyrowave: 2000], codecs: [.pyrowave]), words: "The network sets the limit: this device would decode as much or more.", way: .cable)
        }
    }
}

/// Gives a stream's decoder the frames of a clip again and again, without drawing, and notes when each had its picture.
enum DecodeRun {
    /// `paced`: at the frame rate, as a stream hands them over, and one that comes while the decoder is three behind is left out, as
    /// there. Otherwise as fast as it takes them. Nil if there is no decoder for it.
    static func run(_ frames: [EncodedFrame], plan: Plan, count: Int, paced: Bool, stopper: Stopper, progress: (Double) -> Void = { _ in }) -> [DecodeTime]? {
        let decoder = VideoDecoder(queue: PictureQueue()) { nil }
        let times = Times()
        decoder.timing = { times.ready($0.number) }
        decoder.hurried = !paced
        guard !frames.isEmpty, decoder.start(codec: plan.codec, tenBit: plan.tenBit, fullColour: plan.fullColour, size: plan.size, fps: plan.fps) else { return nil }
        defer { decoder.stop() }
        let interval = 1_000_000 / Double(max(plan.fps, 1)), start = GameStream.now
        for i in 0..<count {
            if stopper.isStopped { break }
            let due = start + UInt64(Double(i) * interval), woke = GameStream.now
            if paced, due > woke { usleep(useconds_t(due - woke)) }
            // Never more in hand than a clip has frames of its own, so that each is known by its number.
            times.wait(forFewerThan: paced ? 6 : 4)
            let now = GameStream.now
            if paced, now > due + UInt64(3 * interval) { times.leftOut(at: due); continue }
            let frame = frames[i % frames.count]
            times.hand(frame.number, at: paced ? due : now)
            if !decoder.take(frame) { times.lose(frame.number) }
            // Not one picture after all this time: it isn't going to work.
            if times.isEmpty, now > start + 5_000_000 { return nil }
            if i % 60 == 0 { progress(Double(i) / Double(count)) }
        }
        decoder.drain()
        times.wait(forFewerThan: 1)
        return times.all
    }

    private final class Times: @unchecked Sendable {
        private let changed = NSCondition()
        private var list: [DecodeTime] = [], inHand: [Int: Int] = [:], done = 0

        func hand(_ number: Int, at time: UInt64) { changed.withLock { inHand[number] = list.count; list.append(DecodeTime(handed: time, ready: nil)) } }
        func leftOut(at time: UInt64) { changed.withLock { list.append(DecodeTime(handed: time, ready: nil)) } }
        func ready(_ number: Int) {
            let now = GameStream.now
            changed.withLock { if let i = inHand.removeValue(forKey: number) { list[i].ready = now; done += 1; changed.signal() } }
        }
        func lose(_ number: Int) { changed.withLock { inHand[number] = nil } }
        /// What hasn't come after a second never will.
        func wait(forFewerThan most: Int) {
            let end = Date(timeIntervalSinceNow: 1)
            changed.withLock {
                while inHand.count >= most, changed.wait(until: end) {}
                if inHand.count >= most { inHand = [:] }
            }
        }
        /// Not one picture yet.
        var isEmpty: Bool { changed.withLock { done == 0 } }
        var all: [DecodeTime] { changed.withLock { list } }
    }
}
