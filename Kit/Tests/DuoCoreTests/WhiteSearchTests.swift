import XCTest
@testable import DuoCore

/// The search for the brightness that HDR is made for, on imitated screens.
final class WhiteSearchTests: XCTestCase {
    /// A screen as far as its behaviour is known: white grows with a power of the slider, and the headroom stops at a limit.
    private struct Panel {
        var brightness: Double, most = 1600.0, limit = 8.0, white = 1000.0, power = 2.2
        /// How long the headroom takes to follow, in seconds, and what it is stuck at.
        var lag = 0.0, stuck: Double?
        var obeys = true
        private var past: [(Double, Double)] = []
        init(_ brightness: Double, _ change: (inout Panel) -> Void = { _ in }) { self.brightness = brightness; change(&self) }
        var nits: Double { white * pow(brightness, power) }
        /// Where it should end.
        var goal: Double { pow(203 / white, 1 / power) }
        mutating func headroom(at now: Double) -> Double {
            if let stuck { return stuck }
            past.append((now, min(limit, most / nits)))
            return (past.last { $0.0 <= now - lag } ?? past[0]).1
        }
    }
    private struct Course { var search: WhiteSearch, panel: Panel, way: [Double], seconds: Double }
    /// Plays it through as the app does: thirty times a second while it moves and four times otherwise.
    private func run(_ panel: Panel, _ search: WhiteSearch? = nil, from: Double = 0, for seconds: Double = 40, isHot: Bool = false, _ meanwhile: (inout Panel, Double) -> Void = { _, _ in }) -> Course {
        var panel = panel, search = search ?? WhiteSearch(limit: panel.limit, most: panel.most), now = from, way = [panel.brightness], done = 0.0
        while now < from + seconds {
            meanwhile(&panel, now)
            if let next = search.look(.init(brightness: panel.brightness, headroom: panel.headroom(at: now), isHot: isHot), at: now) {
                if panel.obeys { panel.brightness = next }
                if next != way.last { way.append(next); done = now }
            }
            now += search.isMoving ? 0.033 : 0.25
        }
        return Course(search: search, panel: panel, way: way, seconds: done - from)
    }
    /// How often it turned around.
    private func turns(_ way: [Double]) -> Int {
        let steps = zip(way.dropFirst(), way).map { $0 - $1 }.filter { abs($0) > 0.0001 }
        return zip(steps.dropFirst(), steps).filter { $0 * $1 < 0 }.count
    }

