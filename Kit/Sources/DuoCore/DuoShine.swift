import Foundation

/// What DuoShine says is happening on the PC, and what it can be asked to change while a game runs.
/// It answers only paired devices, on the same encrypted port as everything else.
public struct ShineStatus: Codable, Equatable, Sendable {
    public struct Stream: Codable, Equatable, Sendable {
        public var width: Int, height: Int, fps: Int, kilobits: Int, protection: Int
        public var codec: String, encoder: String, hdr: Bool, bits: Int, fullColour: Bool
        /// How the picture is taken: "kms", "pipewire" and so on.
        public var capture: String?
        /// The size the game is drawn at, when it differs from what is sent.
        public var sourceWidth: Int?, sourceHeight: Int?
        /// "own" when the game is on a screen made for this device, "tv" when it isn't.
        public var screen: String?
    }
    public var version: String
    public var can: [String]
    public var stream: Stream?
    /// Things asked for and not done, with the reason, by name.
    public var refused: [String: String]?
    /// The answer to `PCClient.move`.
    public var moving: Bool?
    /// Up to 1.3.1: "own", or why the game isn't on such a screen.
    public var screen: String?
    /// Whether the codec, HDR, 10-bit and 4:4:4 can change while the game runs.
    public var changesCodec: Bool { can.contains("codec") }
    /// Whether the game can move between the TV and a screen made for this device.
    public var changesScreen: Bool { can.contains("screen") }
    /// Whether the game goes on when the device gets to the PC over another way, as after it was plugged into a cable.
    public var followsDevice: Bool { can.contains("move") }
    /// Whether it wants to hear that a device leaves for good.
    public var hearsLeaving: Bool { can.contains("leaves") }
    /// Whether it can send a network test, and make clips for a test of the decoder.
    public var testsNetwork: Bool { can.contains("trial") }
    public var makesClips: Bool { can.contains("clip") }
}

struct ShineLeaving: Encodable { var session: String, leaving = true }

struct ShineChange: Encodable { var width: Int, height: Int, fps: Int, kilobits: Int, protection: Int, hdr: Bool, codec: String, bits: Int, fullColour: Bool, screen: String, peak: Int?, session: String?, move: Bool?, wireless: Bool }

extension Plan {
    var screenWord: String { ownScreen ? "own" : "tv" }
    /// What DuoShine is told beside the rest when a game starts or is taken up again.
    var forDuoShine: [(String, String)] { [("duoScreen", screenWord), ("duoWireless", wireless ? "1" : "0"), ("duoLeaves", "1")] + (hdr ? peak.map { [("duoPeak", "\($0)")] } ?? [] : []) }
}

extension PCClient {
    /// The wide picture that Steam shows behind a game. Nil if there is none, or this DuoShine doesn't hand it over yet.
    public func background(of game: Game) throws(PCError) -> Data? {
        guard pc.paired else { throw .notPaired }
        let answer = try send("/duoshine/background", [("appid", "\(game.id)")], pinned: pc.id, timeout: 10000)
        return answer.status == 200 && !answer.body.isEmpty ? answer.body : nil
    }

    public func shine(timeout: UInt32 = 4000) throws(PCError) -> ShineStatus { try shine(nil, timeout: timeout) }

    /// Changes the running stream. The picture follows within a few frames.
    /// `session`: the stream's, so that it is found although this device has just got another address.
    public func change(to plan: Plan, session: String? = nil, timeout: UInt32 = 4000) throws(PCError) -> ShineStatus { try shine(Self.change(plan, session: session), timeout: timeout) }
    /// Tells DuoShine that the stream goes on over the way that this request came. For a few seconds it then follows where the stream asks from.
    public func move(_ session: String, with plan: Plan, timeout: UInt32 = 4000) throws(PCError) -> ShineStatus { try shine(Self.change(plan, session: session, move: true), timeout: timeout) }
    /// Says that this device leaves for good, so the PC needn't wait for it. Without the word it waits a little while.
    public func leave(_ session: String) throws(PCError) {
        _ = try send("/duoshine/stream", pinned: pc.id, post: try? JSONEncoder().encode(ShineLeaving(session: session)), timeout: 1000)
    }
    static func change(_ plan: Plan, session: String? = nil, move: Bool? = nil) -> ShineChange {
        ShineChange(width: plan.size.width, height: plan.size.height, fps: plan.fps, kilobits: plan.megabits * 1000, protection: plan.protection, hdr: plan.hdr,
                    codec: plan.codec.rawValue, bits: plan.tenBit ? 10 : 8, fullColour: plan.fullColour, screen: plan.screenWord, peak: plan.peak, session: session, move: move, wireless: plan.wireless)
    }

    private func shine(_ change: ShineChange?, timeout: UInt32 = 4000) throws(PCError) -> ShineStatus {
        guard pc.paired else { throw .notPaired }
        let body = change.flatMap { try? JSONEncoder().encode($0) }
        let answer = try send("/duoshine/stream", pinned: pc.id, post: body, timeout: timeout)
        guard answer.status == 200 else { throw .refused("DuoShine answered \(answer.status).") }
        do { return try JSONDecoder().decode(ShineStatus.self, from: answer.body) } catch { throw .confused("DuoShine's answer") }
    }
}
