import CEngine
import Foundation

/// This device's identity. The key never leaves the Keychain except to be used.
public struct Identity: Codable, Sendable {
    public let certificate: String
    public let key: String

    public init(certificate: String, key: String) { self.certificate = certificate; self.key = key }

    /// Takes a moment: call it away from the main thread.
    public static func make() -> Identity? {
        // RSA-2048 is what every Sunshine accepts.
        var config = CLIENT_KEYPAIR_CONFIG()
        return "RSA".withCString { algorithm in
            "2048".withCString { size in
                config.algorithm = algorithm
                config.parameter = size
                guard let pair = LiGenerateClientKeyPair(&config) else { return nil }
                defer { LiFreeClientKeyPair(pair) }
                return Identity(certificate: String(cString: pair.pointee.clientCertPem), key: String(cString: pair.pointee.clientKeyPem))
            }
        }
    }
}

/// A PC this device knows. Saved as it stands: later versions may only add fields that can be missing.
public struct PC: Identifiable, Codable, Equatable, Sendable {
    /// Its public key, as the engine writes it ("spki-…"). A PC is whoever proves to hold this key; everything else may change.
    public let id: String
    public var name: String
    public var address: String
    public var port: UInt16
    public var paired: Bool
    public var mac: String?
    public var lastPlayed: Date?

    public init(id: String, name: String, address: String, port: UInt16 = 47989, paired: Bool = false, mac: String? = nil) {
        self.id = id; self.name = name; self.address = address; self.port = port; self.paired = paired; self.mac = mac
    }
}

public struct Game: Identifiable, Codable, Hashable, Sendable {
    public var id: Int
    public var name: String
    public var hdr: Bool
    public init(id: Int, name: String, hdr: Bool = false) { self.id = id; self.name = name; self.hdr = hdr }
}

public enum PCError: Error, Equatable, Sendable {
    case unreachable, timedOut, stranger, authority, notPaired, noPIN, wrongPIN, wrongPC, pairingBusy, cancelled
    /// This game runs on the PC, and nobody has agreed to close it.
    case otherGame(Int)
    case refused(String)
    case confused(String)

    public var message: String {
        switch self {
        case .unreachable: "The PC doesn't answer. Is it on, and on the same network?"
        case .timedOut: "The PC took too long to answer."
        case .stranger: "Something at this address isn't the PC DuoLight knows. If you reinstalled Sunshine there, forget this PC and add it again."
        case .notPaired: "This device isn't paired with the PC any more. Pair again to play."
        case .authority: "This PC's certificate comes from a certificate authority. DuoLight only knows PCs by the certificate Sunshine makes for itself. Go back to that one in Sunshine's settings."
        case .noPIN: "This device couldn't make a PIN, so nothing was paired. Restart it and try again."
        case .wrongPC: "Another PC answered than the one you chose, so nothing was paired. Look on the PC whether Sunshine was reinstalled or replaced, then try again."
        case .otherGame: "Another game is running on the PC."
        case .wrongPIN: "That PIN didn't match. Try again."
        case .pairingBusy: "The PC is already pairing with something. Wait a moment, then try again."
        case .cancelled: "Cancelled."
        case .refused(let why): why
        case .confused(let what): "The PC answered with something unexpected: \(what)"
        }
    }
}

/// What the PC says about itself.
public struct PCInfo: Equatable, Sendable {
    public var name = "", version = "", gfeVersion = "", mac: String?
    public var securePort: UInt16 = 47984
    public var paired = false
    public var runningGame: Int?
    public var codecs: Int32 = 0
    /// Set when the PC runs DuoShine.
    public var duoShine: Int?
    /// Whether the game can get a screen made for this device, instead of the TV. Nil if this PC, or its DuoShine, can't.
    public var ownScreen: OwnScreen?
    public enum OwnScreen: String, Sendable {
        case ready
        /// Possible, but not allowed on the PC yet.
        case off
        /// Allowed, but Gaming Mode hasn't started again since.
        case restart
    }
    public init() {}
}

/// Lets a waiting request be stopped from elsewhere.
public final class Stopper: @unchecked Sendable {
    let flag = duo_cancel_new()!
    public init() {}
    public func stop() { duo_cancel_set(flag) }
    public var isStopped: Bool { duo_is_cancelled(flag) }
    deinit { duo_cancel_free(flag) }
}

/// Talks to one PC. Every call blocks, so call from a background task.
public struct PCClient: Sendable {
    public var pc: PC
    public var identity: Identity
    public var securePort: UInt16
    /// Breaks off whatever is being asked, for requests that have none of their own.
    public var stopper: Stopper?

