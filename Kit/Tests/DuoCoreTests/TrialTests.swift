import CEngine
import XCTest
@testable import DuoCore

/// A step as it would be counted: bursts of `size` packets at 120 a second, each complete `delay` ms after it was sent.
private func step(_ megabits: Int = 100, bursts: Int = 120, size: Int = 50, at: Double = 0, drift: Double = 0,
                  delay: (Int) -> Double = { _ in 2 }, got: (Int) -> [Int]? = { _ in nil }) -> StepData {
    var data = StepData()
    data.megabits = megabits; data.milliseconds = bursts * 1000 / 120; data.perBurst = size
    let cut = Cut(packets: size, protection: 20)
    data.bursts = (0..<bursts).map { i in
        let seconds = at + Double(i) / 120
        // The PC's clock is elsewhere, and `drift` ms a second faster or slower.
        let sent = Int64(seconds * 1e9) + 5_000_000_000_000
        let first = Int64((seconds * 1000 + delay(i) + drift * seconds) * 1e6)
        let counts = got(i) ?? Cut.sizes(size, cut.blocks)
        if counts.reduce(0, +) == 0 { return Burst() }
        return Burst(sent: sent, first: first, last: first + 1_000_000, count: size, got: counts)
    }
    data.packets = data.bursts.reduce(0) { $0 + $1.got.reduce(0, +) }
    data.sentPackets = bursts * size; data.sentBursts = bursts
    return data
}

final class NetworkTestTests: XCTestCase {
    func testAFrameIsCutAsDuoShineCutsIt() {
        XCTAssertEqual(Cut(packets: 60, protection: 20), Cut(packets: 60, protection: 20))
        XCTAssertEqual([Cut(packets: 60, protection: 20).blocks, Cut(packets: 60, protection: 20).percent], [1, 20])
        XCTAssertEqual([Cut(packets: 1000, protection: 20).blocks, Cut(packets: 1000, protection: 20).percent], [4, 20])
        // More than four blocks of 212 data packets: less protection, and above four of 255 none at all.
        XCTAssertEqual([Cut(packets: 1100, protection: 20).blocks, Cut(packets: 1100, protection: 20).percent], [4, 11])
        XCTAssertEqual([Cut(packets: 2130, protection: 20).blocks, Cut(packets: 2130, protection: 20).percent], [4, 0])
        XCTAssertEqual(Cut.sizes(10, 4), [3, 2, 3, 2])
        XCTAssertEqual(Cut.packets(kilobits: 100_000, protection: 20, fps: 120), 89)
    }

    func testLossAndBrokenBurstsAreToldApart() {
        var judge = StepJudge(fps: 120)
        // Five packets of 50 gone: the repair data has ten.
        let mended = judge.see(step(got: { $0 == 7 ? [45] : nil }))
        XCTAssertEqual(mended.result.broken, 0)
        XCTAssertEqual(mended.result.lost, 5.0 / 6000 * 100, accuracy: 0.001)
        XCTAssertNil(mended.problem)
        XCTAssertEqual(mended.result.arrived, Double(5995 * 1408 * 8) / 1e6, accuracy: 0.5)
        // One whole burst gone, and one past mending.
        let broken = judge.see(step(at: 1, got: { $0 == 3 ? [0] : $0 == 9 ? [30] : nil }))
        XCTAssertEqual(broken.result.broken, 2.0 / 120 * 100, accuracy: 0.001)
        XCTAssertEqual(broken.problem, .lost)
        XCTAssertGreaterThan(broken.result.pause, 14)
    }

    func testOneStrayBurstIsNobodysFault() {
        var judge = StepJudge(fps: 120)
        XCTAssertNil(judge.see(step(got: { $0 == 3 ? [0] : nil })).problem)
        // Held for 8 s, 0.3% of 960 bursts are two.
        XCTAssertNil(judge.see(step(bursts: 960, at: 2, got: { $0 == 3 || $0 == 500 ? [0] : nil })).problem)
        XCTAssertEqual(judge.see(step(bursts: 960, at: 12, got: { $0 == 3 || $0 == 500 || $0 == 700 ? [0] : nil })).problem, .lost)
    }

    func testDelayIsCountedWithoutTheDriftOfTheClocks() {
        var judge = StepJudge(fps: 120)
        for i in 0..<6 {
            let seen = judge.see(step(at: Double(i) * 1.2, drift: 0.05))
            // In the first seconds it can't be told yet, and matters little.
            XCTAssertLessThan(seen.result.delay, 0.2, "step \(i)")
            XCTAssertNil(seen.problem)
        }
        // A queue that fills up.
        let queued = judge.see(step(at: 8, drift: 0.05, delay: { 2 + Double($0) * 0.3 }))
        XCTAssertEqual(queued.problem, .delay)
        XCTAssertGreaterThan(queued.result.delay, 1000.0 / 120)
        XCTAssertGreaterThan(queued.result.worst, queued.result.delay)
    }

