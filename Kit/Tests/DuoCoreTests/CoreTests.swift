import CEngine
import XCTest

final class GameMenuTests: XCTestCase {
    /// Whoever plays with a controller gets to every setting without leaving the game.
    func testEverySettingIsInTheMenuOnce() {
        let inMenu = GameMenu.groups.flatMap(\.knobs).map(\.knob), inDials = Dials.all.flatMap(\.knobs).map(\.knob)
        XCTAssertEqual(inMenu.count, Set(inMenu).count)
        XCTAssertEqual(Set(inMenu), Set(inDials))
        XCTAssertFalse(GameMenu.groups.contains { $0.knobs.isEmpty })
    }
}

final class MiddleButtonTests: XCTestCase {
    func testAShortPressIsTheGames() {
        var middle = MiddleButtons()
        XCTAssertTrue(middle.see(.menu, at: 0).game.isEmpty)
        let let_go = middle.see([], at: 0.2)
        XCTAssertEqual(let_go.short, .menu); XCTAssertNil(let_go.menu); XCTAssertTrue(let_go.game.isEmpty)
        XCTAssertTrue(middle.see([], at: 0.3).short.isEmpty)
    }
    func testHeldItOpensSteamsMenusOnce() {
        for (button, menu) in [(Pad.Buttons.options, SteamMenu.steam), (.menu, .quickAccess)] {
            var middle = MiddleButtons()
            XCTAssertNil(middle.see(button, at: 0).menu)
            XCTAssertNil(middle.see(button, at: 0.3).menu)
            XCTAssertEqual(middle.see(button, at: 0.5).menu, menu)
            XCTAssertTrue(middle.see(button, at: 0.6).game.isEmpty)
            XCTAssertEqual(middle.see([button, .a], at: 0.7).game, .a)
            let last = middle.see([], at: 0.9)
            XCTAssertTrue(last.short.isEmpty); XCTAssertNil(last.menu)
        }
    }
    func testTogetherWithAnotherButtonItIsTheGames() {
        var middle = MiddleButtons()
        _ = middle.see(.options, at: 0)
        XCTAssertEqual(middle.see([.options, .x], at: 0.1).game, [.options, .x])
        let later = middle.see([.options, .x], at: 2)
        XCTAssertNil(later.menu); XCTAssertEqual(later.game, [.options, .x])
        XCTAssertTrue(middle.see([], at: 2.1).short.isEmpty)
        XCTAssertEqual(middle.see([.l1, .menu], at: 3).game, [.l1, .menu])
        middle.on = false; _ = middle.see([], at: 3.5)
        XCTAssertEqual(middle.see(.menu, at: 4).game, .menu)
        XCTAssertNil(middle.see(.menu, at: 6).menu)
    }
}
/// Both of them together: the menu, or home.
final class BothMiddleButtonsTests: XCTestCase {
    private let two: Pad.Buttons = [.menu, .options]

    func testAPressOpensTheMenuAndNothingElse() {
        var both = BothMiddleButtons()
        XCTAssertNil(both.see(.menu, menuIsOpen: false, at: 0))
        XCTAssertEqual(both.see(two, menuIsOpen: false, at: 0.1), .open)
        XCTAssertTrue(both.isDown)
        // The menu is open now. That changes nothing about what was meant.
        XCTAssertNil(both.see(two.union(.a), menuIsOpen: true, at: 0.5))
        XCTAssertEqual(both.see(.menu, menuIsOpen: true, at: 0.9), .stay)
        XCTAssertFalse(both.isDown)
        XCTAssertNil(both.see([], menuIsOpen: true, at: 1.0))
        XCTAssertNil(both.see([], menuIsOpen: true, at: 5))
    }
    func testKeptDownItLeavesOnce() {
        for open in [false, true] {
            var both = BothMiddleButtons()
            XCTAssertEqual(both.see(two, menuIsOpen: open, at: 3), open ? .hold : .open)
            XCTAssertNil(both.see(two, menuIsOpen: true, at: 3.99))
            XCTAssertEqual(both.see(two, menuIsOpen: true, at: 4), .leave)
            XCTAssertNil(both.see(two, menuIsOpen: false, at: 5.5))
            XCTAssertNil(both.see(.options, menuIsOpen: false, at: 5.6))
            XCTAssertEqual(both.see(two, menuIsOpen: false, at: 6), .open)
        }
    }
    func testOverTheOpenMenuItClosesOnlyWhenLetGo() {
        var both = BothMiddleButtons()
        XCTAssertEqual(both.see(two, menuIsOpen: true, at: 0), .hold)
        XCTAssertEqual(both.see([], menuIsOpen: true, at: 0.3), .close)
        XCTAssertEqual(both.see(two, menuIsOpen: false, at: 1), .open)
        XCTAssertLessThan(BothMiddleButtons.quiet, BothMiddleButtons.patience)
    }
}

