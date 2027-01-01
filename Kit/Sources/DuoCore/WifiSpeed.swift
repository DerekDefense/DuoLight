import Foundation

/// How fast Wi-Fi is linked. The system tells an app nothing about it, but its Shortcuts app can read the rate, the channel and the
/// signal, and hand them over as text.
public struct WifiSpeed: Codable, Equatable, Sendable {
    public var megabits: Int
    public var channel: Int?
    /// In dBm, so below 0: -40 is excellent, -70 weak.
    public var signal: Int?
    public var date: Date

    /// Nil if the text has no rate, as when the device isn't on Wi-Fi.
    public init?(rate: String, channel: String = "", signal: String = "", date: Date = Date()) {
        guard let rate = Self.number(rate), rate >= 1, rate < 100_000 else { return nil }
        megabits = Int(rate.rounded())
        self.channel = Self.number(channel).flatMap { $0 >= 1 && $0 <= 233 ? Int($0) : nil }
        self.signal = Self.number(signal).flatMap { $0 < 0 && $0 > -120 ? Int($0) : nil }
        self.date = date
    }

    /// The first number in a text, however the device's language writes it: "1441 Mbps", "1.441,0", "866.7", "-55 dBm".
    static func number(_ text: String) -> Double? {
        let plain = text.replacingOccurrences(of: "\u{2212}", with: "-")
        guard let found = plain.range(of: "-?[0-9]+([.,'\u{2019}\u{00a0}\u{202f} ][0-9]+)*", options: .regularExpression) else { return nil }
        var digits = String(plain[found]).filter { !"'\u{2019}\u{00a0}\u{202f} ".contains($0) }
        // The last point or comma stands before the fraction, unless three digits follow it and it's the only kind.
        if let last = digits.lastIndex(where: { $0 == "." || $0 == "," }) {
            let mark = digits[last], other: Character = mark == "." ? "," : "."
            let fraction = digits.contains(other) || digits.distance(from: last, to: digits.endIndex) != 4
            digits = fraction ? digits[..<last].filter { $0 != "." && $0 != "," } + "." + digits[digits.index(after: last)...] : digits.filter { $0 != "." && $0 != "," }
        }
        return Double(digits)
    }

    public enum Width: Equatable, Sendable { case wide, probablyNarrower }

    /// How wide the channel is, as far as the rate says. Two streams of Wi-Fi 6E or 7 reach 1,441 Mbps on 80 MHz at most.
    public var width: Width? {
        if megabits > 1441 { .wide }
        else if let signal, signal >= -60 { .probablyNarrower }
        else { nil }
    }

    public var words: String? {
        switch width { case .wide: "160 MHz"; case .probablyNarrower: "probably 80 MHz"; case nil: nil }
    }

    /// Such as "2161 Mbps, 160 MHz".
    public var summary: String { ["\(megabits) Mbps", words].compactMap { $0 }.joined(separator: ", ") }

    /// Whether to say at the start of a game that Wi-Fi seems narrow: only going by what was told a short while ago.
    public func warns(at now: Date = Date()) -> Bool { width == .probablyNarrower && now.timeIntervalSince(date) <= 600 }
}
