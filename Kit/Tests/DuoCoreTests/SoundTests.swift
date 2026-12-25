import XCTest
@testable import DuoCore

final class SoundTests: XCTestCase {
    /// Eight sources, asked in any order, must always play the same moment.
    func testChannelsStayTogetherWhateverTheOrder() {
        let ring = SoundRing(); ring.reset(channels: 8, cushion: 480)
        var n = 0, heard = 0, out = [Float](repeating: 0, count: 256), late = SystemRandomNumberGenerator()
        for round in 0..<4000 {
            // Its clock is a little fast, and now and then the network is late.
            let frames = round % 500 == 499 ? 0 : 257
            var samples: [Float] = []
            for i in 0..<frames { for c in 0..<8 { samples.append(Float((n + i) % 100_000 + 1) + Float(c) / 16) } }
            n += frames
            ring.write(samples, frames: frames)
            var starts = Set<Float>()
            for c in (0..<8).shuffled(using: &late) { ring.read(channel: c, into: &out, frames: 256); starts.insert(out[0] == 0 ? 0 : out[0] - Float(c) / 16) }
            XCTAssertEqual(starts.count, 1, "round \(round)")
            if starts.first != 0 { heard += 1 }
        }
        XCTAssertGreaterThan(heard, 3900)
    }

    func testPyroWaveRemembersADetailOfItsOwn() {
        var setups = Setups()
        setups.set(.megabits, to: .number(200), on: .inner, game: nil)
        setups.set(.codec, to: .choice("pyrowave"), on: .inner, game: "x")
        XCTAssertEqual(setups.setup(for: .inner, game: "x").number(.megabits), 500)
        setups.set(.megabits, to: .number(700), on: .inner, game: "x")
        XCTAssertEqual(setups.source(of: .megabits, on: .inner, game: "x"), .game)
        let setup = setups.setup(for: .inner, game: "x")
        XCTAssertEqual(setup.number(.megabits), 700)
        XCTAssertEqual(setups.setup(for: .inner, game: "y").number(.megabits), 200)

        var ability = Ability(), pc = PCInfo(); ability.pyrowave = true; pc.codecs = -1; pc.duoShine = 1
        XCTAssertEqual(Plan(setup, ability: ability, pc: pc).megabits, 700)
        ability.pyrowave = false
        XCTAssertEqual(Plan(setup, ability: ability, pc: pc).codec, .hevc)
        XCTAssertEqual(Plan(setup, ability: ability, pc: pc).megabits, 200)

        setups.set(.codec, to: .choice("hevc"), on: .inner, game: "x")
        XCTAssertEqual(setups.setup(for: .inner, game: "x").number(.megabits), 200)
        setups.set(.megabits, to: .number(1200), on: .inner, game: "x")
        XCTAssertEqual(Plan(setups.setup(for: .inner, game: "x"), ability: ability, pc: pc).megabits, 1200)
        pc.duoShine = nil
        let held = Plan(setups.setup(for: .inner, game: "x"), ability: ability, pc: pc)
        XCTAssertEqual(held.megabits, 780); XCTAssertNotNil(held.notes[.megabits])
    }
}