    public init(_ pc: PC, _ identity: Identity, securePort: UInt16? = nil) {
        self.pc = pc
        self.identity = identity
        self.securePort = securePort ?? pc.port - 5
    }

    struct Answer { var status: Int; var body: Data }

    func send(_ path: String, _ query: [(String, String)] = [], pinned: String? = nil, post: Data? = nil,
              timeout: UInt32 = 5000, stopper: Stopper? = nil, largest: Int = 0) throws(PCError) -> Answer {
        let target = query.isEmpty ? path : path + "?" + query.map { "\($0.0)=\(Self.escape($0.1))" }.joined(separator: "&")
        return try request(target, pinned: pinned, post: post, timeout: timeout, stopper: stopper ?? self.stopper, largest: largest)
    }

    func request(_ target: String, pinned: String?, post: Data? = nil, timeout: UInt32, stopper: Stopper? = nil, largest: Int = 0) throws(PCError) -> Answer {
        let body = post.map { [UInt8]($0) }
        var response = duo_request(pc.address, pinned == nil ? pc.port : securePort, target, pinned,
                                   pinned == nil ? nil : identity.certificate, pinned == nil ? nil : identity.key,
                                   body, body?.count ?? 0, "application/json", timeout, stopper?.flag, largest)
        defer { duo_response_free(response) }
        withExtendedLifetime(stopper) {}
        switch response.status {
        case DUO_HTTP_NO_ROUTE: throw .unreachable
        case DUO_HTTP_TIMEOUT: throw .timedOut
        case DUO_HTTP_STRANGER: throw .stranger
        case DUO_HTTP_CANCELLED: throw .cancelled
        case ..<0: throw .confused(response.detail.map { String(cString: $0) } ?? "broken connection")
        default:
            // Handed on as it is: a clip is large.
            let body = response.body.map { Data(bytesNoCopy: $0, count: response.length, deallocator: .free) } ?? Data()
            response.body = nil
            return Answer(status: Int(response.status), body: body)
        }
    }

    static func escape(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")) ?? ""
    }

    // Sunshine tells devices apart by certificate. Every Moonlight sends this same number.
    private var common: [(String, String)] {
        [("uniqueid", "0123456789ABCDEF"), ("uuid", UUID().uuidString.replacingOccurrences(of: "-", with: ""))]
    }

    func ask(_ path: String, _ query: [(String, String)] = [], timeout: UInt32 = 5000) throws(PCError) -> XML {
        guard pc.paired else { throw .notPaired }
        let answer = try send(path, common + query, pinned: pc.id, timeout: timeout)
        guard let xml = XML(answer.body) else { throw .confused("HTTP \(answer.status)") }
        let status = xml.attribute("status_code").flatMap { Int($0) } ?? answer.status
        if status == 401 { throw .notPaired }
        guard status == 200 else { throw .refused(xml.attribute("status_message") ?? "The PC said no (\(status)).") }
        return xml
    }

    /// What the PC says on its open port, which anyone could say. It works before pairing, and tells the secure port.
    private func said(timeout: UInt32) throws(PCError) -> PCInfo {
        let open = try send("/serverinfo", common, timeout: timeout)
        guard let xml = XML(open.body), xml["uniqueid"] != nil else { throw .confused("no server info") }
        var info = Self.read(xml)
        info.paired = false
        return info
    }

    /// The key that the secure port proves to hold.
    private func key(at port: UInt16, timeout: UInt32) throws(PCError) -> String {
        let strings = [pc.address, identity.certificate, identity.key].map { strdup($0)! }
        defer { strings.forEach { free($0) } }
        var config = SERVER_IDENTITY_CONFIG()
        config.address = UnsafePointer(strings[0])
        config.httpsPort = port
        config.timeoutMs = timeout
        config.clientCertPem = UnsafePointer(strings[1])
        config.clientKeyPem = UnsafePointer(strings[2])
        var shown: PSERVER_IDENTITY?
        let status = LiFetchServerIdentity(&config, &shown)
        defer { LiFreeServerIdentity(shown) }
        switch status {
        case LI_SID_OK: if let id = shown?.pointee.serverId { return String(cString: id) } else { throw .confused("no key") }
        case LI_SID_VERIFY_TRUST, LI_SID_HOST_MISMATCH: throw .authority
        case LI_SID_CONNECT_FAILED: throw .unreachable
        default: throw .confused("its secure port shows no certificate (\(status))")
        }
    }

