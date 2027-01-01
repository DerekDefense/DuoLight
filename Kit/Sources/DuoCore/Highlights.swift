import Foundation

/// Fits an HDR picture into the room that a screen has above ordinary white just now, which changes with its brightness. The system could
/// do it, from the picture's figures, but then it takes a pass of its own for each picture, and the game no longer goes straight to the
/// screen. 1 is ordinary white in all of this. The shader does the same as `fit`.
public struct Highlights: Sendable, Equatable {
    /// The part of the room up to which a picture stays exactly as it is.
    public static let knee = 0.75

    /// The room that is counted on now. It follows the screen's without a jump. Nil until the screen has said something.
    public private(set) var room: Double?

    public init() {}

    /// The next picture is drawn `seconds` after the last one, on a screen that says it has `screen` now. True if the picture looks another way than before.
    public mutating func follow(_ screen: Double, after seconds: Double) -> Bool {
        let screen = max(1, screen)
        guard let old = room, seconds < 1 else { defer { room = screen }; return room != screen }
        guard old != screen else { return false }
        let next = old * pow(screen / old, 1 - exp(-max(0, seconds) / 0.12))
        room = abs(next / screen - 1) < 0.002 ? screen : next
        return true
    }

    /// What to fit a picture into: how far it goes up, and the room for it. Nil if it stays as it is. All in nits, but for `room`.
    ///
    /// `made`: what the PC says of the picture. `wished`: *HDR brightness*, 0 for *Automatic*. `own`: what *Automatic* is on this screen.
    /// A game only learns the wish when it starts again, and until then goes on as bright as before. So this counts on the brighter of them,
    /// and keeps the picture below the wish whatever the game does. Where HDR is forced (`trusts` is false), the screen's room means nothing.
    public static func bounds(made: Double, wished: Double, own: Double, room: Double?, trusts: Bool) -> (peak: Double, room: Double)? {
        let known = trusts ? room : nil
        guard wished > 0 else { return known.map { (made / 203, $0) } }
        return (max(made, wished, own) / 203, min(known ?? .infinity, wished / 203))
    }

    /// How ordinary white is given to the system, where 1 is the usual.
    ///
    /// For its own screen, and wherever it names a headroom, the system makes ordinary white as bright as it sees fit. A display that gets HDR
    /// although the system says it can't (`isForced`) is sent 1 as 100 nits. HDR pictures count on 203, so there everything would be half as
    /// bright as it was made: a display that ends at 2,200 nits ended at what the picture calls more than 4,000.
    public static func white(headroom: Double, isOwn: Bool, isForced: Bool) -> Double {
        isForced && !isOwn && !(headroom > 1.1) ? 2.03 : 1
    }

    /// How bright something that was meant to be `value` is shown, in a picture that goes up to `peak`, with `room` on the screen.
    public static func fit(_ value: Double, peak: Double, room: Double) -> Double {
        let start = room * knee
        guard peak > room, value > start else { return min(value, max(room, peak)) }
        // Begins as steep as the part below, and ends at the room's edge for the brightest there is.
        let t = min((value - start) / (peak - start), 1), steep = (peak - start) / (room - start)
        return start + (room - start) * steep * t / (1 + (steep - 1) * t)
    }
}
