import XCTest
@testable import DuoCore

final class ShrinkTests: XCTestCase {
    private func worst(_ one: [Double], _ other: [Double]) -> Double { zip(one, other).map { abs($0 - $1) }.max() ?? 1 }

    func testTheIPadsShrinkingRepeatsAfter47Points() {
        XCTAssertEqual(Shrink.period(drawn: 6016, shown: 3840)?.points, 47)
        XCTAssertEqual(Shrink.period(drawn: 6016, shown: 3840)?.pixels, 30)
        XCTAssertEqual(Shrink.period(drawn: 7680, shown: 3840)?.points, 4, "an even number of pixels")
        XCTAssertNil(Shrink.period(drawn: 3840, shown: 3840))
        XCTAssertNil(Shrink.period(drawn: 0, shown: 0))
    }

    func testEveryFilterLeavesAnEvenSurfaceEven() {
        for filter in Shrink.Filter.allCases {
            XCTAssertLessThan(worst(Shrink.shrunk([Double](repeating: 0.4, count: 47), by: Shrink.matrix(filter, points: 47, pixels: 30)), [Double](repeating: 0.4, count: 30)), 1e-9, filter.rawValue)
        }
    }

    /// What is written down in bytes, through the filter that it was made for. 0.25 is the light of a line.
    func testLinesComeOutRightWhereTheirFilterWasGuessed() {
        let patches = Shrink.patches(points: 47, pixels: 30), lines = (0..<30).map { Double($0 % 2) * 0.25 }
        XCTAssertEqual(patches.map(\.number), Array(1...18))
        XCTAssertEqual(Set(patches.map(\.name)).count, 18)
        func error(_ name: String, through filter: Shrink.Filter) -> Double {
            let patch = patches.first { $0.name == name }!, numbers = patch.line.map { Double($0) / 255 }, matrix = Shrink.matrix(filter, points: 47, pixels: 30)
            let out = name.hasSuffix("numbers") ? Shrink.shrunk(numbers, by: matrix).map(Shrink.light) : Shrink.shrunk(numbers.map(Shrink.light), by: matrix)
            return worst(out, lines) / 0.25
        }
        for filter in Shrink.Filter.allCases {
            let now = error("as now", through: filter), light = error("\(filter.rawValue), light", through: filter)
            XCTAssertLessThan(light, now * 0.9, filter.rawValue)
            print("\(filter.rawValue): now \(now), made for it \(light)" + (filter == .nearest ? "" : ", by numbers \(error("\(filter.rawValue), numbers", through: filter))"))
        }
        for filter in [Shrink.Filter.nearest, .bilinear, .cubic] { XCTAssertLessThan(error("\(filter.rawValue), light", through: filter), 0.03, filter.rawValue) }
        XCTAssertGreaterThan(error("cubic, light", through: .lanczos3), 0.1, "a wrong guess shows")
    }
}