    /// Who is at this address: a PC by its key, with the name it gives itself.
    public func find(timeout: UInt32 = 3000) throws(PCError) -> PC {
        let info = try said(timeout: timeout)
        return PC(id: try key(at: info.securePort, timeout: timeout), name: info.name, address: pc.address, port: pc.port)
    }

    /// Asks this PC, and nobody else, how it is. From a paired one everything comes over the secure port.
    public func info(timeout: UInt32 = 3000) throws(PCError) -> PCInfo {
        var info = try said(timeout: timeout)
        if !pc.paired { guard try key(at: info.securePort, timeout: timeout) == pc.id else { throw .stranger } }
        else {
            var secure = self
            secure.securePort = info.securePort
            do throws(PCError) { info = Self.read(try secure.ask("/serverinfo", timeout: timeout)) }
            catch .notPaired { return info }
            info.paired = true
        }
        return info
    }

    static func read(_ xml: XML) -> PCInfo {
        var info = PCInfo()
        info.name = xml["hostname"] ?? "PC"
        info.version = xml["appversion"] ?? ""
        info.gfeVersion = xml["GfeVersion"] ?? ""
        info.mac = xml["mac"].flatMap { $0 == "00:00:00:00:00:00" ? nil : $0 }
        info.securePort = xml["HttpsPort"].flatMap { UInt16($0) } ?? 47984
        info.paired = xml["PairStatus"] == "1"
        info.runningGame = xml["currentgame"].flatMap { Int($0) }.flatMap { $0 == 0 ? nil : $0 }
        if xml["state"]?.hasSuffix("_SERVER_BUSY") == false { info.runningGame = nil }
        info.codecs = xml["ServerCodecModeSupport"].flatMap { Int32($0) } ?? 0
        info.duoShine = xml["DuoShine"].flatMap { Int($0) }
        info.ownScreen = xml["DuoScreen"].flatMap { PCInfo.OwnScreen(rawValue: $0) }
        return info
    }

    public func games() throws(PCError) -> [Game] {
        try ask("/applist", timeout: 10000).all("App").compactMap { app in
            guard let id = app["ID"].flatMap({ Int($0) }), let name = app["AppTitle"] else { return nil }
            return Game(id: id, name: name, hdr: app["IsHdrSupported"] == "1")
        }
    }

    public func picture(of game: Game) throws(PCError) -> Data {
        guard pc.paired else { throw .notPaired }
        return try send("/appasset", common + [("appid", "\(game.id)"), ("AssetType", "2"), ("AssetIdx", "0")], pinned: pc.id, timeout: 10000).body
    }

    /// The game that runs at this moment.
    func running() throws(PCError) -> Int? { Self.read(try ask("/serverinfo", timeout: 3000)).runningGame }

    /// Closes this game, and no other that may have started since. Sunshine's /cancel itself takes whatever runs.
    public func close(_ game: Int) throws(PCError) {
        guard let now = try running() else { return }
        guard now == game else { throw .otherGame(now) }
        _ = try ask("/cancel", timeout: 10000)
    }

    /// Four digits to type on the PC. Without them there is no pairing.
    public static func newPIN() throws(PCError) -> String { try newPIN(LiGeneratePairingPin) }
    static func newPIN(_ make: () -> UnsafeMutablePointer<CChar>?) throws(PCError) -> String {
        guard let pin = make() else { throw .noPIN }
        defer { LiFreePairingPin(pin) }
        return String(cString: pin)
    }

