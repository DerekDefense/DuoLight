import Foundation

/// Keeps the last few hundred log lines in memory and turns them into a report that can be read before it is shared.
/// Names, addresses and keys are taken out as lines come in, so they are never kept at all.
public final class Log: @unchecked Sendable {
    public static let shared = Log()
    private let lock = NSLock()
    private var lines: [String] = [], secrets: [String] = []
    private let started = Date()

    /// Words that must never appear, such as the PC's name.
    public func hide(_ words: [String]) {
        lock.withLock {
            for word in words where word.count > 2 && !secrets.contains(word) { secrets.append(word) }
            secrets.sort { $0.count > $1.count }
            lines = lines.map { Self.clean($0, secrets) }
        }
    }

    public func add(_ line: String) {
        lock.withLock {
            let clean = Self.clean(line.trimmingCharacters(in: .whitespacesAndNewlines), secrets)
            guard !clean.isEmpty else { return }
            lines.append(String(format: "%7.2f  ", Date().timeIntervalSince(started)) + clean)
            if lines.count > 600 { lines.removeFirst(100) }
        }
    }

    public var text: String { lock.withLock { lines.joined(separator: "\n") } }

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
    public func report(facts: [(String, String)]) -> String {
        let secrets = lock.withLock { self.secrets }
        return "DuoLight report\n\n" + facts.map { "\($0.0): \(Self.clean($0.1, secrets))" }.joined(separator: "\n") + "\n\nWhat happened, in seconds since the app opened:\n" + text + "\n"
    }
}