    func testItIsFoundOnEveryKindOfScreenFromEverywhere() {
        for (name, most, limit, white, power) in [("recent iPhone", 1600.0, 8.0, 1000.0, 2.2), ("iPhone, darker slider", 1600, 8, 800, 2.2), ("iPhone, steep slider", 1600, 8, 800, 2.6),
                                                  ("iPhone, flat slider", 1600, 8, 1000, 1.8), ("iPad Pro", 1600, 16, 1000, 2.2), ("iPad Pro, dimmer", 1600, 16, 600, 2.0), ("iPad Pro, steep", 1600, 16, 1000, 3)] {
            for start in [0.02, 0.2, 0.4, 0.5, 0.55, 0.6, 0.75, 0.9, 1] {
                for lag in [0, 0.7, 2.5] {
                    let end = run(Panel(start) { $0.most = most; $0.limit = limit; $0.white = white; $0.power = power; $0.lag = lag }), what = "\(name) from \(start), \(lag) s late"
                    XCTAssertEqual(end.search.state, .right, what)
                    XCTAssertEqual(end.panel.nits, 203, accuracy: 203 * 0.12, what)
                    XCTAssertEqual(end.panel.brightness, end.search.found ?? 0, accuracy: 0.001, what)
                    XCTAssertLessThanOrEqual(turns(end.way), 3, what)
                    XCTAssertLessThan(end.seconds, lag > 2 ? 32 : 16, what)
                }
            }
        }
    }
    func testNothingJumps() {
        for start in [0.1, 0.5, 1] {
            let way = run(Panel(start)).way
            XCTAssertLessThan(zip(way.dropFirst(), way).map { abs($0 - $1) }.max() ?? 0, 0.034)
        }
        // A long pause between two looks isn't made up for.
        var search = WhiteSearch(limit: 8, most: 1600, remembered: 0.5)
        _ = search.look(.init(brightness: 1, headroom: 2), at: 0)
        XCTAssertGreaterThan(search.look(.init(brightness: 1, headroom: 2), at: 9)!, 0.96)
    }
    func testWhatIsKnownIsOneMove() {
        for limit in [8.0, 16] {
            var panel = Panel(0.9) { $0.limit = limit }
            let known = panel.goal
            var end = run(panel, WhiteSearch(limit: limit, most: 1600, remembered: known))
            XCTAssertEqual(end.search.state, .right); XCTAssertEqual(turns(end.way), 0); XCTAssertLessThan(end.seconds, 1.6)
            // It is already there.
            panel.brightness = known
            end = run(panel, WhiteSearch(limit: limit, most: 1600, remembered: known))
            XCTAssertEqual(end.search.state, .right); XCTAssertEqual(end.way.count, 1)
            // Not right any more, or never was.
            end = run(Panel(0.9) { $0.limit = limit }, WhiteSearch(limit: limit, most: 1600, remembered: 0.8))
            XCTAssertEqual(end.panel.nits, 203, accuracy: 203 * 0.12)
        }
    }
    func testItIsHeldWhenTheDeviceGetsWarm() {
        let first = run(Panel(0.8))
        var warm = first.panel; warm.most = 700        // the headroom falls, and white stays as it is
        let then = run(warm, first.search, from: 40)
        XCTAssertEqual(then.search.state, .right); XCTAssertEqual(then.way.count, 1)
        // Hot from the start: what was right before counts, and otherwise nothing is touched.
        XCTAssertEqual(run(Panel(0.8), WhiteSearch(limit: 8, most: 1600, remembered: 0.5), isHot: true).search.state, .right)
        let hot = run(Panel(0.8), isHot: true)
        XCTAssertEqual(hot.search.state, .unknown); XCTAssertEqual(hot.way.count, 1)
        XCTAssertEqual(run(hot.panel, hot.search, from: 40).search.state, .right)       // once it has cooled down
    }
    func testHeatInTheMiddleOfItPutsEverythingBack() {
        for start in [0.2, 0.9] {
            let half = run(Panel(start), for: 2.5)
            XCTAssertNotEqual(half.panel.brightness, start)
            let end = run(half.panel, half.search, from: 2.5, isHot: true)
            XCTAssertEqual(end.search.state, .unknown); XCTAssertEqual(end.panel.brightness, start, accuracy: 0.001); XCTAssertFalse(end.search.isMoving)
        }
    }
    func testAScreenThatSaysNothingIsLeftAlone() {
        for stuck in [1.0, 0, .nan, .infinity] {
            let end = run(Panel(0.7) { $0.stuck = stuck })
            XCTAssertEqual(end.search.state, .unknown); XCTAssertEqual(end.way.count, 1)
        }
        // It says something and never anything else: back to where it was.
        for stuck in [3.0, 8, 5.5] {
            for start in [0.3, 0.7, 1] {
                let end = run(Panel(start) { $0.stuck = stuck })
                XCTAssertEqual(end.search.state, .unknown, "\(stuck) from \(start)"); XCTAssertEqual(end.panel.brightness, start, accuracy: 0.001)
                XCTAssertLessThan(end.way.max()!, max(0.85, start + 0.001))
            }
        }
        let deaf = run(Panel(0.9) { $0.obeys = false })
        XCTAssertEqual(deaf.search.state, .unknown); XCTAssertEqual(deaf.panel.brightness, 0.9)
        for limit in [1.0, 2, .nan] { XCTAssertEqual(run(Panel(0.9) { $0.limit = limit }, WhiteSearch(limit: limit, most: 1600)).way.count, 1) }
    }
    func testThePlayersOwnChoiceCounts() {
        let first = run(Panel(0.8))
        // A key on a keyboard: a step at once.
        var end = run(first.panel, first.search, from: 40) { panel, now in if now == 45 { panel.brightness += 0.0625 } }
        XCTAssertEqual(end.search.state, .yours); XCTAssertEqual(end.panel.brightness, first.panel.brightness + 0.0625, accuracy: 0.001)
        XCTAssertTrue(end.search.words(.init(brightness: end.panel.brightness, headroom: end.panel.headroom(at: 90))).contains("nits"))
        // The slider, while the app isn't in front.
        var search = first.search
        search.leaveIt()
        end = run(Panel(1), search, from: 40)
        XCTAssertEqual(end.way.count, 1)
        search.comeBack()
        XCTAssertEqual(run(Panel(1), search, from: 80).way.count, 1)
        XCTAssertTrue(search.words(.init(brightness: 0.95, headroom: 1.8)).contains("about 890 nits"))
        XCTAssertTrue(search.words(.init(brightness: search.found!, headroom: 8)).contains("right where it is"))
        XCTAssertTrue(search.words(.init(brightness: search.found! / 2, headroom: 8)).contains("about 40 nits"), search.words(.init(brightness: search.found! / 2, headroom: 8)))
        var other = WhiteSearch(limit: 8, most: 1600)
        other.leaveIt()
        XCTAssertTrue(other.words(.init(brightness: 0.2, headroom: 8)).contains("at most 200 nits"))
    }
    func testTheLightInTheRoomIsPutRightAgain() {
        let first = run(Panel(0.8)), found = first.search.found!
        // Once, slowly.
        var end = run(first.panel, first.search, from: 40) { panel, now in if now > 45, now < 50 { panel.brightness += 0.002 } }
        XCTAssertEqual(end.search.state, .right); XCTAssertEqual(end.panel.brightness, found, accuracy: 0.03)
        // All the time.
        end = run(first.panel, first.search, from: 40, for: 120) { panel, now in panel.brightness = min(panel.brightness + 0.008, 0.9) }
        XCTAssertEqual(end.search.state, .restless)
        XCTAssertTrue(end.search.words(.init(brightness: 0.8, headroom: 3)).contains("Auto-Brightness"))
    }
    func testItComesBackAfterTheAppWasAway() {
        let first = run(Panel(0.8))
        var search = first.search
        search.comeBack()
        var end = run(Panel(0.8), search, from: 100)
        XCTAssertEqual(end.search.state, .right); XCTAssertEqual(end.panel.brightness, first.search.found!, accuracy: 0.001); XCTAssertEqual(turns(end.way), 0)
        // In the middle of the search, too.
        let half = run(Panel(0.8), for: 2)
        search = half.search; search.comeBack()
        end = run(Panel(0.8), search, from: 100)
        XCTAssertEqual(end.search.state, .right); XCTAssertEqual(end.panel.nits, 203, accuracy: 203 * 0.12)
    }
    func testTheWordsFitTheMenu() {
        // Two lines above a controller's row, on a screen that isn't wide.
        for words in [Dials.info(.accurate).look, WhiteSearch(limit: 8, most: 1600).words(.init(brightness: 0.5, headroom: 8)), WhiteSearch(limit: 1, most: 1600).words(.init(brightness: 0.5, headroom: 1)), run(Panel(0.8)).search.words(.init(brightness: 0.5, headroom: 8))] {
            XCTAssertLessThan(words.count, 170, words); XCTAssertTrue(words.hasSuffix("."))
        }
    }
}