/// The screen that the game gets on the PC, and how bright it may be.
final class OwnScreenTests: XCTestCase {
    private var ability: Ability { var a = Ability(); a.pixels = Size(2420, 1668); a.hdr = true; a.peak = 1600; a.av1 = true; a.hevcFullColour = true; a.pyrowave = true; return a }
    private func pc(_ screen: PCInfo.OwnScreen?, shine: Int? = 1) -> PCInfo { var p = PCInfo(); p.codecs = -1; p.duoShine = shine; p.ownScreen = screen; return p }

    func testThePCSaysWhatItCan() {
        func read(_ more: String) -> PCInfo.OwnScreen? { PCClient.read(XML(Data("<root status_code=\"200\"><DuoShine>1</DuoShine>\(more)</root>".utf8))!).ownScreen }
        XCTAssertEqual(read("<DuoScreen>ready</DuoScreen>"), .ready)
        XCTAssertEqual(read("<DuoScreen>off</DuoScreen>"), .off)
        XCTAssertEqual(read("<DuoScreen>restart</DuoScreen>"), .restart)
        XCTAssertNil(read("")); XCTAssertNil(read("<DuoScreen>something new</DuoScreen>"))
    }
    func testWhatIsMissingIsSaidAndNothingIsNagged() {
        var setup = Setup.standard(for: .iPad)
        XCTAssertNil(Plan(setup, ability: ability, pc: pc(.ready)).notes[.ownScreen])
        XCTAssertNil(Plan(setup, ability: ability, pc: pc(nil)).notes[.ownScreen])
        XCTAssertTrue(Plan(setup, ability: ability, pc: pc(.off)).notes[.ownScreen]?.contains("DuoShine's panel") == true)
        XCTAssertNotNil(Plan(setup, ability: ability, pc: pc(.restart)).notes[.ownScreen])
        XCTAssertNil(Plan(setup, ability: ability, pc: pc(nil)).notes[.peak])
        setup[.ownScreen] = .choice("tv"); setup[.peak] = .number(800)
        XCTAssertNil(Plan(setup, ability: ability, pc: pc(.off)).notes[.ownScreen])
        XCTAssertNotNil(Plan(setup, ability: ability, pc: pc(nil)).notes[.peak])
        XCTAssertNil(Plan(setup, ability: ability, pc: pc(.ready)).notes[.peak])
    }
    func testThePCIsToldBoth() throws {
        var setup = Setup.standard(for: .iPad)
        func told(_ plan: Plan) -> [String] { plan.forDuoShine.map { "\($0.0)=\($0.1)" } }
        func sent(_ plan: Plan) throws -> [String: Any] { try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(PCClient.change(plan))) as? [String: Any]) }
        let plan = Plan(setup, ability: ability, pc: pc(.ready))
        XCTAssertEqual(told(plan), ["duoScreen=own", "duoWireless=1", "duoLeaves=1", "duoPeak=1600"])
        XCTAssertEqual(try sent(plan)["screen"] as? String, "own"); XCTAssertEqual(try sent(plan)["peak"] as? Int, 1600)
        setup[.ownScreen] = .choice("tv"); setup[.peak] = .number(600)
        XCTAssertEqual(told(Plan(setup, ability: ability, pc: pc(.ready))), ["duoScreen=tv", "duoWireless=1", "duoLeaves=1", "duoPeak=600"])
        setup[.hdr] = .flag(false)
        let ordinary = Plan(setup, ability: ability, pc: pc(.ready))
        XCTAssertEqual(told(ordinary), ["duoScreen=tv", "duoWireless=1", "duoLeaves=1"]); XCTAssertNil(try sent(ordinary)["peak"])
    }
    func testItsAnswerIsRead() throws {
        let text = #"{"version":"1.4.0","can":["size","codec","screen"],"refused":{"screen":"Not now."},"stream":{"width":2420,"height":1668,"fps":120,"kilobits":200000,"protection":20,"codec":"av1","encoder":"av1_vaapi","hdr":true,"bits":10,"fullColour":true,"screen":"own","capture":"gamescope"}}"#
        let status = try JSONDecoder().decode(ShineStatus.self, from: Data(text.utf8))
        XCTAssertTrue(status.changesScreen); XCTAssertEqual(status.stream?.screen, "own"); XCTAssertEqual(status.refused?["screen"], "Not now.")
        let older = try JSONDecoder().decode(ShineStatus.self, from: Data(#"{"version":"1.3.1","can":["size","codec"],"screen":"own"}"#.utf8))
        XCTAssertFalse(older.changesScreen); XCTAssertNil(older.stream)
    }
    func testBothChangeWhileTheGameRunsAndOnlyWhereTheyMeanSomething() {
        var setup = Setup.standard(for: .iPad)
        let plan = Plan(setup, ability: ability, pc: pc(.ready))
        setup[.ownScreen] = .choice("tv"); setup[.peak] = .number(600)
        let next = Plan(setup, ability: ability, pc: pc(.ready))
        XCTAssertTrue(plan.canBecome(next)); XCTAssertFalse(plan.isSame(as: next, for: pc(.ready))); XCTAssertFalse(plan.isSame(as: next, for: pc(.off)))
        XCTAssertTrue(plan.isSame(as: next, for: pc(nil)))
        setup[.protection] = .number(50)
        let more = Plan(setup, ability: ability, pc: pc(nil))
        XCTAssertFalse(plan.isSame(as: more, for: pc(nil))); XCTAssertTrue(plan.isSame(as: more, for: pc(nil, shine: nil)))
        setup[.megabits] = .number(50)
        XCTAssertFalse(plan.isSame(as: Plan(setup, ability: ability, pc: pc(nil)), for: pc(nil, shine: nil)))
    }
    func testForcedHDRIsOnlyAboutTheScreen() {
        var setup = Setup.standard(for: .display), sdr = ability
        sdr.hdr = false; sdr.peak = 400
        XCTAssertFalse(Plan(setup, ability: sdr, pc: pc(.ready)).hdr); XCTAssertNotNil(Plan(setup, ability: sdr, pc: pc(.ready)).notes[.hdr])
        setup[.forceHDR] = .flag(true)
        let forced = Plan(setup, ability: sdr, pc: pc(.ready))
        XCTAssertTrue(forced.hdr); XCTAssertNil(forced.notes[.hdr]); XCTAssertEqual(forced.peak, 1000)
        var none = pc(.ready); none.codecs = 0
        XCTAssertFalse(Plan(setup, ability: sdr, pc: none).hdr)
        XCTAssertTrue(Dials.info(.forceHDR).isShown(in: setup))
        setup[.hdr] = .flag(false)
        XCTAssertFalse(Plan(setup, ability: sdr, pc: pc(.ready)).hdr); XCTAssertFalse(Dials.info(.forceHDR).isShown(in: setup))
    }
    func testWhatAScreenSaysBesideItsSize() {
        XCTAssertEqual(ScreenTraits(hertz: 60, headroom: 1), ScreenTraits(hertz: 60, headroom: 1.05))
        XCTAssertNotEqual(ScreenTraits(hertz: 60, headroom: 1), ScreenTraits(hertz: 120, headroom: 1))
        XCTAssertNotEqual(ScreenTraits(hertz: 60, headroom: 1), ScreenTraits(hertz: 60, headroom: 1.2))
        XCTAssertNotEqual(ScreenTraits(hertz: 60, headroom: 2), ScreenTraits(hertz: 60, headroom: 5))
    }
    func testTheBrightnessThatIsKnownComesOut() {
        // iPad Pro with XDR, recent iPhones, common HDR displays and weak ones.
        for (headroom, nits) in [(16.0, 1600), (8, 1600), (5, 1000), (3, 600), (2, 400), (1.2, 400), (100, 1600), (0, 400), (.nan, 1000), (.infinity, 1000)] {
            XCTAssertEqual(Ability.peak(headroom: headroom), nits, "\(headroom)")
        }
        XCTAssertEqual(Dials.info(.peak).text(.number(0)), "Automatic"); XCTAssertEqual(Dials.info(.peak).text(.number(1300)), "1300 nits")
        XCTAssertEqual(Dials.info(.ownScreen).text(.choice("own")), "Made for this device"); XCTAssertEqual(Dials.info(.ownScreen).brief(.choice("tv")), "TV")
    }
    func testWithoutAPictureTheTVIsTriedFirst() {
        let setup = Setup.standard(for: .iPad)
        var rescue = Rescue(), plan = rescue.plan(setup, ability: ability, pc: pc(.ready))
        XCTAssertEqual(rescue.next(after: plan, sawPicture: false, reached: true, final: false), .less("Trying the TV's screen"))
        plan = rescue.plan(setup, ability: ability, pc: pc(.ready))
        XCTAssertFalse(plan.ownScreen); XCTAssertNotNil(plan.notes[.ownScreen]); XCTAssertTrue(plan.fullColour)
        XCTAssertEqual(rescue.next(after: plan, sawPicture: false, reached: true, final: false), .less("Trying without 4:4:4"))
        rescue.chosen(.ownScreen)
        XCTAssertTrue(rescue.plan(setup, ability: ability, pc: pc(.ready)).ownScreen)
    }
}
@testable import DuoCore

final class CoreTests: XCTestCase {
    func testGameWinsOverEveryGameWinsOverStandard() throws {
        var setups = Setups()
        let here = Place(.inner, .cable)
        setups.set(.megabits, to: .number(300), at: here, game: nil)
        setups.set(.megabits, to: .number(500), at: here, game: "Hades")
        XCTAssertEqual(setups.setup(at: here, game: "Hades").number(.megabits), 500)
        XCTAssertEqual(setups.setup(at: here, game: "Doom").number(.megabits), 300)
        XCTAssertEqual(setups.setup(at: Place(.outer, .wireless), game: "Hades").number(.megabits), 150)
        let saved = try JSONEncoder().encode(setups)
        XCTAssertEqual(try JSONDecoder().decode(Setups.self, from: saved), setups)
        XCTAssertTrue(String(decoding: saved, as: UTF8.self).contains("\"megabits\":500"))
        XCTAssertTrue(setups.hasOwn("Hades", at: here)); XCTAssertFalse(setups.hasOwn("Hades", at: Place(.inner, .wireless)))
        setups.useEverywhere(at: here, from: "Hades")
        XCTAssertEqual(setups.setup(at: here, game: "Doom").number(.megabits), 500)
        XCTAssertEqual(setups.source(of: .megabits, at: here, game: "Hades"), .everyGame)
    }

    func testBitrateAndCodecGoByTheWayPictureByTheScreenAndTheControllerByNothing() {
        var setups = Setups()
        let desk = Place(.display, .cable), sofa = Place(.iPad, .wireless)
        // What the player asked for: PyroWave at 800 by cable, HEVC at 200 by Wi-Fi.
        setups.set(.codec, to: .choice("pyrowave"), at: Place(.iPad, .cable), game: nil)
        setups.set(.megabits, to: .number(800), at: Place(.iPad, .cable), game: nil)
        XCTAssertEqual(setups.setup(at: desk, game: "Hades").number(.megabits), 800); XCTAssertEqual(setups.setup(at: desk, game: "Hades").choice(.codec), "pyrowave")
        XCTAssertEqual(setups.setup(at: sofa, game: "Hades").number(.megabits), 200); XCTAssertEqual(setups.setup(at: sofa, game: "Hades").choice(.codec), "hevc")
        // Put into a dock, a game keeps the controller as it was, but not the picture.
        setups.set(.swapButtons, to: .flag(true), at: sofa, game: "Hades"); setups.set(.speed, to: .number(60), at: sofa, game: "Hades")
        XCTAssertTrue(setups.setup(at: desk, game: "Hades").flag(.swapButtons)); XCTAssertEqual(setups.setup(at: desk, game: "Hades").number(.speed), 120)
        XCTAssertEqual(setups.setup(at: Place(.iPad, .cable), game: "Hades").number(.speed), 60)
    }

    func testEveryChangeCanBeTakenBack() {
        var setups = Setups()
        let sofa = Place(.iPad, .wireless), desk = Place(.display, .cable)
        setups.set(.megabits, to: .number(150), at: sofa, game: nil)
        setups.set(.megabits, to: .number(100), at: sofa, game: "Hades"); setups.set(.speed, to: .number(60), at: desk, game: "Hades"); setups.set(.rumble, to: .number(0), at: desk, game: "A/B")
        XCTAssertEqual(setups.own.map(\.game), ["A/B", "Hades"]); XCTAssertEqual(setups.own.map(\.count), [1, 2])
        // One at a time: first the game's own, then the one for every game.
        setups.forget(.megabits, at: sofa, game: "Hades"); XCTAssertEqual(setups.setup(at: sofa, game: "Hades").number(.megabits), 150)
        setups.forget(.megabits, at: sofa, game: nil); XCTAssertEqual(setups.setup(at: sofa, game: "Hades").number(.megabits), 200)
        // A whole game, on every screen and by every way, and nobody else's.
        setups.set(.hdr, to: .flag(false), at: sofa, game: nil)
        setups.forget("Hades"); XCTAssertEqual(setups.own.map(\.game), ["A/B"])
        XCTAssertTrue(setups.hasOwn); setups.forgetEveryGame(); XCTAssertFalse(setups.hasOwn)
        XCTAssertEqual(setups.own.map(\.game), ["A/B"]); XCTAssertEqual(setups.setup(at: sofa, game: "Hades"), Setup.standard(for: .iPad))
    }

    func testSettingsFromBeforeFindTheirPlace() throws {
        let old = """
        {"screens":{"iPad":{"codec":"pyrowave","waveMegabits":800,"megabits":400,"protection":10,"speed":60,"rumble":40,"encryptPicture":false,"tenBit":false,"output":"corrected","correction":2,"pacing":"quick"},"display":{"speed":120,"protection":50}},
         "games":{"iPad/Hades":{"codec":"av1","megabits":150,"sharpness":75,"speed":60},"iPad/A/B":{"codec":"pyrowave"}}}
        """
        let setups = try JSONDecoder().decode(Setups.self, from: Data(old.utf8))
        func setup(_ screen: Screen, _ way: Way, _ game: String? = nil) -> Setup { setups.setup(at: Place(screen, way), game: game) }
        // By cable everything is as it was. Wi-Fi doesn't get what it can't carry.
        XCTAssertEqual(setup(.iPad, .cable).choice(.codec), "pyrowave"); XCTAssertEqual(setup(.iPad, .cable).number(.megabits), 800); XCTAssertEqual(setup(.iPad, .cable).ordinaryMegabits, 400)
        XCTAssertEqual(setup(.iPad, .wireless).choice(.codec), "hevc"); XCTAssertEqual(setup(.iPad, .wireless).number(.megabits), 200)
        for way in Way.allCases {
            XCTAssertEqual(setup(.iPad, way).number(.protection), 10); XCTAssertEqual(setup(.iPad, way).number(.speed), 60); XCTAssertTrue(setup(.iPad, way).flag(.tenBit)); XCTAssertEqual(setup(.display, way).number(.speed), 120)
            XCTAssertEqual(setup(.display, way).number(.rumble), 40)
            XCTAssertEqual(setup(.iPad, way, "Hades").choice(.codec), "av1"); XCTAssertEqual(setup(.iPad, way, "Hades").number(.megabits), 150); XCTAssertEqual(setup(.iPad, way, "Hades").number(.speed), 60); XCTAssertNil(setup(.iPad, way, "Hades").pictureHeight)
        }
        XCTAssertEqual(setup(.iPad, .wireless, "A/B").choice(.codec), "hevc"); XCTAssertEqual(setup(.iPad, .cable, "A/B").choice(.codec), "pyrowave")
        // Only once.
        XCTAssertEqual(try JSONDecoder().decode(Setups.self, from: JSONEncoder().encode(setups)), setups)
        XCTAssertEqual(try JSONDecoder().decode(Setups.self, from: Data("{}".utf8)), Setups())
    }

    func testTheWayIsTheOneThatLeadsToThePC() {
        let docked: [(name: String, kind: Way.Kind)] = [("en5", .cable), ("en0", .wireless), ("utun3", .other)], sofa = [docked[1]]
        XCTAssertEqual(Way.through("en5", of: docked), .cable); XCTAssertEqual(Way.through("en0", of: docked), .wireless)
        XCTAssertEqual(Way.through("utun3", of: docked), .cable, "What is under a VPN decides"); XCTAssertEqual(Way.through("utun3", of: sofa), .wireless)
        XCTAssertEqual(Way.through("en7", of: sofa), .cable, "A cable without internet isn't listed"); XCTAssertEqual(Way.through(nil, of: docked), .cable)
        XCTAssertEqual(Way.through(nil, of: []), .wireless); XCTAssertEqual(Way.through("lo", of: sofa), .wireless)
        XCTAssertNotNil(Route(to: "127.0.0.1")); XCTAssertEqual(Route(to: "127.0.0.1")?.interface, "lo"); XCTAssertNil(Route(to: "a name"))
    }

    func testTheSettingsPageHasEverythingOnceAndByWhatItGoesBy() {
        let page = SettingsPage.parts.flatMap { part in part.groups.flatMap(\.knobs).map { ($0.knob, part.home) } }
        XCTAssertEqual(page.map(\.0.rawValue).sorted(), Dials.all.flatMap(\.knobs).map(\.knob.rawValue).sorted())
        XCTAssertTrue(page.allSatisfy { $0.0.home == $0.1 }); XCTAssertEqual(SettingsPage.parts.map(\.home), [.way, .screen, .everywhere])
    }

    func testEveryKnobIsOnExactlyOneDialAndItsStandardIsOnTheDial() {
        XCTAssertEqual(Dials.all.flatMap(\.knobs).map(\.knob.rawValue).sorted(), Knob.allCases.filter { $0 != .waveMegabits && $0 != .tenBit }.map(\.rawValue).sorted())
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
        // 120 fps with up to 6 ms of jitter, shown on a 120 Hz screen that asks for each frame one refresh ahead.
        /// `plain`: with the newest that there is at each refresh, to compare with.
        func gaps(plain: Bool) -> (uneven: Double, wait: Double) {
            var pacer = Pacer(fps: 120), random = SystemRandomNumberGenerator()
            var waiting: [(Double, Int, UInt64)] = [], shown: [Int] = [], wait = 0.0
            var arrivals = (0..<1200).map { i in (UInt64(1_000_000 + Double(i) * 1e6 / 120 + Double.random(in: 0...6000, using: &random)), i) }
            arrivals.sort { $0.0 < $1.0 }
            var next = 0
            for tick in 0..<1200 {
                let now = UInt64(1_004_000 + Double(tick) * 1e6 / 120)
                while next < arrivals.count, arrivals[next].0 <= now {
                    waiting.append((pacer.ready(stamp: UInt32(arrivals[next].1 * 750), arrived: arrivals[next].0, at: arrivals[next].0).time, arrivals[next].1, arrivals[next].0)); next += 1
                }
                if let i = plain ? waiting.indices.last : pacer.choose(waiting.map(\.0), at: now + 8333, notice: 8333, refresh: 1e6 / 120) { shown.append(waiting[i].1); wait += Double(now - waiting[i].2); waiting.removeFirst(i + 1) } else { shown.append(-1) }
            }
            let settled = shown.dropFirst(300)
            let steps = zip(settled.dropFirst(), settled).map { $0 < 0 || $1 < 0 ? 0 : $0 - $1 }
            return (Double(steps.filter { $0 != 1 }.count) / Double(steps.count), wait / 1200 / 1000)
        }
        let even = gaps(plain: false), plain = gaps(plain: true)
        print("even: \(even), plain: \(plain)")
        XCTAssertLessThan(even.uneven, 0.08)
        XCTAssertGreaterThan(plain.uneven, even.uneven)
        XCTAssertLessThan(even.wait, 10)
    }

    func testPausesAreTheNetworksAndNotTheGames() {
        var pauses = Pauses(), stamp: UInt32 = .max - 40_000, sent: UInt64 = 5_000_000
        for i in 0..<1200 {
            // The game itself stands still for a moment every 200 frames. The network holds frames back twice.
            let step: UInt64 = i % 200 == 0 ? 60_000 : 8_300
            sent += step; stamp = stamp &+ UInt32(step * 9 / 100)
            pauses.arrived(stamp: stamp, at: sent + 3_000 + (i == 500 || i == 900 ? 45_000 : 0), pc: 2)
        }
        let (count, longest) = pauses.read(now: sent)
        XCTAssertEqual(count, 2)
        XCTAssertEqual(longest, 45, accuracy: 1)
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
