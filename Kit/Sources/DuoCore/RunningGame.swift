/// The game that runs on the PC, and what can truthfully be said about closing it.
public struct RunningGame: Equatable, Sendable {
    public enum Closing: Equatable, Sendable {
        /// Sunshine ends what it started itself. What it handed to a launcher goes on, and it doesn't say which of the two it was.
        case closes
        /// DuoShine on SteamOS hands every game to Steam and can't close it.
        case staysOpen
        /// The entry starts nothing of its own.
        case nothingToLose
    }
    public let id: Int
    /// Nil when it isn't in the PC's list.
    public let name: String?
    public let closing: Closing

    public init(_ id: Int, games: [Game], pc: PCInfo) {
        self.id = id
        name = games.first { $0.id == id }?.name
        // Only DuoShine on SteamOS has this entry in its list.
        let steamOS = pc.duoShine != nil && games.contains { $0.name == "Gaming Mode" }
        closing = name == "Desktop" || steamOS && name == "Gaming Mode" ? .nothingToLose : steamOS && name != nil ? .staysOpen : .closes
    }

    /// The question before closing it. `next`: another game is to be played instead.
    public func question(on pc: String, next: Bool) -> (title: String, words: String, yes: String, no: String) {
        let name = name ?? "the other game"
        switch closing {
        case .closes:
            return ("Close \(name)?", "\(self.name == nil ? "It isn’t in the list of games, but it’s" : "It’s") still running on \(pc). Anything it hasn’t saved is lost. If it was started through Steam or another launcher, it may stay open there.",
                    next ? "Close it and play" : "Close it", "Keep it")
        case .staysOpen:
            return (next ? "Leave \(name) open?" : "Stop \(name) here?", "DuoShine can’t close games in Steam. If it’s still running, it stays open on \(pc)\(next ? ", beside the one you start" : ""). To close it, use its own menu or Steam.",
                    next ? "Play anyway" : "Stop it here", "Not now")
        case .nothingToLose:
            return ("Close \(name)?", "It’s still open on \(pc). It’s no game of its own, so nothing is lost.", next ? "Close it and play" : "Close it", "Keep it")
        }
    }
    /// The button that leads to that question.
    public var button: String { closing == .staysOpen ? "Stop it here" : "Close it" }
}
