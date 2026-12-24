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
        XCTAssertEqual(Dials.all.flatMap(\.knobs).map(\.knob.rawValue).sorted(), Knob.allCases.map(\.rawValue).sorted())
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
}
