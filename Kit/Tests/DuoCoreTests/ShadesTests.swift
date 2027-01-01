import XCTest
@testable import DuoCore

final class ShadesTests: XCTestCase {
    func testTheLightOfAStep() {
        let part = Shades(fullRange: false), full = Shades(fullRange: true)
        XCTAssertEqual(part.nits(64), 0); XCTAssertEqual(part.nits(10), 0); XCTAssertEqual(full.nits(0), 0)
        XCTAssertEqual(part.nits(940), 10_000, accuracy: 0.01); XCTAssertEqual(full.nits(1023), 10_000, accuracy: 0.01)
        XCTAssertEqual(full.nits(594), 203, accuracy: 2)            // ITU-R BT.2408: 58% is ordinary white
        XCTAssertEqual(part.nits(65), 5e-5, accuracy: 1e-5)
    }

    func testAPictureWithAndWithoutDarkParts() {
        var whole = Shades(fullRange: false), cut = Shades(fullRange: false)
        for step in 64...940 { whole.add(step); cut.add(step < 190 ? 64 : step) }
        print(whole.words); print(cut.words)
        XCTAssertTrue(whole.words.hasPrefix("black 0.1%")); XCTAssertTrue(whole.words.contains(", from 1 on"))
        XCTAssertTrue(cut.words.hasPrefix("black 14.4%")); XCTAssertTrue(cut.words.contains("to 0.1 nits 0.0%"))
        XCTAssertEqual(Shades(fullRange: false).words, "nothing")
    }
}
