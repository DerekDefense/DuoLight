import CEngine
import Foundation

/// How this device is connected.
public enum Way: String, CaseIterable, Codable, Sendable {
    case wireless, cable
    public var name: String { self == .cable ? "Cable" : "Wi-Fi" }
    public var symbol: String { self == .cable ? "cable.connector" : "wifi" }

    /// What the system says about an interface.
    public enum Kind: Sendable { case wireless, cable, other }

    /// An interface's kind. The system lists those that lead to the internet, and a cable straight to the PC may not be among them.
    /// Apple's devices call Wi-Fi en0, and every network adapter that is plugged in en with another number.
    public static func kind(of interface: String, in all: [(name: String, kind: Kind)]) -> Kind {
        all.first { $0.name == interface }?.kind ?? (interface == "en0" ? .wireless : interface.hasPrefix("en") ? .cable : .other)
    }

    /// Whether there is any way out of this device. Mobile data, and what only tunnels or looks for neighbours, is none.
    /// - addressed: the interfaces that have an address, besides loopback. An IPv6 address that only works on the link doesn't count.
    /// - path: whether the system knows a way to the internet. A cable straight to the PC has none, but it has a route to the PC.
    public static func isConnected(addressed: [String]?, path: Bool, route: String?) -> Bool {
        guard let addressed else { return true }     // the system doesn't say
        return addressed.contains { name in !["lo", "pdp_ip", "utun", "ipsec", "awdl", "llw", "ap"].contains { name.hasPrefix($0) } } && (path || route != nil)
    }

    /// - interface: the one that leads to the PC, if that is known.
    /// - all: every interface that the system lists, its favourite first.
    /// - connected: false means that there is no way at all, and the answer is none.
    /// A VPN has an interface of its own, and what is under it decides.
    public static func through(_ interface: String?, of all: [(name: String, kind: Kind)], connected: Bool = true) -> Way? {
        guard connected else { return nil }
        let kind = interface.map { kind(of: $0, in: all) } ?? .other
        return (kind != .other ? kind : all.first { $0.kind != .other }?.kind) == .cable ? .cable : .wireless
    }
}

/// When to try again to go over to a way that the PC wasn't reached on: every second while that way is new, then every ten.
public struct Retry: Sendable {
    public static let eager = 30.0
    private var seen = "", since = 0.0, next = 0.0
    public init() {}

    /// - way: what tells this way and the interfaces that there are from others. Anything new starts it anew.
    public mutating func isDue(_ way: String, at now: Double) -> Bool {
        if way != seen { seen = way; since = now; next = now }
        return now + 0.25 >= next     // the one who asks does so about once a second
    }
    public mutating func failed(at now: Double) { next = now + (now - since < Self.eager ? 1 : 10) }
}

/// The way to a PC: this device's own address there, and through which interface.
public struct Route: Equatable, Sendable {
    public let address: String, interface: String
    /// The way that was taken before is gone, so there is no staying on it.
    public let isOnly: Bool

    init(_ way: duo_way, isOnly: Bool = false) {
        address = Self.text(way.address); interface = Self.text(way.interface); self.isOnly = isOnly
    }

    /// The way that the system would take now. Asks nobody and doesn't wait, so it can't look up a name.
    public init?(to address: String) {
        var way = duo_way()
        guard duo_find_way(address, &way) else { return nil }
        self.init(way)
    }

    /// The interfaces that have an address, besides loopback. Nil if the system doesn't say.
    public static func addressed() -> [String]? {
        var list = [duo_address](repeating: duo_address(), count: 64)
        let count = Int(duo_addresses(&list, Int32(list.count)))
        guard count >= 0 else { return nil }
        return list.prefix(count).filter { !$0.is_link_local6 }.map { text($0.interface) }
    }

    /// Whether an address still belongs to this device.
    static func exists(_ way: duo_way) -> Bool { !text(way.interface).isEmpty }

    /// Whether a running stream should go over to this. Into a VPN only when there is nothing else.
    public func isBetter(_ all: [(name: String, kind: Way.Kind)]) -> Bool { isOnly || Way.kind(of: interface, in: all) != .other }

    private static func text<T>(_ letters: T) -> String { withUnsafeBytes(of: letters) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } }
}

/// Why a running stream didn't go over to another way.
public enum MoveProblem: Error, Equatable {
    /// The PC isn't reached there, or not yet. The stream goes on as before.
    case notNow(String)
    /// The old way is gone, or half of it, so only a new start helps.
    case broken(String)
}

extension GameStream {
    /// How long a PC is looked for on the only way there is, and how long for the first picture that came that way, in seconds.
    static let patience = 6.0, pictureWait = 3.0
    /// Has the running stream go over to the way that leads to the PC now. Blocks until a picture that came that way is decoded, at most
    /// a few seconds. `plan`: what the PC sends from then on. The smaller one of before and after, so that neither way gets too much.
    public func goOver(with client: PCClient, plan: Plan) throws(MoveProblem) -> ShineStatus {
        let begun = Date()
        func waited(_ since: Date) -> Double { Date().timeIntervalSince(since) }
        func took(_ what: String, since: Date) { Log.shared.add(String(format: "%@ after %.2f s", what, waited(since))) }
        guard let session else { throw .notNow("The stream has no name.") }
        Log.shared.add("Links: \(Links.words)")
        expect(plan)
        while true {
            guard let way = newWay else { throw .notNow("There is no other way any more.") }
            let status: ShineStatus
            // Short: a request on a way that isn't ready yet would use up the patience for all the others.
            do { status = try client.move(session, with: plan, timeout: 1200) } catch {
                // Wi-Fi may need a moment to be of use again after the cable was pulled.
                if way.isOnly, waited(begun) < Self.patience, !isStopping { usleep(150_000); continue }
                if way.isOnly { throw .broken(error.message) }
                throw .notNow(error.message)
            }
            // It may have ended the stream meanwhile.
            guard status.moving == true else { throw way.isOnly ? .broken("DuoShine doesn't know this stream.") : .notNow("DuoShine doesn't know this stream.") }
            took("The PC answered the move", since: begun)
            let told = Date()
            guard move() else { throw .broken("The connections couldn't be made anew.") }
            took("New connections made", since: told)
            var there: (arrived: Int, decoded: Int)?, whole = false, asked = told
            while waited(told) < Self.pictureWait, !isStopping {
                if there == nil, !isMoving { there = figures.counts; took("First packet on the new way", since: told) }
                if let there {
                    let now = figures.counts
                    if !whole, now.arrived > there.arrived { whole = true; took("First whole frame there", since: told) }
                    if now.decoded > there.decoded { took("First decoded frame there", since: told); return status }
                }
                // The request, or what was asked for, may be lost.
                if waited(asked) >= 0.4 { askForKeyFrame(); asked = Date() }
                usleep(2000)
            }
            throw .broken(there == nil ? "Nothing arrived there." : "Nothing was decoded there.")
        }
    }

    /// Before a stream is given up whose move failed: has its goodbye take the way that there is, so that the PC ends it too.
    public func turnToNewWay() { if newWay != nil { _ = move() } }
}