    func testAPCThatCantSendIsNotTheNetworksFault() {
        var judge = StepJudge(fps: 120)
        var data = step(2400)
        data.sentBursts = 60; data.sentPackets = 3000
        data.bursts = Array(data.bursts.prefix(60)); data.packets = 3000
        let seen = judge.see(data)
        XCTAssertEqual(seen.problem, .pc)
        XCTAssertEqual(seen.result.lost, 0)
        XCTAssertTrue(seen.result.pcShort)
        // Nothing at all, and not even the end.
        var nothing = StepData(); nothing.megabits = 100
        XCTAssertEqual(judge.see(nothing).result.lost, 100)
        XCTAssertEqual(judge.see(nothing).problem, .lost)
    }

    /// Runs a climb against a network that carries `carries` Mbps.
    private func climb(_ carries: Int, most: Int = 2400) -> (Climb, [Climb.Ask]) {
        var climb = Climb(most: most), asked: [Climb.Ask] = []
        while let ask = climb.ask { asked.append(ask); climb.saw(ask.megabits <= carries ? nil : .lost); if asked.count > 30 { break } }
        return (climb, asked)
    }

    func testTheClimbFindsWhatIsCarriedAndHoldsIt() {
        let (all, rungs) = climb(10_000)
        XCTAssertEqual(rungs.map(\.megabits), Climb.ladder + [2400])
        XCTAssertEqual(rungs.last, Climb.Ask(megabits: 2400, seconds: 8, holding: true))
        XCTAssertEqual(all.held, 2400); XCTAssertEqual(all.limit, .nothing)

        let (some, asked) = climb(700)
        XCTAssertEqual(asked.map(\.megabits), [100, 200, 300, 450, 600, 800, 800, 700, 750, 700])
        XCTAssertEqual(some.held, 700); XCTAssertEqual(some.limit, .lost)
        // About half a minute at most.
        XCTAssertLessThan(asked.map(\.seconds).reduce(0, +), 20)

        XCTAssertEqual(climb(50).0.held, 50)
        XCTAssertEqual(climb(0).0.held, 0)
        XCTAssertEqual(climb(10_000, most: 950).1.map(\.megabits), [100, 200, 300, 450, 600, 800, 950, 950])
        XCTAssertEqual(climb(10_000, most: 950).0.limit, .link)
    }

    func testOneBadStepCanBeChanceAndAHeldOneCanFail() {
        var climb = Climb()
        climb.saw(nil); climb.saw(.lost)
        XCTAssertEqual(climb.ask?.megabits, 200)
        climb.saw(nil)
        XCTAssertEqual(climb.ask?.megabits, 300)
        // 300 holds as a step, fails when held: the next good one below is held.
        climb.saw(nil); climb.saw(.delay); climb.saw(.delay)
        climb.saw(.delay); climb.saw(.delay)
        XCTAssertEqual(climb.ask, Climb.Ask(megabits: 300, seconds: 8, holding: true))
        climb.saw(.lost)
        XCTAssertEqual(climb.ask, Climb.Ask(megabits: 200, seconds: 8, holding: true))
        climb.saw(nil)
        XCTAssertNil(climb.ask)
        XCTAssertEqual(climb.held, 200); XCTAssertEqual(climb.limit, .delay)
    }

    func testByCableTheLinksSetTheTop() {
        XCTAssertEqual(Climb.most(by: .cable, pcLink: 2500, deviceLink: 1000), 950)
        XCTAssertEqual(Climb.most(by: .cable, pcLink: 2500, deviceLink: nil), 2375)
        XCTAssertEqual(Climb.most(by: .cable, pcLink: 100, deviceLink: 1000), 800)
        XCTAssertEqual(Climb.most(by: .cable, pcLink: nil, deviceLink: nil), 2400)
        XCTAssertEqual(Climb.most(by: .wireless, pcLink: 1000, deviceLink: 866), 2400)
    }

    func testAdviceIsABitUnderAndCanBeSet() {
        XCTAssertEqual(NetworkResult.advice(for: 700, by: .wireless), 500)
        XCTAssertEqual(NetworkResult.advice(for: 700, by: .cable), 600)
        XCTAssertEqual(NetworkResult.advice(for: 2400, by: .cable), 2200)
        XCTAssertEqual(NetworkResult.advice(for: 0, by: .wireless), 10)
    }

    func testTheLastFiveAreKeptByTheWay() throws {
        var history = NetworkHistory()
        for i in 1...7 { var one = NetworkResult(); one.held = i; one.steps = [StepResult()]; history.add(one) }
        var cable = NetworkResult(); cable.way = .cable; history.add(cable)
        XCTAssertEqual(history.all(.wireless).map(\.held), [7, 6, 5, 4, 3])
        XCTAssertEqual(history.latest(.cable)?.way, .cable)
        XCTAssertEqual(try JSONDecoder().decode(NetworkHistory.self, from: JSONEncoder().encode(history)), history)
    }

