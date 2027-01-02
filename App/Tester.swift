import DuoCore
import Observation
import UIKit

/// *Find the best settings*: tests the network, then what this device decodes, and says what to set. Only the network's results are kept
/// beyond a visit: they tell later whether a bitrate is more than Wi-Fi carries.
@MainActor @Observable
final class Tester {
    /// What it came to.
    struct Card { var advice: DuoCore.Advice?, words: String, way: Way, used = false }

    private(set) var isRunning = false
    /// What is tried now, and how far along it is, where that is known.
    private(set) var doing = ""
    private(set) var fraction: Double?
    private(set) var card: Card?
    /// Why the last run didn't finish.
    private(set) var problem: String?
    /// Why it can't run, and whether the PC has been asked.
    private(set) var missing: String?
    private(set) var asked = false

    @ObservationIgnored private var pc: PC?
    @ObservationIgnored private var info: PCInfo?
    @ObservationIgnored private var stopper: Stopper?
    @ObservationIgnored private var posed = false

    private var model: Model { .shared }

    // MARK: What is tested

    private var screen: DuoCore.Screen { UIDevice.current.userInterfaceIdiom == .pad ? .iPad : model.hinge == .closed ? .outer : .inner }
    /// By which way the PC is reached now.
    private var way: Way { pc.map { model.player.way(to: $0) } ?? model.player.way }
    private var setup: Setup { model.player.setups.setup(at: Place(screen, way), game: nil) }
    private var ability: Ability { model.player.ability(on: AboutView.screen, folds: model.hinge != nil) }

    /// Asks the PC whether it can be tested with.
    func look(at pc: PC?) async {
        // A picture's PC isn't there to be asked.
        guard !isRunning, !posed, !Staging.isOn else { return }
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

    // MARK: The run

    private func begin(_ work: @escaping @MainActor (PCClient, PCInfo, Stopper) async throws -> Void) {
        guard !isRunning, model.player.phase == .idle, let pc, let info, var client = model.client(pc) else { return }
        client.securePort = info.securePort
        let asking = client, stopper = Stopper()
        self.stopper = stopper
        isRunning = true
        problem = nil; doing = ""; fraction = nil
        model.testing = true
        UIApplication.shared.isIdleTimerDisabled = true
        Task {
            do { try await work(asking, info, stopper) } catch {
                if self.stopper === stopper, (error as? PCError) != .cancelled {
                    let words = (error as? PCError)?.message ?? error.localizedDescription
                    Log.shared.add("Test: \(words)")
                    self.problem = words
                }
            }
            if self.stopper === stopper { self.end() }
        }
    }

    private func end() {
        stopper = nil; isRunning = false; doing = ""; fraction = nil
        model.testing = false
        if model.player.phase == .idle { UIApplication.shared.isIdleTimerDisabled = false }
    }

    func stop() {
        guard isRunning else { return }
        stopper?.stop()
        Log.shared.add("Test stopped")
        end()
    }

    /// The network test, then the decoder with PyroWave up to what the network carries.
    func findBest() {
        begin { client, info, stopper in
            self.card = nil
            let way = self.way, setup = self.setup, ability = self.ability
            let result = try await self.network(client, info, way, setup, ability, stopper)
            guard result.held > 0 else { self.card = Card(advice: nil, words: result.words, way: way); return }
            var find = BestFind(network: result.advice, codecs: DuoCore.Advice.codecs(ability, info))
            while let ask = find.next {
                self.fraction = nil
                let plan = Plan(setup.trying(ask.codec, megabits: ask.megabits), ability: ability, pc: info)
                find.saw(holds: try await self.decode(plan, client, stopper).holds)
            }
            self.card = Card(advice: find.advice, words: find.words, way: way)
            Log.shared.add("Best settings by \(way.name): \(find.advice.map { "\($0.codec.name), \($0.megabits) Mbps" } ?? "none"). \(find.words)")
        }
    }

    private func network(_ client: PCClient, _ info: PCInfo, _ way: Way, _ setup: Setup, _ ability: Ability, _ stopper: Stopper) async throws -> NetworkResult {
        doing = "Testing the network"
        let fps = Plan(setup, ability: ability, pc: info).fps, protection = Int(setup.number(.protection))
        let result = try await Self.off {
            try NetworkTest.run(client, info: info, way: way, fps: fps, protection: protection, stopper: stopper) { progress in
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    guard self.stopper === stopper else { return }
                    self.doing = progress.holding ? "Holding \(progress.megabits) Mbps to make sure" : "Trying \(progress.megabits) Mbps"
                    self.fraction = progress.fraction
                } }
            }
        }
        guard self.stopper === stopper else { throw PCError.cancelled }
        var history: NetworkHistory = Saved.read("network") ?? NetworkHistory()
        history.add(result)
        Saved.write(history, "network")
        return result
    }

    /// Has the PC make a clip for this plan, and decodes it: for five seconds, and then shortly as fast as it goes.
    private func decode(_ plan: Plan, _ client: PCClient, _ stopper: Stopper) async throws -> DecodeResult {
        let what = "\(plan.codec.name) at \(plan.megabits) Mbps"
        // Which of PyroWave's two ways this device gets has to be known before it can be timed.
        if plan.codec == .pyrowave, UserDefaults.standard.object(forKey: "pyrowaveCompressed") == nil {
            doing = "Checking PyroWave on this device first"
            let check = try await Self.off { PyroCheck.run() }
            Log.shared.add("Check: \(check.name): \(String(format: "%.2f / %.2f ms", check.typical, check.slow)) \(check.note ?? "")")
        }
        guard self.stopper === stopper else { throw PCError.cancelled }
        doing = "The PC makes a clip of \(what)"
        let frames = try await Self.off { try client.clip(ClipWish(plan), stopper: stopper) }
        guard self.stopper === stopper else { throw PCError.cancelled }
        doing = "Decoding \(what)"
        let result = try await Self.off { () -> DecodeResult in
            guard let paced = DecodeRun.run(frames, plan: plan, count: 5 * plan.fps, paced: true, stopper: stopper, progress: { done in
                DispatchQueue.main.async { MainActor.assumeIsolated { if self.stopper === stopper { self.fraction = done } } }
            }), let fast = DecodeRun.run(frames, plan: plan, count: min(plan.fps * 2, 240), paced: false, stopper: stopper) else {
                throw PCError.refused("This device couldn't decode the clip of \(plan.codec.name).")
            }
            return DecodeJudge.judge(paced, fps: plan.fps, fast: fast)
        }
        guard self.stopper === stopper else { throw PCError.cancelled }
        fraction = nil
        Log.shared.add("Decoder test: \(what), \(plan.size.text), \(plan.fps) fps, \(plan.fullColour ? "4:4:4" : "4:2:0")\(plan.hdr ? ", HDR" : ""): \(result.sentence). \(result.words)")
        return result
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

    // MARK: For pictures

    /// A made-up result. `words`: see `Staging`.
    func pose(_ words: [String]) {
        posed = true; asked = true; missing = nil
        if words.contains("running") { isRunning = true; doing = "Trying 1000 Mbps"; fraction = 0.45; return }
        card = Card(advice: DuoCore.Advice(network: 1600, decoder: [.pyrowave: 2000], codecs: [.pyrowave]), words: "The network sets the limit: this device would decode as much or more.", way: .cable)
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
