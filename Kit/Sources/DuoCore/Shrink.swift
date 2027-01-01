import Foundation

/// How a picture has to be drawn so that it comes out right after the system has shrunk it.
///
/// An iPad draws a display of 3,840 pixels 6,016 wide and then shrinks that. There are more points to choose than pixels to hit, so a picture can be
/// found that comes out as the wanted one, if it is known how the system shrinks: how far around each pixel it looks (`Filter`), and whether it mixes
/// light or the numbers that stand for it. Some points have to be brighter than what comes out.
public enum Shrink {
    public enum Filter: String, CaseIterable, Sendable {
        case nearest, bilinear, cubic, area, triangle, wideCubic, softCubic, lanczos2, lanczos3

        /// The weight of a point at this distance from a pixel's middle, both in points of the large picture. `by` is how much larger that is.
        func weight(_ distance: Double, by: Double) -> Double {
            let d = abs(distance)
            func cubic(_ x: Double, _ b: Double, _ c: Double) -> Double {
                if x < 1 { return ((12 - 9 * b - 6 * c) * x * x * x + (-18 + 12 * b + 6 * c) * x * x + 6 - 2 * b) / 6 }
                if x < 2 { return ((-b - 6 * c) * x * x * x + (6 * b + 30 * c) * x * x + (-12 * b - 48 * c) * x + 8 * b + 24 * c) / 6 }
                return 0
            }
            func sinc(_ x: Double) -> Double { x == 0 ? 1 : sin(.pi * x) / (.pi * x) }
            switch self {
            case .nearest: return distance > -0.5 && distance <= 0.5 ? 1 : 0
            case .bilinear: return max(0, 1 - d)
            case .cubic: return cubic(d, 0, 0.5)
            case .area: return min(1, max(0, (by + 1) / 2 - d))
            case .triangle: return max(0, 1 - d / by)
            case .wideCubic: return cubic(d / by, 0, 0.5)
            case .softCubic: return cubic(d / by, 1.0 / 3, 1.0 / 3)
            case .lanczos2: return d < 2 * by ? sinc(d / by) * sinc(d / by / 2) : 0
            case .lanczos3: return d < 3 * by ? sinc(d / by) * sinc(d / by / 3) : 0
            }
        }
    }

    /// After how many points, and how many pixels, everything repeats: 47 and 30 for 6,016 and 3,840. Nil if nothing is shrunk, or only after too many.
    public static func period(drawn: Int, shown: Int) -> (points: Int, pixels: Int)? {
        guard drawn > shown, shown > 0 else { return nil }
        var a = drawn, b = shown
        while b != 0 { (a, b) = (b, a % b) }
        // An even number of pixels, as the lines are two wide together.
        let points = drawn / a, pixels = shown / a, twice = pixels % 2 == 0 ? 1 : 2
        return points * twice <= 200 ? (points * twice, pixels * twice) : nil
    }

    /// What a filter makes of one period, a row for each pixel. What lies beyond an end is at the other one.
    public static func matrix(_ filter: Filter, points: Int, pixels: Int) -> [[Double]] {
        let by = Double(points) / Double(pixels), reach = Int((by * 3).rounded(.up)) + 1
        return (0..<pixels).map { pixel in
            let middle = (Double(pixel) + 0.5) * by - 0.5, near = Int(middle.rounded(.down))
            var row = [Double](repeating: 0, count: points)
            for at in (near - reach)...(near + reach + 1) { row[((at % points) + points) % points] += filter.weight(Double(at) - middle, by: by) }
            let all = row.reduce(0, +)
            return row.map { $0 / all }
        }
    }

    public static func shrunk(_ drawn: [Double], by matrix: [[Double]]) -> [Double] { matrix.map { row in zip(row, drawn).reduce(0) { $0 + $1.0 * $1.1 } } }

    /// The picture, between 0 and `most`, that comes out closest to the wanted one.
    public static func undone(_ wanted: [Double], matrix: [[Double]], most: Double, rounds: Int = 4000) -> [Double] {
        guard let points = matrix.first?.count, matrix.count == wanted.count else { return [] }
        // Only what isn't nothing, as a row has few of them.
        let rows = matrix.map { row in row.enumerated().filter { $0.element != 0 } }
        var columns = [Double](repeating: 0, count: points)
        for row in rows { for (at, weight) in row { columns[at] += abs(weight) } }
        let widest = rows.map { $0.reduce(0) { $0 + abs($1.element) } }.max() ?? 1, step = 1 / max(widest * (columns.max() ?? 1), 1e-9)
        var found = [Double](repeating: wanted.reduce(0, +) / Double(wanted.count), count: points), ahead = found, pace = 1.0
        for _ in 0..<rounds {
            var pull = [Double](repeating: 0, count: points)
            for (row, want) in zip(rows, wanted) {
                let wrong = row.reduce(-want) { $0 + $1.element * ahead[$1.offset] }
                for (at, weight) in row { pull[at] += weight * wrong }
            }
            let next = (0..<points).map { min(most, max(0, ahead[$0] - step * pull[$0])) }
            let quicker = (1 + (1 + 4 * pace * pace).squareRoot()) / 2
            ahead = (0..<points).map { next[$0] + (pace - 1) / quicker * (next[$0] - found[$0]) }
            found = next; pace = quicker
        }
        return found
    }

    /// What undoes the shrinking for any picture, as it is drawn: each point is a mix of eight pixels, always the same ones after a period. It is
    /// for one direction, and the other comes after it.
    public struct Correction: Equatable, Sendable {
        public static let reach = 8
        public let points: Int, pixels: Int
        /// The first of each point's pixels, in the first period. Can be before the picture.
        public let first: [Int]
        /// Eight for each point, which add up to 1.
        public let weights: [Double]