    func testThisDevicesInterfacesAreListed() {
        for link in Links.all() { XCTAssertFalse(link.interface.isEmpty) }
    }
}

final class ClipTests: XCTestCase {
    private func nal(_ type: UInt8, _ body: [UInt8]) -> [UInt8] { [0, 0, 0, 1, type << 1, 1] + body }
    private func clip(_ frames: [[UInt8]]) -> Data {
        func word(_ x: Int) -> Data { withUnsafeBytes(of: UInt32(x).littleEndian) { Data($0) } }
        var data = Data("DUOC".utf8) + word(frames.count)
        for (i, frame) in frames.enumerated() { data += word(frame.count) + word(i == 0 ? 1 : 0) + Data(frame) }
        return data
    }
    private func bytes(_ frame: EncodedFrame) -> [UInt8] { [UInt8](UnsafeRawBufferPointer(start: frame.data, count: frame.length)) }

    func testAFrameOfAClipIsAsAStreamGivesIt() throws {
        let vps = nal(32, [11, 12]), sps = nal(33, [13, 14, 15]), pps = nal(34, [16]), slice = nal(19, [21, 22, 23, 24]), second = nal(19, [25])
        let aud = nal(35, [80]), sei = nal(39, [5, 5]), later = nal(1, [31, 32])
        let key = aud + vps + sps + sei + pps + sei + slice + second + [0]
        let frames = try XCTUnwrap(Clip.read(clip([key, aud + later, pps + later]), codec: .hevc, fps: 60, hdr: true))
        XCTAssertEqual(frames.count, 3)
        XCTAssertEqual(frames.map(\.isKey), [true, false, false])
        XCTAssertEqual(frames[0].parameterSets, [Array(vps.dropFirst(4)), Array(sps.dropFirst(4)), Array(pps.dropFirst(4))])
        XCTAssertEqual(bytes(frames[0]), [0, 0, 0, 6] + slice.dropFirst(4) + [0, 0, 0, 3] + second.dropFirst(4))
        XCTAssertEqual(bytes(frames[1]), [0, 0, 0, 4] + later.dropFirst(4))
        XCTAssertEqual(bytes(frames[2]), bytes(frames[1]))
        XCTAssertEqual(frames[0].wireBytes, key.count)
        XCTAssertEqual(frames[2].stamp, 3000)
        XCTAssertTrue(frames[0].hdr)

        // The same as from the engine's pieces.
        var pieces: [[UInt8]] = [vps, sps, pps, slice + second + [0]]
        let types = [BUFFER_TYPE_VPS, BUFFER_TYPE_SPS, BUFFER_TYPE_PPS, BUFFER_TYPE_PICDATA]
        var entries = pieces.indices.map { i in LENTRY(next: nil, data: nil, length: Int32(pieces[i].count), bufferType: Int32(types[i])) }
        let held = pieces.indices.map { i -> UnsafeMutablePointer<CChar> in
            let copy = UnsafeMutablePointer<CChar>.allocate(capacity: pieces[i].count)
            pieces[i].withUnsafeBytes { UnsafeMutableRawPointer(copy).copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
            return copy
        }
        defer { held.forEach { $0.deallocate() } }
        entries.withUnsafeMutableBufferPointer { list in
            for i in 0..<list.count { list[i].data = held[i]; list[i].next = i + 1 < list.count ? list.baseAddress! + i + 1 : nil }
            var unit = DECODE_UNIT()
            unit.frameType = FRAME_TYPE_IDR
            unit.fullLength = Int32(pieces.map(\.count).reduce(0, +))
            unit.bufferList = list.baseAddress
            let streamed = EncodedFrame(unit, codec: .hevc)
            XCTAssertEqual(streamed.parameterSets, frames[0].parameterSets)
            XCTAssertEqual(bytes(streamed), bytes(frames[0]))
        }
        pieces = []
    }

    func testOtherCodecsAreHandedOnWholeAndBrokenClipsNotAtAll() throws {
        let frame: [UInt8] = [0, 5, 208, 2, 0, 0, 0, 0, 0, 0, 1, 9]
        let read = try XCTUnwrap(Clip.read(clip([frame]), codec: .pyrowave, fps: 120, hdr: false))
        XCTAssertEqual(bytes(read[0]), frame)
        XCTAssertEqual(read[0].parameterSets, [])
        XCTAssertNil(Clip.read(Data(#"{"refused": "no"}"#.utf8), codec: .hevc, fps: 60, hdr: false))
        XCTAssertNil(Clip.read(clip([frame]).dropLast(), codec: .av1, fps: 60, hdr: false))
        XCTAssertNil(Clip.read(Data("DUOC".utf8) + Data([9, 0, 0, 0]), codec: .av1, fps: 60, hdr: false))
        XCTAssertNil(Clip.read(clip([[1, 2, 3]]), codec: .hevc, fps: 60, hdr: false))
    }

    func testWhatIsAskedStaysWithinWhatDuoShineTakes() throws {
        XCTAssertEqual(ClipWish.picture(megabits: 20, protection: 20, channels: 2), 15_308)
        XCTAssertEqual(ClipWish(codec: .pyrowave, size: Size(3840, 2160), fps: 60, kilobits: 2_400_000, frames: 64).frames, 40)
        XCTAssertEqual(ClipWish(codec: .hevc, size: Size(1920, 1080), fps: 120, kilobits: 100).kilobits, 500)
        var plan = Plan()
        plan.codec = .pyrowave; plan.tenBit = true; plan.fps = 120; plan.megabits = 800
        let wish = ClipWish(plan)
        XCTAssertEqual([wish.bits, wish.fps, wish.kilobits], [10, 120, ClipWish.picture(megabits: 800, protection: 20, channels: 2)])
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(wish)) as? [String: Any])
        XCTAssertEqual(sent["action"] as? String, "clip")
        XCTAssertEqual(Set(sent.keys), ["action", "codec", "width", "height", "fps", "kilobits", "bits", "fullColour", "hdr", "frames"])
    }
}

final class DecoderTestTests: XCTestCase {
    /// `seconds` at 120 fps, each frame ready so many milliseconds after it was handed over.
    private func run(_ seconds: Double = 3, took: (Int) -> Double?) -> DecodeResult {
        DecodeJudge.judge((0..<Int(seconds * 120)).map { i in
            let handed = UInt64(i) * 1_000_000 / 120 + 1000
            return DecodeTime(handed: handed, ready: took(i).map { handed + UInt64($0 * 1000) })
        }, fps: 120)
    }

    func testAQuickOneHolds() {
        let result = run { $0 < 4 ? 30 : 4 }
        XCTAssertTrue(result.holds)
        XCTAssertEqual(result.usual, 4, accuracy: 0.01)
        XCTAssertEqual(result.could, 250, accuracy: 2)
        XCTAssertEqual(result.late, 0)
        XCTAssertNil(result.slower)
    }

    func testOneThatWorksOnSeveralAtOnceMayTakeLongerThanAFrame() {
        let result = run { _ in 20 }
        XCTAssertTrue(result.holds)
        XCTAssertGreaterThan(result.could, 115)
    }

    func testOneThatFallsBehindOrDropsFramesDoesNotHold() {
        // 10 ms a frame, one after the other, is 100 a second.
        let behind = run { 10 + Double($0) * (10 - 1000.0 / 120) }
        XCTAssertFalse(behind.holds)
        XCTAssertGreaterThan(behind.behind, 100)
        XCTAssertEqual(behind.could, 100, accuracy: 2)
        XCTAssertFalse(run { $0 % 20 == 0 ? nil : 4 }.holds)
        XCTAssertFalse(run { $0 % 20 == 0 ? 30 : 4 }.holds)
        XCTAssertFalse(run { _ in nil }.holds)
    }

    func testALongRunShowsHeat() {
        let result = run(30) { 4 + Double($0) / 3600 }
        XCTAssertEqual(result.slower ?? 0, 20, accuracy: 3)
        XCTAssertTrue(result.words.contains("slower"))
    }

    private func climb(_ holds: Int, start: Int?) -> (held: Int, clips: [Int]) {
        var climb = DecoderClimb(start: start), clips: [Int] = []
        while let next = climb.next, clips.count < 20 { clips.append(next); climb.saw(holds: next <= holds) }
        return (climb.held, clips)
    }

    func testTheLargestBitrateIsFoundWithFewClips() {
        for holds in DecoderClimb.steps + [0] {
            for start in [nil, 10, 400, 2400] {
                let found = climb(holds, start: start)
                XCTAssertEqual(found.held, holds, "from \(start ?? 800)")
                XCTAssertLessThanOrEqual(found.clips.count, 6, "\(holds) from \(start ?? 800): \(found.clips)")
                XCTAssertEqual(Set(found.clips).count, found.clips.count)
            }
        }
        XCTAssertEqual(climb(800, start: nil).clips, [800, 1200, 1000])
        XCTAssertEqual(climb(5000, start: 650).clips.first, 600)
        // Nothing above what the network carries, and nothing at all where that is under 300.
        var capped = DecoderClimb(start: 700, most: 700)
        XCTAssertEqual(capped.next, 700)
        capped.saw(holds: true)
        XCTAssertNil(capped.next)
        XCTAssertEqual(capped.held, 700)
        XCTAssertNil(DecoderClimb(most: 250).next)
    }

    func testTheAdviceIsTheLowerOfBothTests() throws {
        let all: [Codec] = [.h264, .hevc, .pyrowave]
        let fast = try XCTUnwrap(Advice(network: 800, decoder: [.pyrowave: 1400, .hevc: 200], codecs: all))
        XCTAssertEqual([fast.codec.rawValue, String(fast.megabits)], ["pyrowave", "800"])
        XCTAssertEqual(fast.each, [.pyrowave: 800, .hevc: 200, .h264: 300])
        // Not tested with them, the chips' own codecs aren't advised above 300, whatever the network carries.
        XCTAssertEqual(Advice(network: 2000, decoder: [:], codecs: all)?.megabits, 300)
        XCTAssertEqual(Advice(network: 1800, decoder: [.pyrowave: 1000], codecs: all)?.megabits, 1000)
        let slow = try XCTUnwrap(Advice(network: 250, decoder: [.pyrowave: 1400], codecs: all))
        XCTAssertEqual([slow.codec.rawValue, String(slow.megabits)], ["hevc", "250"])
        // Not tested, or never held: no PyroWave.
        XCTAssertEqual(Advice(network: 800, decoder: [:], codecs: all)?.codec, .hevc)
        XCTAssertEqual(Advice(network: 800, decoder: [.pyrowave: 0], codecs: all)?.codec, .hevc)
        XCTAssertNil(Advice(network: 800, decoder: [:], codecs: [.pyrowave]))
        var ability = Ability(), pc = PCInfo()
        pc.codecs = SCM_HEVC | SCM_PYROWAVE | SCM_AV1_MAIN8
        XCTAssertEqual(Advice.codecs(ability, pc), [.h264, .hevc])
        ability.pyrowave = true
        XCTAssertEqual(Advice.codecs(ability, pc), [.h264, .hevc, .pyrowave])
    }
}

final class SlowWifiTests: XCTestCase {
    /// Looks four times a second for `seconds`, with `lost` of 30 frames lost each time.
    private func play(_ slow: inout SlowWifi, _ reading: inout Figures.Reading, _ now: inout Double, seconds: Double, lost: Int = 0,
                      delay: Double = 3, plan: Plan, advice: Int? = nil, setting: Double = 0) -> [(at: Double, offer: Int)] {
        var offers: [(Double, Int)] = []
        for _ in 0..<Int(seconds * 4) {
            now += 0.25
            reading.arrivedFrames += 30 - lost; reading.lostFrames += lost; reading.network = delay
            if let offer = slow.look(at: reading, plan: plan, now: now, advice: advice, slow: setting) { offers.append((now, offer)) }
        }
        return offers
    }

    private var plan: Plan { var plan = Plan(); plan.fps = 120; plan.megabits = 500; return plan }

    func testManyLostFramesBringAnOfferOfHalf() {
        var slow = SlowWifi(), reading = Figures.Reading(), now = 100.0
        // Not in the first ten seconds.
        XCTAssertTrue(play(&slow, &reading, &now, seconds: 9, lost: 3, plan: plan).isEmpty)
        let offers = play(&slow, &reading, &now, seconds: 3, lost: 3, plan: plan)
        XCTAssertEqual(offers.map(\.offer), [250])
        // Not again within a minute, and three times in a game.
        XCTAssertTrue(play(&slow, &reading, &now, seconds: 55, lost: 3, plan: plan).isEmpty)
        XCTAssertEqual(play(&slow, &reading, &now, seconds: 300, lost: 3, plan: plan).count, 2)
        XCTAssertEqual(slow.offers, 3)
    }

    func testAFewLostFramesOrABitrateAboveTheAdviceSayNothing() {
        var slow = SlowWifi(), reading = Figures.Reading(), now = 0.0
        XCTAssertTrue(play(&slow, &reading, &now, seconds: 20, plan: plan).isEmpty)
        // Half a second of loss is 1 in 100 of six.
        XCTAssertTrue(play(&slow, &reading, &now, seconds: 0.5, lost: 3, plan: plan).isEmpty)
        XCTAssertTrue(play(&slow, &reading, &now, seconds: 10, plan: plan).isEmpty)
        XCTAssertTrue(play(&slow, &reading, &now, seconds: 20, lost: 3, plan: plan, advice: 400).isEmpty)
        XCTAssertEqual(play(&slow, &reading, &now, seconds: 1, lost: 3, plan: plan, advice: 500, setting: 100).map(\.offer), [100])
        var cable = plan; cable.wireless = false
        XCTAssertTrue(play(&slow, &reading, &now, seconds: 90, lost: 10, plan: cable).isEmpty)
    }

    func testADelayThatStaysHighBringsAnOffer() {
        var slow = SlowWifi(), reading = Figures.Reading(), now = 0.0
        XCTAssertTrue(play(&slow, &reading, &now, seconds: 30, plan: plan).isEmpty)
        XCTAssertTrue(play(&slow, &reading, &now, seconds: 20, delay: 20, plan: plan).isEmpty)     // less than three frames' time more
        let offers = play(&slow, &reading, &now, seconds: 10, delay: 40, plan: plan)
        XCTAssertEqual(offers.count, 1)
    }

    func testAChangeOfThePictureStartsTheTenSecondsAnew() {
        var slow = SlowWifi(), reading = Figures.Reading(), now = 0.0, other = plan
        other.size = Size(1280, 720)
        XCTAssertTrue(play(&slow, &reading, &now, seconds: 8, plan: plan).isEmpty)
        // Another picture, and what comes with it isn't judged at once.
        XCTAssertTrue(play(&slow, &reading, &now, seconds: 9, lost: 3, plan: other).isEmpty)
        XCTAssertEqual(play(&slow, &reading, &now, seconds: 3, lost: 3, plan: other).map(\.offer), [250])
        XCTAssertEqual(slow.note(for: other, now: now), 250)
        // A new start leaves the offer in the menu, and no note over the new picture.
        slow.anew()
        XCTAssertNil(slow.note(for: other, now: now)); XCTAssertEqual(slow.choice(for: other, now: now), .use(250))
        // Words about what gave way are no change of the picture.
        var said = other
        said.notes = [.hdr: "No."]
        now += 60
        XCTAssertTrue(play(&slow, &reading, &now, seconds: 9, lost: 3, plan: other).isEmpty)
        XCTAssertEqual(play(&slow, &reading, &now, seconds: 3, lost: 3, plan: said).count, 1)
    }

    func testAnOfferThatIsTakenHoldsOnlyTheWiFi() {
        var slow = SlowWifi()
        slow.limit = 250
        XCTAssertEqual(slow.apply(plan).megabits, 250)
        var cable = plan; cable.wireless = false
        XCTAssertEqual(slow.apply(cable).megabits, 500)
        slow.limit = nil
        XCTAssertEqual(slow.apply(plan), plan)
        XCTAssertNil(SlowWifi.offer(for: 10, slow: 0))
        XCTAssertNil(SlowWifi.offer(for: 200, slow: 300))
    }

    func testAnOfferStandsForAMinuteAndItsNoteForLess() {
        var slow = SlowWifi()
        slow.offer(250, at: 100)
        XCTAssertEqual(slow.note(for: plan, now: 111), 250)
        XCTAssertNil(slow.note(for: plan, now: 112))
        XCTAssertEqual(slow.choice(for: plan, now: 159), .use(250))
        XCTAssertNil(slow.choice(for: plan, now: 160))
        slow.offer(250, at: 200)
        slow.take()
        XCTAssertEqual(slow.apply(plan).megabits, 250)
        XCTAssertEqual(slow.choice(for: plan, now: 201), .back(from: 250, to: 500))
        XCTAssertNil(slow.note(for: plan, now: 201))
        XCTAssertEqual(SlowWifi.Choice.back(from: 250, to: 500).words, "Slow Wi-Fi: 250 Mbps, back to 500")
        // A second offer comes before the way back.
        slow.offer(125, at: 300)
        XCTAssertEqual(slow.choice(for: plan, now: 301), .use(125))
        XCTAssertEqual(slow.choice(for: plan, now: 400), .back(from: 250, to: 500))
        slow.changed(.codec)
        XCTAssertEqual(slow.limit, 250)
        slow.changed(.megabits)
        XCTAssertNil(slow.limit)
        XCTAssertNil(slow.choice(for: plan, now: 401))
    }

    func testACableEndsOfferAndLimit() {
        var slow = SlowWifi(), cable = plan
        cable.wireless = false
        slow.offer(250, at: 0); slow.take(); slow.offer(125, at: 1)
        XCTAssertNil(slow.choice(for: cable, now: 2))
        XCTAssertNil(slow.look(at: Figures.Reading(), plan: cable, now: 2, advice: nil, slow: 0))
        XCTAssertNil(slow.limit)
        XCTAssertNil(slow.choice(for: plan, now: 3))
    }

    func testAnOfferThatIsNoLessThanWhatIsSetIsNone() {
        var slow = SlowWifi(), less = plan
        less.megabits = 200
        slow.offer(250, at: 0)
        XCTAssertNil(slow.choice(for: less, now: 1))
    }

    func testTheSettingIsForWiFiOnly() {
        let info = Dials.info(.slowMegabits)
        var setups = Setups()
        XCTAssertTrue(info.isShown(in: setups.setup(at: Place(.iPad, .wireless), game: nil)))
        setups.set(.slowMegabits, to: .number(200), at: Place(.iPad, .wireless), game: "Hades")
        XCTAssertEqual(setups.setup(at: Place(.iPad, .wireless), game: "Hades").number(.slowMegabits), 200)
        XCTAssertFalse(info.isShown(in: setups.setup(at: Place(.iPad, .cable), game: "Hades")))
        XCTAssertEqual(info.text(.number(0)), "Automatic")
    }
}

final class WifiSpeedTests: XCTestCase {
    func testWhatShortcutsHandsOverIsReadHoweverItIsWritten() {
        for (text, number) in [("1441 Mbps", 1441.0), ("1.441,0", 1441), ("1,441.0", 1441), ("2882", 2882), ("1 441", 1441), ("1\u{202f}441,5", 1441.5),
                               ("866.7", 866.7), ("573,5 Mbit/s", 573.5), ("2.401", 2401), ("1.200.950", 1_200_950), ("-55 dBm", -55), ("\u{2212}61", -61)] {
            XCTAssertEqual(WifiSpeed.number(text), number, text)
        }
        XCTAssertNil(WifiSpeed.number(""))
        XCTAssertNil(WifiSpeed(rate: "", channel: "44", signal: "-50"))
        let read = WifiSpeed(rate: "2882", channel: "44", signal: "-48")
        XCTAssertEqual([read?.megabits, read?.channel, read?.signal], [2882, 44, -48])
    }

    func testTheRateSaysHowWideTheChannelIs() {
        XCTAssertEqual(WifiSpeed(rate: "1442")?.words, "160 MHz")
        XCTAssertEqual(WifiSpeed(rate: "1441", signal: "-60")?.words, "probably 80 MHz")
        XCTAssertNil(WifiSpeed(rate: "1441", signal: "-61")?.words)
        XCTAssertNil(WifiSpeed(rate: "1200")?.words)
    }
}

final class TestPageTests: XCTestCase {
    private let all: [Codec] = [.pyrowave, .hevc, .av1, .h264]

    private func find(network: Int, pyrowave: Int, chip: Int, codecs: [Codec]? = nil) -> (BestFind, [BestFind.Ask]) {
        var find = BestFind(network: network, codecs: codecs ?? all), asked: [BestFind.Ask] = []
        while let ask = find.next, asked.count < 20 {
            asked.append(ask)
            find.saw(holds: ask.megabits <= (ask.codec == .pyrowave ? pyrowave : chip))
        }
        return (find, asked)
    }

    func testPyroWaveUpToWhatTheNetworkCarries() {
        let (network, asked) = find(network: 1400, pyrowave: 5000, chip: 5000)
        XCTAssertEqual(asked, [BestFind.Ask(.pyrowave, 1400)])
        XCTAssertEqual(network.advice?.codec, .pyrowave)
        XCTAssertEqual(network.advice?.megabits, 1400)
        XCTAssertTrue(network.words.hasPrefix("The network sets the limit"))
        let (device, tries) = find(network: 2000, pyrowave: 900, chip: 5000)
        XCTAssertEqual(device.advice?.megabits, 800)
        XCTAssertTrue(tries.allSatisfy { $0.codec == .pyrowave && $0.megabits <= 2000 })
        XCTAssertTrue(device.words.hasPrefix("This device sets the limit"))
    }

    func testHEVCWhereThreeHundredOfPyroWaveIsTooMuch() {
        let (result, asked) = find(network: 1400, pyrowave: 200, chip: 5000)
        XCTAssertEqual(asked.last, BestFind.Ask(.hevc, 300))
        XCTAssertEqual(asked.filter { $0.codec == .hevc }.count, 1)
        XCTAssertEqual(result.advice?.codec, .hevc)
        XCTAssertEqual(result.advice?.megabits, 300)
        XCTAssertTrue(result.words.contains("too much for this device"))
    }

    func testANetworkTooSmallForPyroWaveIsNotAsked() {
        let (result, asked) = find(network: 250, pyrowave: 5000, chip: 5000)
        XCTAssertEqual(asked, [BestFind.Ask(.hevc, 250)])
        XCTAssertEqual(result.advice?.megabits, 250)
        XCTAssertTrue(result.words.contains("needs 300"))
        XCTAssertTrue(find(network: 800, pyrowave: 0, chip: 5000, codecs: [.hevc, .h264]).0.words.contains("can't do PyroWave"))
    }

    func testHalfOnceAndThenNothing() {
        let (result, asked) = find(network: 250, pyrowave: 0, chip: 130)
        XCTAssertEqual(asked, [BestFind.Ask(.hevc, 250), BestFind.Ask(.hevc, 125)])
        XCTAssertEqual(result.advice?.megabits, 125)
        let (none, tried) = find(network: 250, pyrowave: 0, chip: 0)
        XCTAssertEqual(tried.count, 2)
        XCTAssertNil(none.advice)
        XCTAssertTrue(none.words.hasPrefix("This device didn't keep up"))
    }

    func testWhatIsUsedIsSetForTheWay() {
        var setups = Setups()
        setups.use(.pyrowave, megabits: 1600, by: .cable)
        let cable = setups.setup(at: Place(.display, .cable), game: "Hades"), air = setups.setup(at: Place(.display, .wireless), game: nil)
        XCTAssertEqual(cable.choice(.codec), "pyrowave")
        XCTAssertEqual(cable.number(.megabits), 1600)
        XCTAssertEqual(air.choice(.codec), "hevc")
        setups.use(.hevc, megabits: 300, by: .cable)
        XCTAssertEqual(setups.setup(at: Place(.iPad, .cable), game: nil).number(.megabits), 300)
        XCTAssertEqual(Advice.megabits(network: 900, for: .pyrowave), 900)
        XCTAssertEqual(Advice.megabits(network: 900, for: .hevc), 300)
    }

    func testTheDecoderBeginsWithWhatIsSetAndSaysWhatGaveWay() {
        var setups = Setups()
        setups.use(.pyrowave, megabits: 800, by: .cable)
        let setup = setups.setup(at: Place(.iPad, .cable), game: nil)
        var wish = DecoderWish(setup)
        XCTAssertEqual([wish.megabits, wish.fps], [800, 120])
        XCTAssertEqual(wish.codec, .pyrowave)
        var ability = Ability()
        ability.pyrowave = true; ability.hdr = true; ability.pixels = Size(2752, 2064)
        var pc = PCInfo()
        pc.duoShine = 1; pc.codecs = -1
        wish.resolution = "1440"; wish.fps = 60; wish.megabits = 1200
        let plan = wish.plan(setup, ability: ability, pc: pc)
        XCTAssertEqual([plan.size.height, plan.fps, plan.megabits], [1440, 60, 1200])
        XCTAssertEqual(plan.codec, .pyrowave)
        XCTAssertEqual(wish.seconds, 5)
        wish.long = true
        XCTAssertEqual(wish.seconds, 60)
        ability.pyrowave = false
        XCTAssertEqual(wish.plan(setup, ability: ability, pc: pc).codec, .hevc)
        XCTAssertNotNil(wish.plan(setup, ability: ability, pc: pc).notes[.codec])
    }

    func testWhatIsMissingIsSaidInOneSentence() {
        let pc = PC(id: "a", name: "Desk", address: "192.0.2.1", paired: true)
        var info = PCInfo()
        info.paired = true
        var shine = ShineStatus(version: "1", can: ["trial", "clip"])
        XCTAssertNotNil(TestNeeds.missing(pc: nil, info: nil, shine: nil))
        XCTAssertTrue(TestNeeds.missing(pc: pc, info: nil, shine: nil)!.contains("doesn't answer"))
        XCTAssertTrue(TestNeeds.missing(pc: pc, info: info, shine: shine)!.contains("need DuoShine"))
        info.duoShine = 1
        XCTAssertNil(TestNeeds.missing(pc: pc, info: info, shine: shine))
        XCTAssertNotNil(TestNeeds.missing(pc: pc, info: info, shine: nil))
        shine.can = ["size"]
        XCTAssertEqual(TestNeeds.missing(pc: pc, info: info, shine: shine), PCClient.tooOld)
    }

    func testAResultSaysItInOneSentence() {
        var result = DecodeResult()
        result.fps = 120; result.usual = 4.9; result.holds = true; result.could = 200
        XCTAssertEqual(result.sentence, "Holds 120 fps, with 3.4 ms to spare")
        result.usual = 20
        XCTAssertEqual(result.sentence, "Holds 120 fps")
        result.holds = false; result.could = 96.2
        XCTAssertEqual(result.sentence, "Too slow for 120 fps: about 96")
        result.could = 130; result.late = 7; result.frames = 600
        XCTAssertEqual(result.sentence, "Doesn’t hold 120 fps: 7 of 600 frames late")
        // What it could do comes from the run as fast as it goes.
        let paced = (0..<60).map { DecodeTime(handed: UInt64($0) * 8333, ready: UInt64($0) * 8333 + 2000) }
        let fast = (0..<60).map { DecodeTime(handed: UInt64($0) * 2000, ready: UInt64($0) * 2000 + 2000) }
        XCTAssertEqual(DecodeJudge.judge(paced, fps: 120, fast: fast).could, 500, accuracy: 1)
        XCTAssertTrue(WifiSpeed(rate: "1201", signal: "-50")!.warns())
        XCTAssertEqual(WifiSpeed(rate: "1201", signal: "-50")!.summary, "1201 Mbps, probably 80 MHz")
        XCTAssertFalse(WifiSpeed(rate: "2882", signal: "-50")!.warns())
        XCTAssertFalse(WifiSpeed(rate: "1201", signal: "-50", date: Date(timeIntervalSinceNow: -601))!.warns())
    }
}
