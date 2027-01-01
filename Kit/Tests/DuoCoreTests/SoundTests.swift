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

    /// A game that only uses the front speakers sounds in 5.1 exactly as in stereo, and the back stays at the same moment.
    func testTheFrontStaysAsItWasMade() {
        let ring = SoundRing(); ring.reset(channels: 6, cushion: 0)
        let samples = (0..<256).flatMap { i -> [Float] in [Float(i), -Float(i), 0, 0, Float(i) + 0.5, 0] }
        ring.write(samples, frames: 256)
        var left = [Float](repeating: 9, count: 256), right = left, back = left
        ring.read(channel: 4, into: &back, frames: 256)
        ring.readFront(left: &left, right: &right, frames: 256)
        XCTAssertEqual(left, (0..<256).map { Float($0) })
        XCTAssertEqual(right, (0..<256).map { -Float($0) })
        XCTAssertEqual(back, (0..<256).map { Float($0) + 0.5 })
    }

    func testSevenPointOneOnSixSpeakers() {
        let ring = SoundRing(); ring.reset(channels: 8, cushion: 0); ring.set(gain: 0.5)
        ring.write([0.1, 0.2, 0.3, 0.4, 0.5, 0, 0.25, 0.75], frames: 1)
        let out = (0..<6).map { _ in UnsafeMutablePointer<Float>.allocate(capacity: 1) }
        defer { out.forEach { $0.deallocate() } }
        ring.read(into: out, frames: 1)
        for (heard, wanted) in zip(out.map { $0[0] }, [0.05, 0.1, 0.15, 0.2, 0.265, 0.265] as [Float]) { XCTAssertEqual(heard, wanted, accuracy: 0.001) }
    }

    func testPyroWaveRemembersADetailOfItsOwn() {
        var setups = Setups()
        setups.set(.megabits, to: .number(200), at: Place(.inner, .cable), game: nil)
        setups.set(.codec, to: .choice("pyrowave"), at: Place(.inner, .cable), game: "x")
        XCTAssertEqual(setups.setup(at: Place(.inner, .cable), game: "x").number(.megabits), 500)
        setups.set(.megabits, to: .number(700), at: Place(.inner, .cable), game: "x")
        XCTAssertEqual(setups.source(of: .megabits, at: Place(.inner, .cable), game: "x"), .game)
        let setup = setups.setup(at: Place(.inner, .cable), game: "x")
        XCTAssertEqual(setup.number(.megabits), 700)
        XCTAssertEqual(setups.setup(at: Place(.inner, .cable), game: "y").number(.megabits), 200)

        var ability = Ability(), pc = PCInfo(); ability.pyrowave = true; pc.codecs = -1; pc.duoShine = 1
        XCTAssertEqual(Plan(setup, ability: ability, pc: pc).megabits, 700)
        ability.pyrowave = false
        XCTAssertEqual(Plan(setup, ability: ability, pc: pc).codec, .hevc)
        XCTAssertEqual(Plan(setup, ability: ability, pc: pc).megabits, 200)

        setups.set(.codec, to: .choice("hevc"), at: Place(.inner, .cable), game: "x")
        XCTAssertEqual(setups.setup(at: Place(.inner, .cable), game: "x").number(.megabits), 200)
        setups.set(.megabits, to: .number(1200), at: Place(.inner, .cable), game: "x")
        XCTAssertEqual(Plan(setups.setup(at: Place(.inner, .cable), game: "x"), ability: ability, pc: pc).megabits, 1200)
        pc.duoShine = nil
        let held = Plan(setups.setup(at: Place(.inner, .cable), game: "x"), ability: ability, pc: pc)
        XCTAssertEqual(held.megabits, 780); XCTAssertNotNil(held.notes[.megabits])
    }
}
