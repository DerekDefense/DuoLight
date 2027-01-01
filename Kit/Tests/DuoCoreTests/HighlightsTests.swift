import XCTest
@testable import DuoCore

final class HighlightsTests: XCTestCase {
    func testAPictureThatFitsStaysAsItIs() {
        for value in stride(from: 0.0, through: 5, by: 0.25) { XCTAssertEqual(Highlights.fit(value, peak: 5, room: 8), value) }
    }

    func testTheRestIsFittedWithoutAnEdge() {
        for room in [1.0, 1.6, 2.5, 4, 7.8] {
            for peak in [8.0, 20, 49] {
                var last = 0.0, step = 0.0
                for i in 1...5000 {
                    let value = peak * Double(i) / 5000, now = Highlights.fit(value, peak: peak, room: room)
                    XCTAssertGreaterThan(now, last)                                         // nothing brighter is ever shown darker
                    XCTAssertLessThanOrEqual(now, room + 1e-9)
                    XCTAssertLessThanOrEqual(now, value + 1e-9)
                    if i > 1 { XCTAssertLessThanOrEqual(now - last, step + 1e-9) }          // and it bends one way only
                    if value <= room * Highlights.knee { XCTAssertEqual(now, value) }
                    step = now - last; last = now
                }
                XCTAssertEqual(last, room, accuracy: 1e-9)
                XCTAssertEqual(Highlights.fit(peak * 2, peak: peak, room: room), room, accuracy: 1e-9)
            }
        }
    }

    /// *HDR brightness* has to do something at once, whether or not the game has heard of it.
    func testTheWishedBrightness() {
        func brightest(_ wished: Double, made: Double? = nil, room: Double? = 8, trusts: Bool = true, of value: Double = 1600) -> Double {
            guard let to = Highlights.bounds(made: made ?? (wished > 0 ? wished : 1600), wished: wished, own: 1600, room: room, trusts: trusts) else { return value }
            return Highlights.fit(value / 203, peak: to.peak, room: to.room) * 203
        }
        XCTAssertEqual(brightest(0), 1600, accuracy: 0.01)
        XCTAssertEqual(brightest(0, trusts: false), 1600)
        var last = 0.0
        for wished in [400.0, 600, 800, 1000, 1300, 1600] {
            for (made, trusts) in [(wished, true), (1600, true), (wished, false)] { XCTAssertEqual(brightest(wished, made: made, trusts: trusts), wished, accuracy: 0.01) }
            XCTAssertGreaterThan(brightest(wished), last); last = brightest(wished)
            XCTAssertEqual(brightest(wished, of: 200), 200, accuracy: 0.01)               // ordinary white and all below stay
            XCTAssertGreaterThan(brightest(wished, of: wished), wished * 0.8)            // a game that keeps to it loses little
        }
        XCTAssertEqual(brightest(1000, room: 2, of: 5000), 406, accuracy: 0.01)            // never more than the screen has room for
        XCTAssertEqual(brightest(3000, of: 3000), 1624, accuracy: 0.01)
    }

    /// A display in HDR for which the system names no room takes 1 as 100 nits. What was made for 2,200 nits has to come out as 2,200 there.
    func testOrdinaryWhiteOnADisplay() {
        let white = Highlights.white(headroom: 1, isOwn: false, isForced: true)
        func sent(_ nits: Double, wished: Double = 0, made: Double = 1000) -> Double {
            let value = nits / 203
            guard let to = Highlights.bounds(made: made, wished: wished, own: 1000, room: 1, trusts: false) else { return value * white * 100 }
            return Highlights.fit(value, peak: to.peak, room: to.room) * white * 100
        }
        for nits in [0.01, 1, 100, 203, 1000, 2200, 4000, 10000] { XCTAssertEqual(sent(nits), nits, accuracy: nits * 1e-9) }
        // The figure that was chosen is the display's own nits, also when a game goes beyond it.
        for wished in [1000.0, 1600, 2000, 2200] {
            XCTAssertEqual(sent(10000, wished: wished, made: wished), wished, accuracy: 0.01)
            XCTAssertEqual(sent(203, wished: wished, made: wished), 203, accuracy: 0.01)
        }
        // Nowhere else: the device's own screen, a display with a headroom, and one that gets no HDR by force.
        for (headroom, isOwn, isForced) in [(16.0, true, true), (1, true, true), (4, false, true), (1, false, false), (16, true, false)] {
            XCTAssertEqual(Highlights.white(headroom: headroom, isOwn: isOwn, isForced: isForced), 1)
        }
    }

    func testTheRoomIsFollowedWithoutAJump() {
        var highlights = Highlights()
        XCTAssertTrue(highlights.follow(8, after: 0))
        XCTAssertEqual(highlights.room, 8)
        XCTAssertFalse(highlights.follow(8, after: 1 / 120))
        var last = 8.0, pictures = 0
        while highlights.follow(2, after: 1 / 120) {
            XCTAssertLessThan(highlights.room!, last)
            XCTAssertGreaterThan(highlights.room! / last, 0.88)
            last = highlights.room!; pictures += 1
            if pictures > 1000 { return XCTFail("never there") }
        }
        XCTAssertEqual(highlights.room, 2)
        XCTAssertLessThan(pictures, 120)
        // After a pause it's right at once, and a screen without room is one that shows ordinary white.
        XCTAssertTrue(highlights.follow(0, after: 30))
        XCTAssertEqual(highlights.room, 1)
    }
}
