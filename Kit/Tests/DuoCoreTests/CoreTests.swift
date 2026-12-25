import CEngine
import XCTest
@testable import DuoCore

final class CoreTests: XCTestCase {
    func testGameWinsOverScreenWinsOverStandard() throws {
        var setups = Setups()
        setups.set(.megabits, to: .number(300), on: .inner, game: nil)
        setups.set(.megabits, to: .number(500), on: .inner, game: "Hades")
        XCTAssertEqual(setups.setup(for: .inner, game: "Hades").number(.megabits), 500)
        XCTAssertEqual(setups.setup(for: .inner, game: "Doom").number(.megabits), 300)
        XCTAssertEqual(setups.setup(for: .outer, game: "Hades").number(.megabits), 100)
        let saved = try JSONEncoder().encode(setups)
        XCTAssertEqual(try JSONDecoder().decode(Setups.self, from: saved), setups)
        XCTAssertTrue(String(decoding: saved, as: UTF8.self).contains("\"megabits\":500"))
        setups.useEverywhere(on: .inner, from: "Hades")
        XCTAssertEqual(setups.setup(for: .inner, game: "Doom").number(.megabits), 500)
        XCTAssertEqual(setups.source(of: .megabits, on: .inner, game: "Hades"), .screen)
    }

    func testEveryKnobIsOnExactlyOneDialAndItsStandardIsOnTheDial() {
        XCTAssertEqual(Dials.all.flatMap(\.knobs).map(\.knob.rawValue).sorted(), Knob.allCases.filter { $0 != .waveMegabits }.map(\.rawValue).sorted())
        for screen in Screen.allCases {
            let setup = Setup.standard(for: screen)
            for info in Dials.all.flatMap(\.knobs) { XCTAssertEqual(info.value(at: info.position(setup[info.knob])), setup[info.knob], info.name) }
        }
    }

    func testThePlanSaysWhatGaveWay() {
        var ability = Ability(); ability.hdr = true; ability.hevcFullColour = true; ability.pixels = Size(2670, 1878)
        var pc = PCInfo(); pc.codecs = 0x1 | 0x100 | 0x200
        let plan = Plan(Setup.standard(for: .inner), ability: ability, pc: pc)
        XCTAssertTrue(plan.hdr && plan.tenBit && !plan.fullColour)
        XCTAssertEqual(plan.size, Size(2670, 1878))
        XCTAssertNotNil(plan.notes[.fullColour])
        XCTAssertNil(plan.notes[.hdr])
    }

    // Made with x265, SVT-AV1 and libaom.
    func testTheVideosOwnHeadersAreRead() {
        func bytes(_ hex: String) -> [UInt8] { stride(from: 0, to: hex.count, by: 2).map { UInt8(hex.dropFirst($0).prefix(2), radix: 16)! } }
        XCTAssertEqual(PictureFacts(hevc: bytes("4201010408000003009c08000003000096900029c400eb3bb6cb2b349265780b4040000003004000000782")),
                       PictureFacts(width: 2670, height: 1878, bits: 10, fullColour: true))
        XCTAssertEqual(PictureFacts(hevc: bytes("420101016000000300900000030000030078a003c08010e596566924caf0168080000003008000000f04")),
                       PictureFacts(width: 1920, height: 1080))
        XCTAssertEqual(PictureFacts(h264: bytes("67640028acd94056020fe5c044000003000400000300f03c60c658")), PictureFacts(width: 1376, height: 1032))
        XCTAssertEqual(PictureFacts(h264: bytes("67f4001f919b280800b3cf2e0220000003002000000781e30632c0")), PictureFacts(width: 1018, height: 700, fullColour: true))
        func av1(_ hex: String) -> PictureFacts? { bytes(hex).withUnsafeBytes { PictureFacts.av1($0)?.facts } }
        XCTAssertEqual(av1("12000a0e0000002d4cffb3c6af95091009043200"), PictureFacts(width: 1280, height: 720, bits: 10, transfer: 16))
        let full = av1("12000a0e20000062ea9b7aab95f2408040843200")
        XCTAssertEqual(full.map { Size($0.width, $0.height) }, Size(2670, 1878))
        XCTAssertEqual(full?.fullColour, true)
    }

    func testStartCodesBecomeLengths() {
        let input: [UInt8] = [0, 0, 0, 1, 0x26, 7, 0, 0, 1, 0x26, 8, 9]
        var out = [UInt8](repeating: 0, count: 40)
        let count = duo_start_codes_to_lengths(input, input.count, &out)
        XCTAssertEqual(Array(out.prefix(count)), [0, 0, 0, 2, 0x26, 7, 0, 0, 0, 3, 0x26, 8, 9])
    }

