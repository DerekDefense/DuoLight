import XCTest
@testable import DuoCore

/// A Duo's screens are one to the PC: folding changes nothing that is sent.
final class FoldTests: XCTestCase {
    private func screen(_ pixels: Size, hertz: Int = 120, peak: Int = 1600) -> Ability {
        var ability = Ability()
        ability.pixels = pixels; ability.hertz = hertz; ability.hdr = true; ability.peak = peak
        ability.pyrowave = true; ability.hevcFullColour = true
        return ability
    }
    private var outer: Ability { screen(Size(2034, 1398), peak: 1200) }
    private var inner: Ability { screen(Size(2670, 1878)) }
    private var pc: PCInfo { var pc = PCInfo(); pc.codecs = -1; pc.duoShine = 1; pc.ownScreen = .ready; return pc }

    private func plan(_ setups: Setups, _ on: Screen, _ way: Way, _ folding: FoldingScreens, _ seen: Ability, game: String? = nil) -> Plan {
        Plan(setups.setup(at: Place(on, way), game: game), ability: folding.ability(seen), pc: pc, way: way)
    }

    func testAFoldedDuoAsksForTheInnerScreensPicture() throws {
        var folding = FoldingScreens()
        XCTAssertEqual(folding.ability(outer), outer)     // nothing seen yet
        folding.saw(outer)
        XCTAssertEqual(folding.ability(outer).pixels, Size(2670, 1878))
        folding.saw(inner)
        // What is said in the middle of a fold doesn't stay.
        folding.saw(screen(Size(2853, 2007), hertz: 60, peak: 400))
        folding.saw(outer)
        let now = folding.ability(outer)
        XCTAssertEqual(now.pixels, Size(2670, 1878)); XCTAssertEqual(now.peak, 1600); XCTAssertEqual(now.hertz, 120)
        XCTAssertEqual(try JSONDecoder().decode(FoldingScreens.self, from: JSONEncoder().encode(folding)), folding)
    }

    func testAnyOtherFoldingDeviceGoesByTheLargestScreenSeen() {
        var folding = FoldingScreens()
        folding.saw(screen(Size(1800, 1200), hertz: 60, peak: 600))
        XCTAssertEqual(folding.ability(screen(Size(1800, 1200))).pixels, Size(1800, 1200))
        folding.saw(screen(Size(2400, 1600)))
        folding.saw(screen(Size(1800, 1200), hertz: 60, peak: 600))
        let now = folding.ability(screen(Size(1800, 1200), hertz: 60, peak: 600))
        XCTAssertEqual(now.pixels, Size(2400, 1600)); XCTAssertEqual(now.hertz, 120); XCTAssertEqual(now.peak, 1600)
    }

    func testWithNothingSetThePlanIsTheSameOnEveryScreenOfADuo() {
        var folding = FoldingScreens()
        folding.saw(outer); folding.saw(inner)
        for way in Way.allCases {
            for codec in ["hevc", "pyrowave"] {
                var setups = Setups()
                setups.set(.codec, to: .choice(codec), at: Place(.inner, way), game: nil)
                let open = plan(setups, .inner, way, folding, inner)
                XCTAssertEqual(open.codec.rawValue, codec)
                XCTAssertEqual(open.size, Size(2670, 1878))
                XCTAssertEqual(plan(setups, .outer, way, folding, outer), open)
                XCTAssertEqual(plan(setups, .table, way, folding, inner), open)
            }
        }
    }

