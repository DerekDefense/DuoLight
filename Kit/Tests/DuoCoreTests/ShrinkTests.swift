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

    /// Fine detail of all kinds, always the same, in numbers.
    private let detail: [Double] = { var seed: UInt64 = 7; return (0..<300).map { _ in seed = seed &* 6364136223846793005 &+ 1442695040888963407; return 0.15 + 0.6 * Double(seed >> 40) / Double(1 << 24) } }()
    /// How far a line is from what it should be, once it was drawn and the system has shrunk it, without the ends.
    private func wrong(_ drawn: [Double], through filter: Shrink.Filter) -> Double {
        let out = (0..<10).flatMap { Shrink.shrunk(Array(drawn[($0 * 47)..<($0 * 47 + 47)]), by: Shrink.matrix(filter, points: 47, pixels: 30)) }
        // A period of its own meets itself at its ends, so only the middle of each counts.
        let inner = (0..<300).filter { (6..<24).contains($0 % 30) }
        return inner.map { abs(out[$0] - detail[$0]) }.reduce(0, +) / Double(inner.count)
    }

    func testAnyPictureComesOutNearlyRightOnceCorrected() {
        let plain = (0..<470).map { at -> Double in
            let from = (Double(at) + 0.5) * 30 / 47 - 0.5, near = Int(from.rounded(.down)), part = from - Double(near)
            return detail[max(near, 0)] * (1 - part) + detail[min(near + 1, 299)] * part
        }
        for filter in [Shrink.Filter.lanczos2, .lanczos3, .wideCubic, .softCubic] {
            let now = wrong(plain, through: filter), all = Shrink.strengths.map { wrong(Shrink.correction(points: 47, pixels: 30, strength: $0).drawn(detail, points: 470), through: filter) }
            print("\(filter.rawValue): now \(now), by strength \(all)")
            XCTAssertLessThan(all[2], now * 0.45, filter.rawValue)
            XCTAssertLessThan(all.max()!, now, "no strength is worse than none")
        }
        let soft = Shrink.strengths.map { wrong(Shrink.correction(points: 47, pixels: 30, strength: $0).drawn(detail, points: 470), through: .softCubic) }
        XCTAssertLessThan(soft[3], soft[2], "a softer filter wants more")
    }

    func testACorrectionLeavesEvenSurfacesAndEndsAlone() {
        for (points, pixels) in [(47, 30), (4, 2), (3, 2)] {
            for strength in Shrink.strengths {
                let one = Shrink.correction(points: points, pixels: pixels, strength: strength)
                XCTAssertEqual(one.points * pixels, one.pixels * points); XCTAssertEqual(one.weights.count, one.points * 8); XCTAssertEqual(one.first.count, one.points)
                XCTAssertLessThan(worst(one.drawn([Double](repeating: 0.4, count: 60), points: 60 * points / pixels), [Double](repeating: 0.4, count: 60 * points / pixels)), 1e-9)
                XCTAssertLessThan(one.weights.map(abs).max()!, 2.5)
            }
        }
    }
}
