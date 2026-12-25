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

/// A PC this device knows.
public struct PC: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var address: String
    public var port: UInt16
    /// The certificate it showed while pairing. Nothing else is accepted from it afterwards.
    public var certificate: String?
    public var mac: String?
    public var lastPlayed: Date?
    public var paired: Bool { certificate != nil }

    public init(id: String, name: String, address: String, port: UInt16 = 47989, certificate: String? = nil, mac: String? = nil) {
        self.id = id; self.name = name; self.address = address; self.port = port; self.certificate = certificate; self.mac = mac
    }
}

public struct Game: Identifiable, Codable, Hashable, Sendable {
    public var id: Int
    public var name: String
    public var hdr: Bool
    public init(id: Int, name: String, hdr: Bool = false) { self.id = id; self.name = name; self.hdr = hdr }
}

public enum PCError: Error, Equatable, Sendable {
    case unreachable, timedOut, stranger, notPaired, wrongPIN, pairingBusy, cancelled
    case refused(String)
    case confused(String)

    public var message: String {
        switch self {
        case .unreachable: "The PC doesn't answer. Is it on, and on the same network?"
        case .timedOut: "The PC took too long to answer."
        case .stranger: "Something at this address isn't the PC you paired with. If you reinstalled Sunshine, forget this PC and pair again."
        case .notPaired: "This device isn't paired with the PC any more. Pair again to play."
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
    public var id = "", name = "", version = "", gfeVersion = "", mac: String?
    public var securePort: UInt16 = 47984
    public var paired = false
    public var runningGame: Int?
    public var codecs: Int32 = 0
    /// Set when the PC runs DuoShine.
    public var duoShine: Int?
    public init() {}
}

/// Lets a waiting request be stopped from elsewhere.
public final class Stopper: @unchecked Sendable {
    let flag = duo_cancel_new()!
    public init() {}
    public func stop() { duo_cancel_set(flag) }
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
              timeout: UInt32 = 5000, stopper: Stopper? = nil) throws(PCError) -> Answer {
        let target = query.isEmpty ? path : path + "?" + query.map { "\($0.0)=\(Self.escape($0.1))" }.joined(separator: "&")
        return try request(target, pinned: pinned, post: post, timeout: timeout, stopper: stopper ?? self.stopper)
    }

    func request(_ target: String, pinned: String?, post: Data? = nil, timeout: UInt32, stopper: Stopper? = nil) throws(PCError) -> Answer {
        let body = post.map { [UInt8]($0) }
        let response = duo_request(pc.address, pinned == nil ? pc.port : securePort, target, pinned,
                                   pinned == nil ? nil : identity.certificate, pinned == nil ? nil : identity.key,
                                   body, body?.count ?? 0, "application/json", timeout, stopper?.flag)
        defer { duo_response_free(response) }
        withExtendedLifetime(stopper) {}
        switch response.status {
        case DUO_HTTP_NO_ROUTE: throw .unreachable
        case DUO_HTTP_TIMEOUT: throw .timedOut
        case DUO_HTTP_STRANGER: throw .stranger
        case DUO_HTTP_CANCELLED: throw .cancelled
        case ..<0: throw .confused(response.detail.map { String(cString: $0) } ?? "broken connection")
        default: return Answer(status: Int(response.status), body: response.body.map { Data(bytes: $0, count: response.length) } ?? Data())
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
        guard let certificate = pc.certificate else { throw .notPaired }
        let answer = try send(path, common + query, pinned: certificate, timeout: timeout)
        guard let xml = XML(answer.body) else { throw .confused("HTTP \(answer.status)") }
        let status = xml.attribute("status_code").flatMap { Int($0) } ?? answer.status
        if status == 401 { throw .notPaired }
        guard status == 200 else { throw .refused(xml.attribute("status_message") ?? "The PC said no (\(status)).") }
        return xml
    }

    public func info(timeout: UInt32 = 3000) throws(PCError) -> PCInfo {
        // The open port works before pairing and tells the secure port. Afterwards only the secure one is believed.
        let open = try send("/serverinfo", common, timeout: timeout)
        guard let xml = XML(open.body), xml["uniqueid"] != nil else { throw .confused("no server info") }
        var info = Self.read(xml)
        info.paired = false
        if pc.certificate != nil {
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
        info.id = xml["uniqueid"] ?? ""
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
        return info
    }

    public func games() throws(PCError) -> [Game] {
        try ask("/applist", timeout: 10000).all("App").compactMap { app in
            guard let id = app["ID"].flatMap({ Int($0) }), let name = app["AppTitle"] else { return nil }
            return Game(id: id, name: name, hdr: app["IsHdrSupported"] == "1")
        }
    }

    public func picture(of game: Game) throws(PCError) -> Data {
        guard let certificate = pc.certificate else { throw .notPaired }
        return try send("/appasset", common + [("appid", "\(game.id)"), ("AssetType", "2"), ("AssetIdx", "0")], pinned: certificate, timeout: 10000).body
    }

    public func quit() throws(PCError) { _ = try ask("/cancel", timeout: 10000) }

    /// Four digits to type on the PC.
    public static func newPIN() -> String {
        guard let pin = LiGeneratePairingPin() else { return "0000" }
        defer { LiFreePairingPin(pin) }
        return String(cString: pin)
    }

    /// Waits for the PIN to be typed on the PC, then returns the PC with its certificate.
    public func pair(pin: String, info: PCInfo, deviceName: String, stopper: Stopper) throws(PCError) -> PC {
        var config = PAIRING_CONFIG()
        // A number of its own for every try. The PC keeps a try that was broken off for five minutes, and a second with the same number is turned away.
        let number = (0..<4).map { _ in String(UInt32.random(in: 0x1000_0000 ... .max), radix: 16, uppercase: true) }.joined()
        let strings = [pin, identity.certificate, identity.key, deviceName, info.version, number].map { strdup($0)! }
        defer { strings.forEach { free($0) } }
        config.pin = UnsafePointer(strings[0])
        config.clientCertPem = UnsafePointer(strings[1])
        config.clientKeyPem = UnsafePointer(strings[2])
        config.clientDeviceName = UnsafePointer(strings[3])
        config.appVersion = UnsafePointer(strings[4])
        config.uniqueId = UnsafePointer(strings[5])
        guard let context = LiAllocatePairingContext(&config) else { throw .confused("couldn't prepare pairing") }
        defer { LiFreePairingContext(context) }

        var secure = self
        secure.securePort = info.securePort
        var last: Data?
        var certificate: String?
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
                guard let certificate else { throw .confused("no certificate") }
                var paired = pc
                paired.certificate = certificate
                done = true
                return paired
            case LI_PS_SEND_REQ: break
            case LI_PS_INCORRECT_PIN: throw .wrongPIN
            case LI_PS_ALREADY_IN_PROGRESS: throw .pairingBusy
            default: throw failure ?? .confused("pairing step failed (\(status))")
            }
            guard let next else { throw .confused("no pairing step") }
            defer { LiFreeHttpRequestData(next) }
            let step = next.pointee
            let target = String(cString: step.path) + (step.query.map { "?" + String(cString: $0) } ?? "")
            let pinned = step.useHttps ? step.unverifiedCertPem.map { String(cString: $0) } : nil
            // DuoLight only knows PCs by the certificate they show here. One without can't be checked, so it's refused.
            if step.useHttps && pinned == nil { throw .confused("no certificate to check") }
            if let pinned { certificate = pinned }
            do throws(PCError) {
                last = try secure.request(target, pinned: pinned, timeout: step.timeoutMs, stopper: failure == nil ? stopper : nil).body
            } catch {
                if failure != nil { throw failure! }
                failure = error
                last = nil
            }
        }
    }

    public func wake() {
        guard let mac = pc.mac else { return }
        let bytes = mac.split(separator: ":").compactMap { UInt8($0, radix: 16) }
        guard bytes.count == 6 else { return }
        _ = duo_wake(bytes, "255.255.255.255")
        let parts = pc.address.split(separator: ".")
        if parts.count == 4 { _ = duo_wake(bytes, parts[0..<3].joined(separator: ".") + ".255") }
    }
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
