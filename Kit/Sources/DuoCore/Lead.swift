import Foundation

/// Finds out how many refreshes after its call the screen shows a picture that is handed over as soon as it is drawn, with no place
/// asked for in advance.
///
/// That is one refresh at best, and more where the system puts the screen together first. It is also more after a picture came too late:
/// the next one is then ready as well, and all that follow may stand in line behind each other for as long as the game runs. So a refresh
/// is left out now and then, to see whether the line gets shorter: soon at first, and ever more seldom where it doesn't help.
public struct Lead: Sendable {
    static let enough = 24
    /// What is counted on now. Two is what the system usually takes.
    public private(set) var refreshes = 2
    private var seen: [Int] = [], wasLate = false
    private var nextTry = 0.0, patience = 1.0

    public init() {}

    /// A picture was on the screen `after` its call, with so much between two refreshes, in the same unit. True if it was later than
    /// expected, and the one before it wasn't: those that only stand in line behind it haven't done anything wrong.
    public mutating func shown(after: Double, refresh: Double) -> Bool {
        guard after > 0, refresh > 0 else { return false }
        let took = max(1, Int((after / refresh).rounded())), isLate = took > refreshes
        seen.append(took)
        if seen.count > Self.enough { seen.removeFirst() }
        defer { wasLate = isLate }
        return isLate && !wasLate
    }

    /// Whether to leave out this refresh. `now` in seconds.
    public mutating func skips(now: Double) -> Bool {
        guard seen.count >= Self.enough else { return false }
        let usual = seen.sorted()[seen.count / 2]
        if usual < refreshes { refreshes = usual; nextTry = now + 1 }
        if usual == 1 { patience = 1; return false }
        guard now >= nextTry else { refreshes = usual; return false }
        nextTry = now + patience; patience = min(patience * 2, 60)
        seen = []
        return true
    }
}