        /// A line of numbers, drawn. Beyond an end the last pixel goes on.
        public func drawn(_ line: [Double], points all: Int) -> [Double] {
            (0..<all).map { at in
                let row = at % points, from = first[row] + at / points * pixels
                return (0..<Self.reach).reduce(0) { $0 + weights[row * Self.reach + $1] * line[min(max(from + $1, 0), line.count - 1)] }
            }
        }
    }

    public static let strengths = 1...5

    /// The middle strength is made for `lanczos2`, over the numbers, which looked the most even on an iPad. The higher ones take the system's filter
    /// for softer than that and lift fine detail more, the lower ones are on the way to no correction.
    public static func correction(points: Int, pixels: Int, strength: Int) -> Correction {
        // A short period is taken several times, so that a pixel doesn't meet itself from the other side.
        let times = max(1, (24 + pixels - 1) / pixels), points = points * times, pixels = pixels * times, by = Double(points) / Double(pixels), reach = Correction.reach
        let middles = (0..<points).map { (Double($0) + 0.5) / by - 0.5 }, first = middles.map { Int($0.rounded(.down)) - reach / 2 + 1 }
        func made(for filter: Filter) -> [Double] {
            let all = inverse(matrix(filter, points: points, pixels: pixels))
            return (0..<points).flatMap { point -> [Double] in
                let near = (0..<reach).map { all[point][((first[point] + $0) % pixels + pixels) % pixels] }, sum = near.reduce(0, +)
                return near.map { $0 / sum }
            }
        }
        let plain = (0..<points).flatMap { point in (0..<reach).map { max(0, 1 - abs(Double(first[point] + $0) - middles[point])) } }
        let usual = made(for: .lanczos2), mix = { (a: [Double], b: [Double], part: Double) in zip(a, b).map { $0 + ($1 - $0) * part } }
        let weights = switch strength {
        case ...1: mix(plain, usual, 0.5)
        case 2: mix(plain, usual, 0.75)
        case 3: usual
        case 4: made(for: .softCubic)
        default: mix(usual, made(for: .softCubic), 1.5)
        }
        return Correction(points: points, pixels: pixels, first: first, weights: weights)
    }

    /// The smallest answer that comes close: a row for each point, a column for each pixel. To come closer still would take wild numbers.
    private static func inverse(_ matrix: [[Double]], calm: Double = 0.02) -> [[Double]] {
        let pixels = matrix.count, points = matrix[0].count
        // By way of the pixels, as those are fewer: A' (A A' + calm)^-1.
        var left = (0..<pixels).map { i in (0..<pixels).map { j in zip(matrix[i], matrix[j]).reduce(i == j ? calm : 0) { $0 + $1.0 * $1.1 } } }
        var right = (0..<pixels).map { i in (0..<pixels).map { $0 == i ? 1.0 : 0 } }
        for i in 0..<pixels {
            let by = left[i][i]
            for j in 0..<pixels { left[i][j] /= by; right[i][j] /= by }
            for k in 0..<pixels where k != i {
                let much = left[k][i]
                if much == 0 { continue }
                for j in 0..<pixels { left[k][j] -= much * left[i][j]; right[k][j] -= much * right[i][j] }
            }
        }
        return (0..<points).map { point in (0..<pixels).map { pixel in (0..<pixels).reduce(0) { $0 + matrix[$1][point] * right[$1][pixel] } } }
    }

    /// Light to the number that stands for it in sRGB, and back.
    public static func number(_ light: Double) -> Double { light <= 0.0031308 ? light * 12.92 : 1.055 * pow(light, 1 / 2.4) - 0.055 }
    public static func light(_ number: Double) -> Double { number <= 0.04045 ? number / 12.92 : pow((number + 0.055) / 1.055, 2.4) }

    /// One guess at what the system does, and lines of one pixel drawn for it.
    public struct Patch: Sendable {
        public let number: Int, name: String
        /// One period of the lines, in sRGB, 0 to 255.
        public let line: [UInt8]
    }

    /// The first patch is drawn as everything is now, without a thought for the shrinking. Each other one is even if its guess is right.
    /// The lines have only a part of the light that there is, as single points need more.
    public static func patches(points: Int, pixels: Int, light bright: Double = 0.25) -> [Patch] {
        let lines = (0..<pixels).map { Double($0 % 2) * bright }, by = Double(points) / Double(pixels)
        let bytes = { (numbers: [Double]) in numbers.map { UInt8((min(1, max(0, $0)) * 255).rounded()) } }
        let plain = (0..<points).map { at -> Double in
            let from = (Double(at) + 0.5) / by - 0.5, near = Int(from.rounded(.down)), part = from - Double(near)
            return lines[(near + pixels) % pixels] * (1 - part) + lines[(near + 1) % pixels] * part
        }
        var all = [Patch(number: 1, name: "as now", line: bytes(plain.map(number)))]
        for filter in Filter.allCases {
            let matrix = matrix(filter, points: points, pixels: pixels)
            all.append(Patch(number: all.count + 1, name: "\(filter.rawValue), light", line: bytes(undone(lines, matrix: matrix, most: 1).map(number))))
            // With one point for each pixel nothing is mixed.
            if filter == .nearest { continue }
            all.append(Patch(number: all.count + 1, name: "\(filter.rawValue), numbers", line: bytes(undone(lines.map(number), matrix: matrix, most: 1))))
        }
        return all
    }
}
