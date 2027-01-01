import Foundation

/// Keeps the last few hundred log lines in memory and turns them into a report that can be read before it is shared.
/// Names, addresses and keys are taken out as lines come in, so they are never kept at all.
///
/// The engine's lines are kept apart from the app's: a bad network fills them by the hundred, and they would push everything else out.
public final class Log: @unchecked Sendable {
    public static let shared = Log()
    private struct Line {
        let first: Date
        var last: Date, count = 1, text: String, shape: String
    }
    private let lock = NSLock()
    private var own: [Line] = [], engines: [Line] = [], secrets: [String] = []
    private let zone: TimeZone, clock: DateFormatter

    public init(zone: TimeZone = .current) {
        self.zone = zone
        clock = Self.formatter("HH:mm:ss.S", zone)
    }
    private static func formatter(_ format: String, _ zone: TimeZone) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = zone; f.dateFormat = format
        return f
    }

    /// Words that must never appear, such as the PC's name.
    public func hide(_ words: [String]) {
        lock.withLock {
            for word in words where word.count > 2 && !secrets.contains(word) { secrets.append(word) }
            secrets.sort { $0.count > $1.count }
            for i in own.indices { own[i].text = Self.clean(own[i].text, secrets) }
            for i in engines.indices { engines[i].text = Self.clean(engines[i].text, secrets); engines[i].shape = Self.shape(engines[i].text) }
        }
    }

    public func add(_ line: String, at now: Date = Date()) {
        lock.withLock {
            guard let line = cleaned(line) else { return }
            own.append(Line(first: now, last: now, text: line, shape: ""))
            if own.count > 600 { own.removeFirst(own.count - 600) }
        }
    }

    /// A line of the engine's. One that differs only in its numbers from another of the last few seconds is counted with it.
    public func engine(_ line: String, at now: Date = Date()) {
        lock.withLock {
            guard let line = cleaned(line) else { return }
            let shape = Self.shape(line)
            // Lines of different kinds come in turns, so more than the last one is looked at.
            if let i = engines.indices.suffix(8).last(where: { engines[$0].shape == shape && now.timeIntervalSince(engines[$0].last) < 5 }) {
                engines[i].count += 1; engines[i].last = now; engines[i].text = line
                return
            }
            engines.append(Line(first: now, last: now, text: line, shape: shape))
            if engines.count > 300 { engines.removeFirst(engines.count - 300) }
        }
    }

    private func cleaned(_ line: String) -> String? {
        let line = Self.clean(line.trimmingCharacters(in: .whitespacesAndNewlines), secrets)
        return line.isEmpty ? nil : line
    }
    private static func shape(_ line: String) -> String { line.replacingOccurrences(of: "[0-9]+", with: "#", options: .regularExpression) }

    /// Both shelves in the order of time.
    public var text: String {
        lock.withLock {
            (own + engines).sorted { $0.first < $1.first }.map { line in
                let when = clock.string(from: line.first)
                return line.count == 1 ? "\(when)  \(line.text)" : "\(when)  (\(line.count) times until \(clock.string(from: line.last))) \(line.text)"
            }.joined(separator: "\n")
        }
    }

    static func clean(_ line: String, _ secrets: [String]) -> String {
        var line = secrets.reduce(line) { $0.replacingOccurrences(of: $1, with: "[name]", options: .caseInsensitive) }
        for (pattern, word) in [
            ("-----BEGIN[\\s\\S]*?(-----END[^-]*-----|$)", "[key]"),
            ("\\b\\d{1,3}(\\.\\d{1,3}){3}\\b", "[address]"),
            ("\\b([0-9a-fA-F]{2}[:-]){5}[0-9a-fA-F]{2}\\b", "[address]"),
            ("(?<![\\w:])(?!4:[24]:[04](?![\\w:]))([0-9a-fA-F]{0,4}:){2,7}[0-9a-fA-F]{0,4}(%\\w+)?(?![\\w:])", "[address]"),
            ("\\b[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}\\b", "[id]"),
            ("\\b[0-9a-fA-F]{16,}\\b", "[id]"),
            ("[\\w.+-]+@[\\w-]+\\.[\\w.]+", "[address]"),
            ("\\b[\\w-]+\\.(local|lan|home|internal)\\b", "[name]"),
            ("(rikey(id)?|uniqueid|uuid|pin|salt)=[^&\\s]+", "$1=[key]"),
        ] {
            line = line.replacingOccurrences(of: pattern, with: word, options: [.regularExpression, .caseInsensitive])
        }
        return line
    }

    /// Facts first, then the log.
    public func report(facts: [(String, String)], at now: Date = Date()) -> String {
        let secrets = lock.withLock { self.secrets }
        let seconds = zone.secondsFromGMT(for: now), away = abs(seconds) / 60
        let day = Self.formatter("yyyy-MM-dd", zone).string(from: now)
        // As a distance from UTC: the zone's name would say where the device is.
        let offset = String(format: "UTC%@%02d:%02d", seconds < 0 ? "-" : "+", away / 60, away % 60)
        return "DuoLight report, \(day), times in \(offset)\n\n" + facts.map { "\($0.0): \(Self.clean($0.1, secrets))" }.joined(separator: "\n") + "\n\nWhat happened, by this device's clock:\n" + text + "\n"
    }
}
