import CEngine
import Foundation

// The network test, as it is run: asked of DuoShine at `/duoshine/trial`, with the packets counted by the engine's own receiver.

private struct TrialWish: Encodable {
    var action: String
    var token: String?, step: UInt32?, kilobits: Int?, fps: Int?, milliseconds: Int?, wireless: Bool?, protection: Int?
}

private struct TrialAnswer: Decodable {
    var port: UInt16?, token: String?, link: Int?, most: Int?, started: Bool?, closed: Bool?, refused: String?
}

extension PCClient {
    /// The words of DuoShine for why it won't, or for anything it can't be asked.
    static let tooOld = "This DuoShine can't test the network or make clips. Update DuoShine on the PC."

    fileprivate func trial(_ wish: TrialWish, timeout: UInt32 = 4000) throws(PCError) -> TrialAnswer {
        guard pc.paired else { throw .notPaired }
        let answer = try send("/duoshine/trial", pinned: pc.id, post: try? JSONEncoder().encode(wish), timeout: timeout)
        if answer.status == 404 { throw .refused(Self.tooOld) }
        if answer.status == 401 { throw .notPaired }
        guard answer.status == 200, let read = try? JSONDecoder().decode(TrialAnswer.self, from: answer.body) else { throw .confused("DuoShine's answer") }
        if let why = read.refused { throw .refused(why) }
        return read
    }
}

/// Where the test stands, told after every step.
public struct NetworkProgress: Equatable, Sendable {
    /// What is tried next, and whether it is held for a while to make sure.
    public var megabits = 0, holding = false
    /// How far along it is, 0 to 1, going by the usual half minute.
    public var fraction = 0.0
    public var steps: [StepResult] = []
}

public enum NetworkTest {
    static let usual = 30.0

    /// Runs a whole test, which takes about half a minute. Blocks, so call from a background task. `stopper` ends it at once, with
    /// `PCError.cancelled`. `fps`: the screen's frame rate. `protection`: the setting's loss protection for this way.
    /// The PC is told to stop, whatever happens.
    public static func run(_ client: PCClient, info: PCInfo, way: Way, fps: Int = 120, protection: Int = 20, stopper: Stopper? = nil,
                           progress: (NetworkProgress) -> Void = { _ in }) throws(PCError) -> NetworkResult {
        guard info.duoShine != nil else { throw .refused("The network test needs DuoShine on the PC.") }
        var client = client
        client.securePort = info.securePort
        client.stopper = stopper
        let stopper = stopper ?? Stopper()
        let opened = try client.trial(TrialWish(action: "open"))
        guard let port = opened.port, let token = opened.token, token.count == 32 else { throw .confused("DuoShine's answer") }
        // Told to stop even when this was cancelled, which the client's own stopper would forbid.
        var closer = client
        closer.stopper = nil
        defer { _ = try? closer.trial(TrialWish(action: "close", token: token), timeout: 1500) }
        guard let trial = duo_trial_open(client.pc.address, port, token, stopper.flag) else { throw .refused("This device couldn't open a connection for the test.") }
        defer { duo_trial_close(trial) }
        func check() throws(PCError) { if duo_is_cancelled(stopper.flag) { throw .cancelled } }
        guard duo_trial_heard(trial, 3000) else {
            try check()
            throw .refused("Nothing comes back from the PC. A firewall on the PC may be blocking UDP port \(port).")
        }

        var result = NetworkResult()
        result.way = way
        result.pcLink = opened.link
        result.deviceLink = Links.megabits(to: client.pc.address)
        var climb = Climb(most: Climb.most(by: way, pcLink: result.pcLink, deviceLink: result.deviceLink))
        result.top = climb.top
        var judge = StepJudge(fps: fps)
        Log.shared.add("Network test by \(way.name): links \(Links.words), the PC's \(opened.link.map { "\($0) Mbps" } ?? "unknown"), up to \(climb.top) Mbps")
        let begun = Date()
        var number: UInt32 = 0

        while let ask = climb.ask {
            try check()
            progress(NetworkProgress(megabits: ask.megabits, holding: ask.holding, fraction: min(Date().timeIntervalSince(begun) / Self.usual, 0.97), steps: result.steps))
            number += 1
            var data = StepData()
            data.megabits = ask.megabits
            data.milliseconds = Int(ask.seconds * 1000)
            data.fps = fps
            data.protection = protection
            // The PC adds the repair data on top of what it is told.
            let kilobits = max(1, min(opened.most ?? 2_400_000, ask.megabits * 100_000 / (100 + protection)))
            data.perBurst = Cut.packets(kilobits: kilobits, protection: protection, fps: fps)
            let cut = Cut(packets: data.perBurst, protection: protection)
            duo_trial_begin(trial, number, Int32(cut.blocks), UInt32(data.milliseconds), Int32(ask.megabits * 1000))
            var tries = 0
            while true {
                do throws(PCError) {
                    _ = try client.trial(TrialWish(action: "step", token: token, step: number, kilobits: kilobits, fps: fps, milliseconds: data.milliseconds, wireless: way == .wireless, protection: protection))
                    break
                } catch {
                    // The step before may still be on its way out for a moment.
                    guard case .refused = error, tries < 10 else { throw error }
                    tries += 1
                    usleep(100_000)
                }
            }
            var step = duo_step()
            var bursts: UnsafePointer<duo_burst>?
            guard duo_trial_wait(trial, number, UInt32(data.milliseconds + 8000), &step, &bursts), let bursts else {
                try check()
                throw .refused("The PC's test data didn't arrive in time.")
            }
            data.packets = Int(step.packets)
            data.sentPackets = step.ended ? Int(step.sent_packets) : nil
            data.sentBursts = step.ended ? Int(step.sent_bursts) : nil
            data.ping = step.quiet_ms < 0 ? nil : step.quiet_ms
            data.loadedPing = step.loaded_ms < 0 ? nil : step.loaded_ms
            data.bursts = (0..<Int(step.bursts)).map { i in
                let one = bursts[i]
                guard one.count > 0 else { return Burst() }
                let got = withUnsafeBytes(of: one.blocks) { raw in (0..<cut.blocks).map { Int(raw.load(fromByteOffset: $0 * 2, as: UInt16.self)) } }
                return Burst(sent: Int64(bitPattern: one.sent), first: Int64(bitPattern: one.first), last: Int64(bitPattern: one.last), count: Int(one.count), got: got)
            }

            var (seen, problem) = judge.see(data)
            seen.held = ask.holding
            result.steps.append(seen)
            result.ping = [result.ping, data.ping].compactMap { $0 }.min()
            Log.shared.add(seen.line + (problem.map { ", \($0.rawValue)" } ?? ""))
            climb.saw(problem)
        }
        result.held = climb.held
        result.limit = climb.limit
        result.advice = NetworkResult.advice(for: climb.held, by: way)
        result.date = Date()
        Log.shared.add("Network test: held \(result.held) Mbps, advice \(result.advice). \(result.words)")
        progress(NetworkProgress(megabits: result.held, holding: false, fraction: 1, steps: result.steps))
        return result
    }
}

extension StepResult {
    /// For the report, and for `duo-probe`.
    public var line: String {
        String(format: "%d Mbps%@: %.1f arrived, %.2f%% lost, %.2f%% broken, delay %.1f ms (%.1f at worst), longest pause %.0f ms%@%@",
               megabits, held ? " held \(Int(seconds)) s" : "", arrived, lost, broken, delay, worst, pause,
               loadedPing.map { String(format: ", round trip %.1f ms under load", $0) } ?? "", pcShort ? ", the PC sent less" : "")
    }
}
