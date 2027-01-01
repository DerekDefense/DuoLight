import XCTest
@testable import DuoCore

final class LogTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_798_462_800)      // 28 December 2026, 13:00 UTC
    private func log() -> Log { Log(zone: TimeZone(secondsFromGMT: 3600)!) }

    func testLinesThatDifferInNumbersAreCountedTogether() {
        let log = log()
        log.add("Asking for HEVC", at: start)
        for i in 0..<50 {
            log.engine("Network dropped 1 frame (frame \(100 + i))\n", at: start + 1 + Double(i) / 10)
            log.engine("Waiting for IDR frame\n", at: start + 1.05 + Double(i) / 10)
        }
        log.engine("Network dropped 1 frame (frame 900)", at: start + 60)
        let lines = log.text.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines, ["14:00:00.0  Asking for HEVC", "14:00:01.0  (50 times until 14:00:05.9) Network dropped 1 frame (frame 149)",
                               "14:00:01.0  (50 times until 14:00:05.9) Waiting for IDR frame", "14:01:00.0  Network dropped 1 frame (frame 900)"])
    }

    func testTheEnginesLinesDontPushOutTheAppsOwn() {
        let log = log()
        log.add("Big display", at: start)
        for i in 0..<2000 { log.engine("Lost " + String(repeating: "x", count: 1 + i % 20), at: start + Double(i)) }
        for i in 0..<10 { log.add("Own \(i)", at: start + 3000 + Double(i)) }
        XCTAssertTrue(log.text.hasPrefix("14:00:00.0  Big display"))
        XCTAssertEqual(log.text.split(separator: "\n").count, 1 + 300 + 10)
    }

    func testCountedLinesKeepNothingPrivateEither() {
        let log = log()
        log.engine("Ping to 192.168.1.40 on Tower", at: start)
        log.engine("Ping to 192.168.1.41 on Tower", at: start + 1)
        log.hide(["Tower"])
        XCTAssertFalse(log.text.contains("192.168")); XCTAssertFalse(log.text.contains("Tower"))
        XCTAssertTrue(log.text.contains("(2 times"))
        let report = log.report(facts: [], at: start)
        XCTAssertTrue(report.hasPrefix("DuoLight report, 2026-12-28, times in UTC+01:00"))
    }
}

final class NoNetworkTests: XCTestCase {
    private let all: [(name: String, kind: Way.Kind)] = [("en0", .wireless), ("en4", .cable)]

    func testWithoutAnyWayThereIsNoAnswer() {
        XCTAssertNil(Way.through("en0", of: all, connected: false))
        XCTAssertEqual(Way.through("en4", of: all), .cable)
        XCTAssertFalse(Way.isConnected(addressed: ["pdp_ip0", "utun3", "awdl0", "llw0"], path: true, route: "pdp_ip0"))
        XCTAssertFalse(Way.isConnected(addressed: [], path: true, route: nil))
        XCTAssertTrue(Way.isConnected(addressed: ["pdp_ip0", "en0"], path: true, route: "en0"))
        // A cable straight to the PC leads to no internet.
        XCTAssertTrue(Way.isConnected(addressed: ["en4"], path: false, route: "en4"))
        XCTAssertFalse(Way.isConnected(addressed: ["en4"], path: false, route: nil))
        XCTAssertTrue(Way.isConnected(addressed: nil, path: false, route: nil))
    }

    func testAWayIsTriedEverySecondAtFirstAndThenEveryTen() {
        var retry = Retry()
        XCTAssertTrue(retry.isDue("en4", at: 100))
        retry.failed(at: 101.5)
        XCTAssertFalse(retry.isDue("en4", at: 101.6))
        XCTAssertTrue(retry.isDue("en4", at: 102.5))
        retry.failed(at: 131)
        XCTAssertFalse(retry.isDue("en4", at: 135))
        XCTAssertTrue(retry.isDue("en4", at: 141))
        retry.failed(at: 141)
        XCTAssertTrue(retry.isDue("en5", at: 142), "another way starts anew")
        retry.failed(at: 142)
        XCTAssertTrue(retry.isDue("en5", at: 143))
    }

    func testTheTimeWithoutANetworkDoesntCount() {
        var pc = PCInfo(); pc.codecs = -1
        var ability = Ability(); ability.hdr = true
        var rescue = Rescue()
        let plan = rescue.plan(.standard(for: .inner), ability: ability, pc: pc)
        XCTAssertEqual(rescue.next(after: plan, sawPicture: true, reached: true, final: false, now: 0), .again("Finding the PC again", after: 1))
        rescue.network(false, now: 1)
        XCTAssertEqual(rescue.next(after: plan, sawPicture: false, reached: false, final: false, now: 40), .wait)
        rescue.network(true, now: 201)
        XCTAssertEqual(rescue.next(after: plan, sawPicture: false, reached: false, final: false, now: 270), .again("Finding the PC again", after: 2))
        XCTAssertEqual(rescue.next(after: plan, sawPicture: false, reached: false, final: false, now: 280), .giveUp)
    }
}

final class ResolutionTests: XCTestCase {
    private func size(_ choice: String, _ screen: Size, own: Double = 1200, fit: String = "whole", largest: Size? = nil) -> Size {
        var ability = Ability(); ability.pixels = screen; ability.largest = largest
        var setup = Setup.standard(for: .iPad)
        setup[.resolution] = .choice(choice); setup[.ownHeight] = .number(own); setup[.fit] = .choice(fit)
        return Plan.size(setup, ability)
    }