    /// Waits for the PIN to be typed on the PC, then returns the PC as paired. The engine ends it if another key than this PC's turns up.
    public func pair(pin: String, info: PCInfo, deviceName: String, stopper: Stopper) throws(PCError) -> PC {
        var config = PAIRING_CONFIG()
        // A number of its own for every try. The PC keeps a try that was broken off for five minutes, and a second with the same number is turned away.
        let number = (0..<4).map { _ in String(UInt32.random(in: 0x1000_0000 ... .max), radix: 16, uppercase: true) }.joined()
        let strings = [pin, identity.certificate, identity.key, deviceName, info.version, number, pc.id].map { strdup($0)! }
        defer { strings.forEach { free($0) } }
        config.pin = UnsafePointer(strings[0])
        config.clientCertPem = UnsafePointer(strings[1])
        config.clientKeyPem = UnsafePointer(strings[2])
        config.clientDeviceName = UnsafePointer(strings[3])
        config.appVersion = UnsafePointer(strings[4])
        config.uniqueId = UnsafePointer(strings[5])
        config.expectedServerId = UnsafePointer(strings[6])
        guard let context = LiAllocatePairingContext(&config) else { throw .confused("couldn't prepare pairing") }
        defer { LiFreePairingContext(context) }

        var secure = self
        secure.securePort = info.securePort
        var last: Data?
        var failure: PCError?
        // However it ends without success, the PC is told, so that it doesn't go on waiting or showing a device that isn't asking any more.
        // The last step out of turn does that; the engine's /unpair is something Sunshine doesn't know.
        var done = false
        defer { if !done { _ = try? secure.request("/pair?uniqueid=\(number)&clientpairingsecret=00", pinned: nil, timeout: 2000) } }
        while true {
            var next: PHTTP_REQUEST_DATA?
            let status = last.map { data in data.withUnsafeBytes { LiNextPairingStep(context, &next, $0.bindMemory(to: UInt8.self).baseAddress, data.count) } }
                ?? LiNextPairingStep(context, &next, nil, 0)
            switch status {
            case LI_PS_OK:
                var paired = pc
                paired.paired = true
                done = true
                return paired
            case LI_PS_SEND_REQ: break
            case LI_PS_INCORRECT_PIN: throw .wrongPIN
            case LI_PS_SERVER_ID_MISMATCH: throw .wrongPC
            case LI_PS_ALREADY_IN_PROGRESS: throw .pairingBusy
            default: throw failure ?? .confused("pairing step failed (\(status))")
            }
            guard let next else { throw .confused("no pairing step") }
            defer { LiFreeHttpRequestData(next) }
            let step = next.pointee
            let target = String(cString: step.path) + (step.query.map { "?" + String(cString: $0) } ?? "")
            do throws(PCError) {
                last = try secure.request(target, pinned: step.useHttps ? pc.id : nil, timeout: step.timeoutMs, stopper: failure == nil ? stopper : nil).body
            } catch {
                if failure != nil { throw failure! }
                failure = error
                last = nil
            }
        }
    }

    /// The usual ways to wake a PC: to its address, and to everybody. Whether the system let each go out.
    public func wake() -> (toPC: Bool, toAll: Bool) {
        guard let card = WakeSignal(pc)?.card else { return (false, false) }
        let parts = pc.address.split(separator: "."), near = parts.count == 4 ? parts[0..<3].joined(separator: ".") + ".255" : ""
        let all = [duo_wake(card, "255.255.255.255"), duo_wake(card, near)]
        return (duo_wake(card, pc.address), all.contains(true))
    }
}

/// What wakes a sleeping PC. Its network card looks for it in everything that arrives, wherever in a packet it stands.
public struct WakeSignal: Sendable {
    let card: [UInt8]
    public init?(_ pc: PC) {
        card = (pc.mac ?? "").split(separator: ":").compactMap { UInt8($0, radix: 16) }
        guard card.count == 6 else { return nil }
    }
    public var bytes: [UInt8] { [UInt8](repeating: 255, count: 6) + (0..<16).flatMap { _ in card } }
    /// As the description of a Bonjour service, which consists of entries with their length in front. This is a single one, so that nothing comes in between.
    public var entry: [UInt8] { [UInt8(bytes.count + 2)] + Array("w=".utf8) + bytes }
}

/// Just enough XML for Sunshine's answers: flat elements, attributes on the root, and repeated groups.
struct XML {
    let text: String

    init?(_ data: Data) {
        let text = String(decoding: data, as: UTF8.self)
        guard text.contains("<root") else { return nil }
        self.text = text
    }
    private init(text: String) { self.text = text }

    subscript(name: String) -> String? { inside(name).first.map(Self.plain) }
    func all(_ name: String) -> [XML] { inside(name).map { XML(text: String($0)) } }

    func attribute(_ name: String) -> String? {
        guard let root = text.range(of: "<root"), let end = text[root.upperBound...].firstIndex(of: ">"),
              let start = text[root.upperBound..<end].range(of: " \(name)=\""),
              let close = text[start.upperBound..<end].firstIndex(of: "\"") else { return nil }
        return Self.plain(text[start.upperBound..<close])
    }

    private func inside(_ name: String) -> [Substring] {
        var found: [Substring] = [], rest = text[...]
        while let open = rest.range(of: "<\(name)>"), let close = rest[open.upperBound...].range(of: "</\(name)>") {
            found.append(rest[open.upperBound..<close.lowerBound])
            rest = rest[close.upperBound...]
        }
        return found
    }

    private static func plain(_ text: Substring) -> String {
        guard text.contains("&") else { return String(text) }
        return [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&#39;", "'"), ("&amp;", "&")]
            .reduce(String(text)) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }
}
