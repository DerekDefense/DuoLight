import Foundation

/// How much of an HDR picture is how dark, as it came from the PC, before anything here changes it. It tells whether details in dark
/// places are missing in what was sent, or only too dark to be seen.
public struct Shades: Sendable, Equatable {
    /// How many of the values that were looked at had each of the 1024 steps.
    private var steps = [Int](repeating: 0, count: 1024)
    private let fullRange: Bool

    public init(fullRange: Bool) { self.fullRange = fullRange }

    /// One value of the brightness plane, 0 to 1023.
    public mutating func add(_ step: Int) { steps[min(max(step, 0), 1023)] += 1 }

    private var black: Int { fullRange ? 0 : 64 }
    /// The light that a step stands for, in nits.
    public func nits(_ step: Int) -> Double {
        let value = min(max(Double(step - black) / (fullRange ? 1023 : 876), 0), 1)
        let p = pow(value, 1 / 78.84375)
        return 10_000 * pow(max(p - 0.8359375, 0) / (18.8515625 - 18.6875 * p), 1 / 0.1593017578125)
    }

    public var words: String {
        let all = steps.reduce(0, +)
        guard all > 0 else { return "nothing" }
        func share(_ count: Int) -> String { String(format: "%.1f%%", Double(count) * 100 / Double(all)) }
        let blacks = steps[...black].reduce(0, +)
        var parts = ["black \(share(blacks))"], from = black + 1
        for (limit, name) in [(0.01, "0.01"), (0.1, "0.1"), (1, "1"), (10, "10"), (203, "203")] {
            var count = 0
            while from < 1024, nits(from) <= limit { count += steps[from]; from += 1 }
            parts.append("to \(name) nits \(share(count))")
        }
        parts.append("above \(share(steps[from...].reduce(0, +)))")
        // Of the steps between black and one nit, how many occur: a picture whose dark parts were cut off has few.
        let dark = (black + 1..<1024).prefix { nits($0) <= 1 }, used = dark.filter { steps[$0] > 0 }
        parts.append("\(used.count) of \(dark.count) dark steps used" + (used.first.map { ", from \($0 - black) on" } ?? ""))
        // One in a thousand may be brighter.
        var left = all / 1000, top = 1023
        while top > 0, left >= steps[top] { left -= steps[top]; top -= 1 }
        return parts.joined(separator: ", ") + String(format: ", brightest %.0f nits", nits(top))
    }
}