    func testTheNumberIsTheShortSideAndTheShapeStays() {
        let iPad = Size(2420, 1668)
        XCTAssertEqual(size("auto", iPad), iPad)
        XCTAssertEqual(size("1440", iPad), Size(2090, 1440))
        XCTAssertEqual(size("2160", iPad), Size(3134, 2160))
        XCTAssertEqual(size("2160", iPad, fit: "wide"), Size(3840, 2160))
        XCTAssertEqual(size("own", iPad, own: 720), Size(1044, 720))
        XCTAssertEqual(size("1080", Size(3840, 2160)), Size(1920, 1080))
    }

    func testAutomaticNeverAsksForMoreThan4KOfADisplay() {
        XCTAssertEqual(size("auto", Size(6016, 3384), largest: DisplayMode.largest), Size(3840, 2160))
        // What an iPad Pro gave a 4K television, and what an exact picture needs.
        XCTAssertFalse(DisplayMode.isExact(Size(3840, 2160), points: (3008, 1692), scale: 2))
        XCTAssertTrue(DisplayMode.isExact(Size(3840, 2160), points: (1920, 1080), scale: 2))
        XCTAssertTrue(DisplayMode.isExact(Size(3840, 2160), points: (3840, 2160), scale: 1))
        XCTAssertEqual(size("auto", Size(2560, 1440), largest: DisplayMode.largest), Size(2560, 1440))
        XCTAssertEqual(size("auto", Size(5120, 1440), largest: DisplayMode.largest), Size(5120, 1440), "wider than 4K, with fewer pixels")
        XCTAssertEqual(size("auto", Size(7680, 2160), largest: DisplayMode.largest), Size(5430, 1528), "the shape stays")
        XCTAssertEqual(size("own", Size(3840, 2160), own: 2880, largest: DisplayMode.largest), Size(5120, 2880))
    }

    func testTheModesOfADisplayAreTriedFromTheOneThatThereIsAndBackToIt() {
        let home = Size(3840, 2160)
        // What a 4K television offers on an iPad Pro.
        let modes = [(640, 480), (1280, 720), (1680, 1050), (1920, 1080), (1920, 1200), (2048, 1536), (2560, 1440), (2560, 1600), (3840, 2160), (4096, 2160), (5120, 2160), (5120, 2880), (5120, 2880)].map { Size($0.0, $0.1) }
        let trials = DisplayMode.trials(modes, current: home)
        XCTAssertEqual(Array(trials.prefix(7)), [home, Size(1920, 1080), home, Size(2560, 1440), home, Size(5120, 2880), home])
        XCTAssertEqual(Array(trials.dropFirst(7)), [Size(1920, 1200), Size(2048, 1536), Size(2560, 1600), Size(4096, 2160), Size(5120, 2160), home])
        XCTAssertEqual(DisplayMode.trials([home], current: home), [home])
        XCTAssertEqual(DisplayMode.trials([], current: nil), [])
        XCTAssertEqual(DisplayMode.drawn(points: (3008, 1692), scale: 2), Size(6016, 3384))
    }

    func testADisplayGets4KAndNotTheLargestModeThatItOffers() {
        let modes = [Size(1920, 1080), Size(3840, 2160), Size(5120, 2880), Size(6016, 3384)]
        XCTAssertEqual(DisplayMode.automatic(modes, current: Size(6016, 3384)), Size(3840, 2160))
        XCTAssertEqual(DisplayMode.automatic([Size(1920, 1080), Size(2560, 1440), Size(6016, 3384)], current: nil), Size(6016, 3384), "a 4K panel isn't wasted")
        XCTAssertEqual(DisplayMode.automatic([Size(6016, 3384), Size(5120, 2880)], current: nil), Size(5120, 2880))
        XCTAssertEqual(DisplayMode.automatic([Size(1920, 1080), Size(2560, 1440)], current: nil), Size(2560, 1440))
        XCTAssertEqual(DisplayMode.automatic([], current: Size(1920, 1080)), Size(1920, 1080))
        XCTAssertEqual(DisplayMode.automatic([Size(5120, 2880)], current: Size(5120, 2880)), Size(5120, 2880))
        XCTAssertEqual(DisplayMode.choose(modes, current: nil, height: nil), Size(3840, 2160))
        XCTAssertEqual(DisplayMode.choose(modes, current: nil, height: 2880), Size(5120, 2880))
        XCTAssertEqual(DisplayMode.choose(modes, current: nil, height: 2400), Size(3840, 2160))
        XCTAssertEqual(DisplayMode.choose(modes, current: nil, height: 1080), Size(3840, 2160), "smaller is enlarged by the app")
    }

    func testOwnHeightShowsOnlyWhenChosen() {
        var setup = Setup.standard(for: .iPad)
        XCTAssertFalse(Dials.info(.ownHeight).isShown(in: setup))
        XCTAssertNil(setup.pictureHeight)
        setup[.resolution] = .choice("own")
        XCTAssertTrue(Dials.info(.ownHeight).isShown(in: setup))
        XCTAssertEqual(setup.pictureHeight, 1200)
    }

    func testThePCIsToldWhetherTheDeviceIsOnWiFi() {
        var pc = PCInfo(); pc.codecs = -1; pc.duoShine = 1
        let cable = Plan(.standard(for: .iPad), ability: Ability(), pc: pc, way: .cable), wifi = Plan(.standard(for: .iPad), ability: Ability(), pc: pc)
        XCTAssertTrue(cable.forDuoShine.contains { $0 == ("duoWireless", "0") })
        XCTAssertTrue(wifi.forDuoShine.contains { $0 == ("duoWireless", "1") })
        XCTAssertEqual(PCClient.change(wifi).wireless, true); XCTAssertEqual(PCClient.change(cable).wireless, false)
        XCTAssertTrue(cable.canBecome(wifi)); XCTAssertNotEqual(cable, wifi)
        pc.duoShine = nil
        XCTAssertTrue(cable.isSame(as: wifi, for: pc))
    }
}
