import CEngine
import Foundation
import XCTest
@testable import DuoCore

/// Plays a stream on paper: a PC that makes frames, a network, a decoder that takes one after the other, and a screen.
struct Journey {
    var seconds = 60.0, fps = 120.0, hertz = 120.0, style = Pacer.Style.even
    /// Milliseconds. How far the game's own frames are from a steady beat, how exact the PC's stamps are, and how long it encodes.
    var game = 0.0...0.0, stamps = -0.5...0.5, pc = 3.0...4.0
    /// How long a frame is on the air, how much later than that it may come (on average, with a long tail), and waits of the network: how long, how often.
    var air = 4.0, tail = 0.4, wait = 0.0...0.0, every = 0.0
    var decode = 4.5...4.9
    /// How long before a refresh the system asks for its frame.
    var notice = 9.7...10.0
    /// How many frames may be with the decoder, and how many may wait behind one before that is left out.
    var underway = 2, leavesOut = Waiting<Int>.mostBehind
    /// Whether the choice is put off, how long drawing takes from there, and how often it takes 6 ms longer (one in so many).
    var latches = false, draw = 1.5...2.5, slowDraw = 0
    var seed: UInt64 = 7

    struct Outcome {
        var shown = 0, repeated = 0, missed = 0, pause = 0.0, passed = Figures.Tally(), delay = 0.0, verdicts: [Verdict: Int] = [:], last = Figures.Reading()
        /// Refreshes without a new frame and frames without a refresh, a minute, beyond what the two rates make necessary.
        var hitches = 0.0
        var words: String { String(format: "%5.0f hitches a minute, %5.1f ms from the PC to the screen, %5d shown, %5d repeated, ", hitches, delay, shown, repeated) + passed.words + " \(verdicts)" }
    }
    struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }
    struct Frame { var taken: Double, stamp: UInt32, arrived: Double, work: Double }

    private func send(_ dice: inout Dice) -> [Frame] {
        var frames: [Frame] = [], at = 1000 + Double.random(in: 0...8, using: &dice), sent = 0.0, held = 0.0, next = every > 0 ? 1000 + every : .infinity
        while at < 1000 + seconds * 1000 {
            let taken = at + Double.random(in: game, using: &dice), out = taken + Double.random(in: pc, using: &dice)
            if out > next { held = next + Double.random(in: wait, using: &dice); next += every * Double.random(in: 0.7...1.3, using: &dice) }
            sent = max(out, sent, held) + air
            let arrived = max(frames.last?.arrived ?? 0, sent + 2 - log(Double.random(in: 1e-9...1, using: &dice)) * tail)
            frames.append(Frame(taken: taken, stamp: UInt32(truncatingIfNeeded: Int64((taken + Double.random(in: stamps, using: &dice)) * 90)), arrived: arrived, work: Double.random(in: decode, using: &dice)))
            at += 1000 / fps
        }
        return frames
    }

    func run() -> Outcome {
        var dice = Dice(state: seed), result = Outcome()
        let frames = send(&dice), figures = Figures()
        var plan = Plan(); plan.fps = 120; plan.codec = .pyrowave
        var waiting = Waiting<Int>(style: style, fps: plan.fps, figures: figures), judge = Judge(), latch = Latch()
        var landed = 0, taken = 0, busy: [(ready: Double, frame: Int)] = [], ends: [Double] = [], tick = 1000.0, told = 1000.0, before = Figures.Tally()
        func us(_ ms: Double) -> UInt64 { UInt64(ms * 1000) }
        /// Everything that happens up to a moment, in its order.
        func go(to now: Double) {
            while true {
                let take = taken < frames.count ? max(frames[taken].arrived, ends.count < underway ? 0 : ends[ends.count - underway]) : .infinity
                let finish = busy.first?.ready ?? .infinity, land = landed < frames.count ? frames[landed].arrived : .infinity
                let first = min(take, finish, land)
                guard first <= now else { return }
                if first == land {
                    var unit = DECODE_UNIT()
                    unit.frameNumber = Int32(landed + 1); unit.rtpTimestamp = frames[landed].stamp
                    unit.enqueueTimeUs = us(land); unit.receiveTimeUs = us(land - air)
                    figures.arrived(EncodedFrame(unit, codec: .pyrowave), codec: .pyrowave)
                    landed += 1
                    // The engine's own queue is full, and it throws everything in it away.
                    if landed - taken > 15 { while taken < landed { figures.passed(.decoder, at: us(land)); taken += 1 } }
                } else if first == finish {
                    let (ready, i) = busy.removeFirst()
                    figures.decoded(arrived: us(frames[i].arrived), ready: us(ready))
                    waiting.add(i, stamp: frames[i].stamp, arrived: us(frames[i].arrived), ready: us(ready))
                } else {
                    let i = taken; taken += 1
                    if leavesOut > 0, landed > i + leavesOut { waiting.leftOut(stamp: frames[i].stamp, arrived: us(frames[i].arrived), now: us(take)); continue }
                    ends.append(max(take, ends.last ?? 0) + frames[i].work)
                    busy.append((ends.last!, i))
                }
            }
        }
        while tick < seconds * 1000 + 800 {
            let asked = Double.random(in: notice, using: &dice), left = 1000 / hertz, pause = latches ? latch.wait(left: left * 1000) / 1000 : 0
            let notice = asked - pause, now = tick - notice, counts = tick > 8000
            go(to: now)
            if !counts { before = figures.read(now: us(now), roundTrip: 4).passed }
            if let i = waiting.next(at: us(tick), notice: notice * 1000, refresh: 1_000_000 / hertz) {
                figures.shown(at: us(tick), decode: 0, wait: 0)
                var drawing = Double.random(in: draw, using: &dice)
                if slowDraw > 0, Int.random(in: 1...slowDraw, using: &dice) == 1 { drawing += 6 }
                latch.drew(in: drawing * 1000)
                if pause + drawing > left { latch.missed(after: pause); if counts { result.missed += 1 } }
                if counts { result.shown += 1; result.delay += tick - frames[i].taken; result.pause += pause }
            } else if counts { result.repeated += 1 }
            if now >= told + 250 {
                told += 250
                result.last = figures.read(now: us(now), roundTrip: 4)
                if judge.look(at: result.last, plan: plan, now: now / 1000) == .settling { figures.forgetTroubles() } else { result.verdicts[judge.verdict, default: 0] += 1 }
            }
            tick += 1000 / hertz
        }
        for why in Passed.allCases { result.passed[why] = result.last.passed[why] - before[why] }
        let time = seconds - 7.2
        result.hitches = (Double(result.repeated + result.passed.sum) - abs(hertz - fps) * time) / time * 60
        result.delay /= Double(max(result.shown, 1)); result.pause /= Double(max(result.shown, 1))
        return result
    }
}