    func testTheOuterScreenTakesWhatTheInnerHasUnlessItHasItsOwn() {
        var folding = FoldingScreens()
        folding.saw(outer)
        var setups = Setups()
        let open = Place(.inner, .wireless), shut = Place(.outer, .wireless)
        setups.set(.hdr, to: .flag(false), at: open, game: nil)
        setups.set(.resolution, to: .choice("1440"), at: open, game: nil)
        for screen in [Screen.outer, .table] {
            let folded = plan(setups, screen, .wireless, folding, outer)
            XCTAssertFalse(folded.hdr); XCTAssertEqual(folded.size, Size(2048, 1440))
            XCTAssertEqual(folded, plan(setups, .inner, .wireless, folding, inner))
        }
        XCTAssertTrue(setups.foldsAlike(by: .wireless, game: nil))
        setups.set(.resolution, to: .choice("own"), at: shut, game: nil)
        setups.set(.ownHeight, to: .number(1000), at: shut, game: nil)
        XCTAssertEqual(plan(setups, .outer, .wireless, folding, outer).size, Size(1422, 1000))
        XCTAssertEqual(plan(setups, .inner, .wireless, folding, inner).size, Size(2048, 1440))
        XCTAssertFalse(setups.foldsAlike(by: .wireless, game: nil))
        // Every game's screens come before the game's own: its inner is above every game's outer, its outer above its inner.
        setups.set(.speed, to: .number(90), at: shut, game: nil)
        setups.set(.speed, to: .number(60), at: open, game: "Hades")
        XCTAssertEqual(setups.setup(at: shut, game: "Hades").number(.speed), 60)
        XCTAssertEqual(setups.setup(at: shut, game: "Doom").number(.speed), 90)
        setups.set(.speed, to: .number(40), at: shut, game: "Hades")
        XCTAssertEqual(setups.setup(at: shut, game: "Hades").number(.speed), 40)
        XCTAssertEqual(setups.setup(at: open, game: "Hades").number(.speed), 60)
    }

    func testWhatComesFromTheInnerScreenIsTakenBackThere() {
        var setups = Setups()
        let open = Place(.inner, .wireless), shut = Place(.outer, .wireless)
        setups.set(.speed, to: .number(90), at: open, game: nil)
        XCTAssertEqual(setups.source(of: .speed, at: shut, game: nil), .inner)
        setups.forget(.speed, at: shut, game: nil)
        XCTAssertEqual(setups.setup(at: shut, game: nil).number(.speed), 90)
        setups.set(.speed, to: .number(80), at: shut, game: nil)
        XCTAssertEqual(setups.source(of: .speed, at: shut, game: nil), .everyGame)
        setups.set(.speed, to: .number(60), at: open, game: "Hades")
        XCTAssertEqual(setups.source(of: .speed, at: shut, game: "Hades"), .inner)
        // Not what every game has here either: it isn't what counts.
        setups.forget(.speed, at: shut, game: "Hades")
        XCTAssertEqual(setups.setup(at: shut, game: "Doom").number(.speed), 80)
        XCTAssertEqual(setups.setup(at: shut, game: "Hades").number(.speed), 60)
        setups.set(.speed, to: .number(40), at: shut, game: "Hades")
        XCTAssertEqual(setups.source(of: .speed, at: shut, game: "Hades"), .game)
        setups.forget(.speed, at: shut, game: "Hades")
        XCTAssertEqual(setups.setup(at: shut, game: "Hades").number(.speed), 60)
        setups.forget(.speed, at: shut, game: nil)
        XCTAssertEqual(setups.setup(at: shut, game: nil).number(.speed), 90)
        XCTAssertEqual(setups.source(of: .megabits, at: shut, game: "Hades"), .standard)
    }

    func testAGamesSettingsForEveryGameLookTheSameOnTheFoldedDevice() {
        var setups = Setups()
        let open = Place(.inner, .wireless), shut = Place(.outer, .wireless)
        setups.set(.speed, to: .number(80), at: shut, game: nil)
        setups.set(.speed, to: .number(60), at: open, game: "Hades")
        XCTAssertTrue(setups.hasOwn("Hades", at: shut))
        setups.useEverywhere(at: shut, from: "Hades")
        XCTAssertEqual(setups.setup(at: shut, game: "Doom").number(.speed), 60)
        XCTAssertEqual(setups.setup(at: open, game: "Doom").number(.speed), 60)
        XCTAssertFalse(setups.hasOwn("Hades", at: shut))
    }