    func testAnEvenBeatSurvivesUnevenWiFi() {
        // 120 fps with up to 6 ms of jitter, shown on a 120 Hz screen.
        func gaps(_ style: Pacer.Style) -> (uneven: Double, skipped: Int, wait: Double) {
            var pacer = Pacer(style: style, fps: 120), random = SystemRandomNumberGenerator()
            var waiting: [(Double, Int, UInt64)] = [], shown: [Int] = [], wait = 0.0
            var arrivals = (0..<1200).map { i in (UInt64(1_000_000 + Double(i) * 1e6 / 120 + Double.random(in: 0...6000, using: &random)), i) }
            arrivals.sort { $0.0 < $1.0 }
            var next = 0
            for tick in 0..<1200 {
                let now = UInt64(1_004_000 + Double(tick) * 1e6 / 120)
                while next < arrivals.count, arrivals[next].0 <= now {
                    waiting.append((pacer.ready(stamp: UInt32(arrivals[next].1 * 750), at: arrivals[next].0), arrivals[next].1, arrivals[next].0)); next += 1
                }
                if let i = pacer.choose(waiting.map(\.0), at: now, refresh: 1e6 / 120) { shown.append(waiting[i].1); wait += Double(now - waiting[i].2); waiting.removeFirst(i + 1) } else { shown.append(-1) }
            }
            let settled = shown.dropFirst(300)
            let steps = zip(settled.dropFirst(), settled).map { $0 < 0 || $1 < 0 ? 0 : $0 - $1 }
            return (Double(steps.filter { $0 != 1 }.count) / Double(steps.count), 0, wait / 1200 / 1000)
        }
        let even = gaps(.even), soonest = gaps(.soonest)
        print("even: \(even), soonest: \(soonest)")
        XCTAssertLessThan(even.uneven, 0.08)
        XCTAssertGreaterThan(soonest.uneven, even.uneven)
        XCTAssertLessThan(even.wait, 10)
    }

    func testReportsKeepNothingPrivate() {
        let log = Log()
        log.add("Connecting to 192.168.1.40 (fe80::1c2a:3bff:fe4d:5e6f) as Tower")
        log.hide(["Tower"])
        log.add("GET /launch?rikey=0011223344556677&rikeyid=-1234&mode=2670x1878x120 from tower.local, mac aa:bb:cc:dd:ee:ff")
        log.add("-----BEGIN PRIVATE KEY----- MIIEvQ")
        let text = log.report(facts: [("PC", "Tower at 10.0.0.2"), ("Picture", "2670 × 1878, 120.0 fps, 14.2 ms")])
        for secret in ["192.168", "fe80", "Tower", "tower", "00112233", "-1234", "aa:bb", "MIIE", "10.0.0.2"] { XCTAssertFalse(text.contains(secret), secret) }
        for kept in ["2670x1878x120", "120.0 fps", "14.2 ms"] { XCTAssertTrue(text.contains(kept), kept) }
        // Colour formats look like short addresses, and aren't
        XCTAssertEqual(Log.clean("HEVC 4:4:4 yes, 4:2:0 no", []), "HEVC 4:4:4 yes, 4:2:0 no")
        XCTAssertEqual(Log.clean("at 4:4:4:1::9 now", []), "at [address] now")
    }

    func testTriggerEffects() {
        // Resistance in zones 2 and 3 at strengths 8 and 4 of 8.
        let packed = UInt32(7) << 6 | UInt32(3) << 9
        let bytes: [UInt8] = [0b1100, 0, UInt8(packed & 255), UInt8(packed >> 8 & 255), 0, 0, 0, 0, 0, 0]
        guard case .resist(let zones) = TriggerEffect(type: 0x21, bytes) else { return XCTFail() }
        XCTAssertEqual(zones[2], 1); XCTAssertEqual(zones[3], 0.5, accuracy: 0.001); XCTAssertEqual(zones[4], 0)
        XCTAssertEqual(TriggerEffect(type: 0x05, bytes), .off)
    }

    func testDeadZoneKeepsTheFullRange() {
        XCTAssertEqual(Pad.centred([0.04, 0], deadZone: 0.05), .zero)
        XCTAssertEqual(Pad.centred([1, 0], deadZone: 0.2).x, 1, accuracy: 0.001)
    }
}