final class PaceTests: XCTestCase {
    /// The same way with other dice, so that the PC's beat and the screen's meet in every position.
    private func average(_ way: Journey, _ name: String, seeds: Int = 3) -> (hitches: Double, delay: Double, verdicts: [Verdict: Int], passed: [Passed: Int]) {
        var all = (hitches: 0.0, delay: 0.0, verdicts: [Verdict: Int](), passed: [Passed: Int]())
        for i in 1...seeds {
            var way = way
            way.seed = UInt64(i) * 977; way.seconds = 30
            let one = way.run()
            all.hitches += one.hitches / Double(seeds); all.delay += one.delay / Double(seeds)
            all.verdicts.merge(one.verdicts, uniquingKeysWith: +)
            for why in Passed.allCases { all.passed[why, default: 0] += one.passed[why] }
        }
        print(String(format: "PACE %@: %.0f hitches a minute, %.1f ms", name, all.hitches, all.delay), all.verdicts, all.passed)
        return all
    }

    /// No two clocks are quite the same, so the game's beat slowly passes the screen's. Once, frames were missed again and again for the
    /// seconds in which the two were almost at the same place: 55 times a minute at 119.98 fps, and 94 at 119.88, and the device got the blame.
    func testClocksThatDriftApart() {
        for (name, fps) in [("the same", 120.0), ("119.98", 119.98), ("119.88", 119.88), ("120.02", 120.02)] {
            let all = average(Journey(fps: fps), name)
            XCTAssertLessThan(all.hitches, 10, name); XCTAssertLessThan(all.delay, 34, name)
            XCTAssertEqual(Set(all.verdicts.keys), [.smooth], name)
        }
        let uneven = average(Journey(fps: 119.98, decode: 4.5...7), "decoding 4.5 to 7 ms")
        XCTAssertLessThan(uneven.hitches, 12); XCTAssertEqual(Set(uneven.verdicts.keys), [.smooth])
    }

    /// The decoder needs less than 5 ms. Whatever the network does, it isn't the device's fault.
    func testWhatTheNetworkHoldsBackIsNeverTheDevicesFault() {
        let ways = [("jitter", Journey(fps: 119.98, tail: 3)), ("short waits", Journey(fps: 119.98, wait: 14...19, every: 300)),
                    ("waits, then all at once", Journey(fps: 119.98, air: 0.5, wait: 25...35, every: 1000)), ("frames that take long on the air", Journey(fps: 119.98, air: 6.5, wait: 20...30, every: 500)),
                    ("soonest", Journey(style: .soonest, tail: 2)), ("soonest, a quiet network", Journey(fps: 119.98, style: .soonest))]
        for (name, way) in ways {
            let all = average(way, name)
            XCTAssertNil(all.verdicts[.device], name)
            XCTAssertEqual(all.passed[.decoder], 0, name)
            if way.style == .even { XCTAssertGreaterThan(all.passed[.network]!, all.passed[.screen]! * 3, name) }
        }
    }

