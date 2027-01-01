import XCTest
@testable import DuoCore

final class VideoColoursTests: XCTestCase {
    func testBlackWhiteAndGreyAreWhereVideosHaveThem() {
        for wide in [false, true] {
            let to = VideoColours(wide: wide)
            XCTAssertEqual(to.stored(SIMD3(0, 0, 0)), SIMD3(64, 512, 512))
            XCTAssertEqual(to.stored(SIMD3(1, 1, 1)), SIMD3(940, 512, 512))
            XCTAssertEqual(to.stored(SIMD3(0.5, 0.5, 0.5)), SIMD3(502, 512, 512))
        }
    }

    func testTheStrongestColoursReachTheEndsOfTheRange() {
        for wide in [false, true] {
            let to = VideoColours(wide: wide)
            XCTAssertEqual(to.stored(SIMD3(0, 0, 1)).y, 960); XCTAssertEqual(to.stored(SIMD3(1, 1, 0)).y, 64)
            XCTAssertEqual(to.stored(SIMD3(1, 0, 0)).z, 960); XCTAssertEqual(to.stored(SIMD3(0, 1, 1)).z, 64)
        }
    }

    /// Read back as any display does it, a colour is what it was.
    func testColoursComeBack() {
        for wide in [false, true] {
            let to = VideoColours(wide: wide), r: Double = wide ? 0.2627 : 0.2126, b: Double = wide ? 0.0593 : 0.0722, g = 1 - r - b
            for i in 0..<125 {
                let was = SIMD3(Float(i % 5) / 4, Float(i / 5 % 5) / 4, Float(i / 25) / 4), is_ = to.stored(was)
                let y = Double(is_.x - 64) / 876, cb = Double(is_.y - 512) / 896, cr = Double(is_.z - 512) / 896
                let red = y + 2 * (1 - r) * cr, blue = y + 2 * (1 - b) * cb, green = (y - r * red - b * blue) / g
                XCTAssertEqual(red, Double(was.x), accuracy: 0.003); XCTAssertEqual(green, Double(was.y), accuracy: 0.003); XCTAssertEqual(blue, Double(was.z), accuracy: 0.003)
            }
        }
    }

    func testTheWayToADisplayIsOnlyASettingThere() {
        for screen in Screen.allCases {
            XCTAssertEqual(Dials.info(.output).isShown(in: Setups().setup(at: Place(screen, .wireless), game: nil)), screen == .display)
        }
        var setup = Setup.standard(for: .display)
        XCTAssertEqual(setup.choice(.output), "own")
        XCTAssertFalse(Dials.info(.correction).isShown(in: setup))
        setup[.output] = .choice("corrected")
        XCTAssertTrue(Dials.info(.correction).isShown(in: setup))
    }
}
