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
    }
    public var version: String
    public var can: [String]
    public var stream: Stream?
    /// Things asked for and not done, with the reason, by name.
    public var refused: [String: String]?
    /// "own" when the game is on a screen made for this device, otherwise why not.
    public var screen: String?
}

struct ShineChange: Encodable { var width: Int, height: Int, fps: Int, kilobits: Int, protection: Int, hdr: Bool }

extension PCClient {
    public func shine() throws(PCError) -> ShineStatus { try shine(nil) }

    /// Changes the running stream. The picture follows within a few frames.
    public func change(to plan: Plan) throws(PCError) -> ShineStatus {
        try shine(ShineChange(width: plan.size.width, height: plan.size.height, fps: plan.fps, kilobits: plan.megabits * 1000, protection: plan.protection, hdr: plan.hdr))
    }

    private func shine(_ change: ShineChange?) throws(PCError) -> ShineStatus {
        guard let certificate = pc.certificate else { throw .notPaired }
        let body = change.flatMap { try? JSONEncoder().encode($0) }
        let answer = try send("/duoshine/stream", pinned: certificate, post: body, timeout: 4000)
        guard answer.status == 200 else { throw .refused("DuoShine answered \(answer.status).") }
        do { return try JSONDecoder().decode(ShineStatus.self, from: answer.body) } catch { throw .confused("DuoShine's answer") }
    }
}