    /// 9 to 10 ms are too much for 120 a second. Some frames have to go, and what is left may not fall behind.
    func testADecoderThatIsTooSlow() {
        let slow = average(Journey(decode: 9...10), "decoding 9 to 10 ms"), before = average(Journey(decode: 9...10, underway: 4, leavesOut: 0), "the same, as it was")
        XCTAssertEqual(Set(slow.verdicts.keys), [.device])
        XCTAssertGreaterThan(slow.passed[.decoder]!, slow.passed[.network]! * 10)
        XCTAssertLessThan(slow.delay, 75); XCTAssertGreaterThan(before.delay, 100)
        XCTAssertLessThan(slow.hitches, before.hitches)
    }

    /// The choice of the frame is put off until just before the system needs the picture.
    func testChoosingLate() {
        for (name, ahead) in [("asked one refresh ahead", 9.7...10.0), ("asked two ahead", 17.5...18.0)] {
            var saved = 0.0, hitches = (0.0, 0.0), missed = 0
            for seed in 1...6 {
                var way = Journey(seconds: 25, fps: 119.98, notice: ahead)
                way.seed = UInt64(seed) * 977
                let before = way.run(); way.latches = true; let after = way.run()
                saved += (before.delay - after.delay) / 6; hitches.0 += before.hitches / 6; hitches.1 += after.hitches / 6; missed += after.missed
            }
            print(String(format: "LATCH %@: %.1f ms sooner, %.0f hitches a minute after %.0f, %d missed", name, saved, hitches.1, hitches.0, missed))
            XCTAssertGreaterThan(saved, 3, name); XCTAssertLessThan(hitches.1, hitches.0 + 5, name); XCTAssertEqual(missed, 0, name)
        }
        // Where drawing is slow every other second, it is no worse than one that would have been late anyway.
        var way = Journey(seconds: 25, slowDraw: 240, seed: 977)
        way.latches = true
        let slow = way.run()
        print("LATCH slow now and then:", slow.missed, "missed, waits", slow.pause)
        XCTAssertLessThan(slow.missed, 10)
        // No time to spare, no wait.
        way.draw = 7.5...8.2
        XCTAssertLessThan(way.run().pause, 0.05)
    }

    func testTheLatch() {
        var latch = Latch()
        for _ in 0..<59 { latch.drew(in: 2000) }
        XCTAssertEqual(latch.wait(left: 8333), 0)               // it doesn't know enough yet
        latch.drew(in: 2500)
        XCTAssertEqual(latch.wait(left: 8333), 10)
        for _ in 0..<1000 { _ = latch.wait(left: 8333) }
        XCTAssertEqual(latch.pause, 8333 - 2500 - 1000, accuracy: 0.1)
        latch.missed(after: 0)
        XCTAssertEqual(latch.wait(left: 8333), 4833, accuracy: 0.1)
        for _ in 0..<60 { latch.drew(in: 2500) }
        latch.drew(in: 7000)                                    // one in a hundred may take longer
        XCTAssertEqual(latch.wait(left: 8333), 4833, accuracy: 0.1)
        for _ in 0..<20 { latch.missed(after: 1) }
        XCTAssertEqual(latch.wait(left: 8333), 0)
        XCTAssertEqual(latch.wait(left: -100), 0)
        for _ in 0..<119 { XCTAssertNil(latch.asked(ahead: 9000, refresh: 8333)) }
        XCTAssertNil(latch.asked(ahead: 9000, refresh: 8333))
        XCTAssertEqual(latch.asked(ahead: 9000, refresh: 8333)!, 1.08, accuracy: 0.01)
        var news: [Double] = []
        for _ in 0..<600 { if let now = latch.asked(ahead: 17500, refresh: 8333) { news.append(now) } }
        XCTAssertEqual(news.count, 1)                           // once for each change
    }

    func testAScreenThatIsTooSlow() {
        let all = average(Journey(hertz: 60), "a screen at 60")
        XCTAssertEqual(Set(all.verdicts.keys), [.device]); XCTAssertGreaterThan(all.passed[.screen]!, all.passed[.network]! * 10)
    }

    /// How long to wait: as long as it pays.
    func testTheWait() {
        var recent = Recent()
        for i in 0..<300 { recent.add(Double(i % 100) * 10) }       // 0 to 990. The first 60 are forgotten
        XCTAssertEqual(recent.middle, 600)
        XCTAssertEqual(recent.worthwhile(most: 12_500), 990)
        XCTAssertEqual(recent.worthwhile(most: 500), 500)
        for _ in 0..<240 { recent.add(1000) }                      // the old ones are forgotten
        XCTAssertEqual(recent.worthwhile(most: 12_500), 1000); XCTAssertEqual(recent.middle, 1000)
        recent.add(9000)                                           // one that is 8 ms later isn't worth 8 ms for all
        XCTAssertEqual(recent.worthwhile(most: 12_500), 1000)
        for i in 1...4 { recent.add(1000 + Double(i) * 300) }       // but a millisecond for four is
        XCTAssertEqual(recent.worthwhile(most: 12_500), 2200)
    }
}