    func testTheFiguresHaveASizeAndStayInTheirRoom() {
        XCTAssertEqual(FigureSize.medium.points(on: .iPad), 17); XCTAssertEqual(FigureSize.medium.points(on: .display), 17)
        XCTAssertEqual(FigureSize.medium.points(on: .inner), 15); XCTAssertEqual(FigureSize.medium.points(on: .outer), 12.5)
        XCTAssertEqual(FigureSize.medium.points(on: .table), 12.5)
        for screen in Screen.allCases {
            XCTAssertLessThan(FigureSize.small.points(on: screen), FigureSize.medium.points(on: screen))
            XCTAssertGreaterThan(FigureSize.large.points(on: screen), FigureSize.medium.points(on: screen))
        }
        XCTAssertEqual(FigureSize.small.stepped(by: 1), .medium); XCTAssertNil(FigureSize.large.stepped(by: 1)); XCTAssertNil(FigureSize.small.stepped(by: -1))
        XCTAssertEqual(FigureSize.shrink(width: 300, height: 100, roomWidth: 600, roomHeight: 400), 1)
        XCTAssertEqual(FigureSize.shrink(width: 800, height: 100, roomWidth: 600, roomHeight: 400), 0.75)
        XCTAssertEqual(FigureSize.shrink(width: 300, height: 800, roomWidth: 600, roomHeight: 400), 0.5)
        XCTAssertEqual(FigureSize.shrink(width: 300, height: 800, roomWidth: 0, roomHeight: 0), 1)
    }

    func testTheDuosInnerScreenIsDrawnInThePanelsOwnPixels() {
        XCTAssertEqual(Panel.own(Size(2853, 2007)), Size(2670, 1878))
        XCTAssertEqual(Panel.own(Size(2007, 2853)), Size(1878, 2670))
        func drawn(_ native: Size, _ width: Double, _ height: Double, reported: Double) -> Size {
            let scale = Panel.scale(native: native, width: width, height: height, reported: reported)
            return Size(Int((width * scale).rounded()), Int((height * scale).rounded()))
        }
        // Whichever way round either is given, and whatever the system says of the scale.
        for native in [Size(2007, 2853), Size(2853, 2007), Size(2670, 1878)] {
            XCTAssertEqual(drawn(native, 951, 669, reported: 2007.0 / 951), Size(2670, 1878))
            XCTAssertEqual(drawn(native, 669, 951, reported: 3), Size(1878, 2670))
        }
        // Half folded, a part of the screen goes by the same scale.
        let scale = Panel.scale(native: Size(2007, 2853), width: 951, height: 669, reported: 2)
        XCTAssertEqual((334.5 * scale).rounded(), 939)
        XCTAssertEqual(drawn(Size(1398, 2034), 678, 466, reported: 3), Size(2034, 1398))
    }

    func testOtherScreensStayAsTheSystemSays() {
        for (native, width, height, reported) in [(Size(1668, 2420), 1210.0, 834.0, 2.0), (Size(1206, 2622), 874, 402, 3),
                                                  // An iPad with its display zoom, and an iPhone whose own scale isn't quite its sides'.
                                                  (Size(1668, 2420), 1389, 970, 2420.0 / 1389), (Size(1080, 2340), 812, 375, 2.88)] {
            XCTAssertEqual(Panel.own(native), native)
            XCTAssertEqual(Panel.scale(native: native, width: width, height: height, reported: reported), reported)
        }
        XCTAssertEqual(Panel.perPoint(Size(1668, 2420), width: 1210, height: 834), 2)
        XCTAssertEqual(Panel.perPoint(Size(2622, 1206), width: 402, height: 874), 3)
    }

    func testTheInnerScreenAsTheSystemGivesItCountsAsTheDuos() {
        var seen = FoldingScreens()
        var first = Ability(); first.pixels = Size(2853, 2007)
        seen.saw(first)
        XCTAssertEqual(seen.ability(first).pixels, Size(2670, 1878))
    }
}
