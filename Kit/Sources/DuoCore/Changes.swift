/// Changes to a running stream on their way to DuoShine: one at a time, and always the newest. Without an answer the stream goes on.
/// DuoShine is then asked what it sends, and told again if it isn't that. Times are seconds on any clock that only goes forward.
public struct Changes: Sendable {
    public enum Step: Equatable, Sendable {
        case nothing
        case send(Plan)
        /// Ask for a key frame: the new codec is late.
        case keyFrame
        /// Send this, and ask for a key frame as well: the new codec still hasn't shown.
        case again(Plan)
        /// Ask what DuoShine sends, and hand the answer to `found`.
        case ask
        /// The new codec never showed, so the stream begins anew.
        case restart
    }
    /// What the PC was last asked for, and may have.
    public private(set) var asked: Plan
    /// What it last answered for, and what it had before the last other codec or colour.
    private var confirmed: Plan, before: Plan
    private var isOnItsWay = false
    /// A newer wish waits for its turn.
    private var isHeld = false
    /// DuoShine was asked, and doesn't have it.
    private var isMissing = false
    private var misses = 0
    /// Without an answer: when to ask.
    private var askAt: Double?
    /// When another codec or colour was last sent.
    private var turned = -Double.infinity
    /// A codec that the PC has taken and that hasn't shown yet.
    private var awaited: (codec: Codec, since: Double, reminders: Int)?
    private var shown: Codec

    public init(_ plan: Plan) {
        asked = plan; confirmed = plan; before = plan; shown = plan.codec
    }

    /// Whether `next` may have something to do as time passes.
    public var isOpen: Bool { askAt != nil || isMissing || awaited != nil || isHeld }

    public mutating func next(_ wanted: Plan, now: Double) -> Step {
        isHeld = wanted != asked
        if isOnItsWay { return .nothing }
        if let awaited {
            // DuoShine tries for five seconds itself, and then ends the stream.
            if now - awaited.since >= 6 { return .restart }
            if now - awaited.since >= Self.patience, awaited.reminders < 2 { self.awaited?.reminders = 2; return .again(send(wanted, now: now)) }
            if now - awaited.since >= 0.8, awaited.reminders < 1 { self.awaited?.reminders = 1; return .keyFrame }
        }
        if let askAt {
            guard now >= askAt else { return .nothing }
            isOnItsWay = true
            return .ask
        }
        guard isHeld || isMissing else { return .nothing }
        // The next codec waits a little for the last one to show, and the PC gets a second between other changes of its encoder.
        if let awaited, wanted.codec != awaited.codec, now - awaited.since < Self.patience { return .nothing }
        if !wanted.isCoded(like: asked), now - turned < 1 { return .nothing }
        return .send(send(wanted, now: now))
    }

    /// How long the next codec waits for one that doesn't show.
    static let patience = 1.5

    @discardableResult public mutating func send(_ plan: Plan, now: Double) -> Plan {
        if !plan.isCoded(like: asked) { turned = now }
        asked = plan; isOnItsWay = true; isHeld = false; isMissing = false
        return plan
    }

    /// DuoShine has answered what was sent.
    public mutating func answered(now: Double) {
        isOnItsWay = false; isMissing = false; askAt = nil; misses = 0
        if !asked.isCoded(like: confirmed) { before = confirmed }
        confirmed = asked
        if asked.codec == shown { awaited = nil }
        else if awaited?.codec != asked.codec { awaited = (asked.codec, now, 0) }
    }

    /// No answer, to what was sent or to the question.
    public mutating func missed(now: Double) {
        isOnItsWay = false
        askAt = now + [0.5, 2, 5][min(misses, 2)]
        misses += 1
    }

    /// The answer to the question.
    public mutating func found(_ stream: ShineStatus.Stream?, wanted: Plan, now: Double) {
        isOnItsWay = false; askAt = nil
        // The answer says nothing about the last three, so they are only there if the PC had them before.
        if let stream, wanted.isSent(as: stream), wanted.peak == confirmed.peak, wanted.ownScreen == confirmed.ownScreen, wanted.wireless == confirmed.wireless {
            asked = wanted
            answered(now: now)
        } else { isMissing = true }
    }

    /// DuoShine can't make the codec or colour that it was last asked for. What that was, or nil if something newer is under way.
    public mutating func refused() -> Plan? {
        guard !isOnItsWay, askAt == nil, !isMissing else { return nil }
        let no = asked
        asked.code(like: before)
        confirmed = asked; awaited = nil
        return no
    }

    /// The network is gone. What was under way, or not seen yet, may not have arrived, so it is asked about once the PC is back.
    public mutating func lost(now: Double) {
        guard isOnItsWay || askAt != nil || awaited != nil else { return }
        awaited = nil; askAt = now
    }

    /// The codec of the pictures that are decoded now, `Figures.Reading.decodedCodec`.
    public mutating func saw(_ codec: Codec?) {
        guard let codec else { return }
        shown = codec
        if awaited?.codec == codec { awaited = nil }
    }
}

extension Plan {
    /// Whether both ask for the same codec and colour.
    public func isCoded(like other: Plan) -> Bool { codec == other.codec && hdr == other.hdr && tenBit == other.tenBit && fullColour == other.fullColour }
    mutating func code(like other: Plan) { codec = other.codec; hdr = other.hdr; tenBit = other.tenBit; fullColour = other.fullColour }
    /// Whether DuoShine says that it sends this, as far as it says.
    func isSent(as stream: ShineStatus.Stream) -> Bool {
        stream.codec == codec.rawValue && stream.bits == (tenBit ? 10 : 8) && stream.fullColour == fullColour && stream.hdr == hdr
            && stream.width == size.width && stream.height == size.height && stream.fps == fps && stream.kilobits == megabits * 1000 && stream.protection == protection
    }
}
