import dnssd
import DuoCore
import Foundation
import Security

/// Looks for PCs on the network. Sunshine announces itself.
///
/// Everything here is asked of the local network only. With the simpler NetService the system also asks the network's name
/// server, as part of every such search, whether anybody runs a domain called "local" (seen in a recording, tools/traffic).
final class Finder {
    private static let here = DNSServiceFlags(kDNSServiceFlagsForceMulticast)
    private var browser: DNSServiceRef?
    private var asking: [ObjectIdentifier: Asking] = [:]
    fileprivate let found: (String, UInt16) -> Void
    private let refused: () -> Void

    init(found: @escaping (String, UInt16) -> Void, refused: @escaping () -> Void) { self.found = found; self.refused = refused }
    deinit { stop() }

    func start() {
        stop()
        var ref: DNSServiceRef?
        let status = DNSServiceBrowse(&ref, Self.here, 0, "_nvstream._tcp", "local.", { _, flags, interface, error, name, type, domain, context in
            let finder = Unmanaged<Finder>.fromOpaque(context!).takeUnretainedValue()
            // What the system says when the local network was refused.
            if error == DNSServiceErrorType(kDNSServiceErr_PolicyDenied) { finder.refused() }
            guard error == 0, flags & DNSServiceFlags(kDNSServiceFlagsAdd) != 0, let name, let type, let domain else { return }
            finder.ask(Asking(finder, interface), name, type, domain)
        }, Unmanaged.passUnretained(self).toOpaque())
        if status == DNSServiceErrorType(kDNSServiceErr_PolicyDenied) { refused() }
        guard status == 0, let ref else { return }
        browser = ref
        DNSServiceSetDispatchQueue(ref, .main)
    }
    func resume() { if browser == nil { start() } }
    func stop() {
        asking.values.forEach { $0.end() }
        asking = [:]
        if let browser { DNSServiceRefDeallocate(browser) }
        browser = nil
    }

    /// First the PC's own name and port, then its address.
    private func ask(_ one: Asking, _ name: UnsafePointer<CChar>, _ type: UnsafePointer<CChar>, _ domain: UnsafePointer<CChar>) {
        asking[ObjectIdentifier(one)] = one
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak one] in if let one { self?.done(one) } }
        var ref: DNSServiceRef?
        let status = DNSServiceResolve(&ref, Self.here, one.interface, name, type, domain, { _, _, _, error, _, host, port, _, _, context in
            let one = Unmanaged<Asking>.fromOpaque(context!).takeUnretainedValue()
            guard error == 0, let host, one.port == nil else { return }
            one.port = UInt16(bigEndian: port)
            one.lookUp(host, Finder.here)
        }, one.pointer)
        if status == 0, let ref { one.keep(ref) } else { done(one) }
    }
    fileprivate func done(_ one: Asking) {
        one.end()
        asking[ObjectIdentifier(one)] = nil
    }
}

/// One PC that was heard of and whose address isn't known yet.
private final class Asking {
    private weak var finder: Finder?
    let interface: UInt32
    var port: UInt16?
    private var refs: [DNSServiceRef] = [], second: String?
    var pointer: UnsafeMutableRawPointer { Unmanaged.passUnretained(self).toOpaque() }

    init(_ finder: Finder, _ interface: UInt32) { self.finder = finder; self.interface = interface }
    func keep(_ ref: DNSServiceRef) { refs.append(ref); DNSServiceSetDispatchQueue(ref, .main) }
    func end() { refs.forEach { DNSServiceRefDeallocate($0) }; refs = [] }

    func lookUp(_ host: UnsafePointer<CChar>, _ flags: DNSServiceFlags) {
        var ref: DNSServiceRef?
        let status = DNSServiceGetAddrInfo(&ref, flags, interface, DNSServiceProtocol(kDNSServiceProtocol_IPv4 | kDNSServiceProtocol_IPv6), host, { _, flags, _, error, _, address, _, context in
            guard error == 0, flags & DNSServiceFlags(kDNSServiceFlagsAdd) != 0, let address else { return }
            var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let size = socklen_t(address.pointee.sa_family == sa_family_t(AF_INET) ? MemoryLayout<sockaddr_in>.size : MemoryLayout<sockaddr_in6>.size)
            guard getnameinfo(address, size, &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST) == 0 else { return }
            Unmanaged<Asking>.fromOpaque(context!).takeUnretainedValue().heard(String(cString: text))
        }, pointer)
        if status == 0, let ref { keep(ref) }
    }

    /// The short kind of address if there is one. Another only if none comes within a second.
    private func heard(_ address: String) {
        if !address.contains(":") { tell(address) }
        else if second == nil, !address.hasPrefix("fe80") {
            second = address
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in if let self, !self.refs.isEmpty { self.tell(address) } }
        }
    }
    private func tell(_ address: String) {
        guard let finder, let port else { return }
        // Not from within the answer itself, which still belongs to what is being ended.
        DispatchQueue.main.async { [self] in
            guard !refs.isEmpty else { return }
            finder.done(self)
            finder.found(address, port)
        }
    }
}

/// Wakes a sleeping PC through Bonjour.
///
/// The usual way is a packet to everybody, but iOS keeps that for apps with a permission from Apple, and says nothing. What a
/// service says about itself reaches everybody too. So DuoLight offers a service for a few seconds, with a random name, that
/// nobody can use, and its description is the signal.
final class Waker {
    private var ref: DNSServiceRef?
    deinit { stop() }

    func send(_ signal: WakeSignal) {
        stop()
        let name = "wake-" + String(UInt32.random(in: 0 ... .max), radix: 36), entry = signal.entry
        // With a host of its own. Otherwise this device's name would go along.
        let status = DNSServiceRegister(&ref, 0, 0, name, "_duolight-wake._udp", "local.", name + ".local.", UInt16(9).bigEndian, UInt16(entry.count), entry, { _, _, error, _, _, _, _ in
            Log.shared.add("Wake: Bonjour \(error == 0 ? "sent it" : "refused (\(error))")")
        }, nil)
        guard status == 0, let ref else { Log.shared.add("Wake: Bonjour refused at once (\(status))"); return }
        DNSServiceSetDispatchQueue(ref, .main)
    }
    func stop() {
        if let ref { DNSServiceRefDeallocate(ref) }
        ref = nil
    }
}

/// This device's key, kept in the Keychain and never copied to a backup or another device.
enum Vault {
    private static let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.derekdefense.duolight", kSecAttrAccount: "identity"]

    static func identity() -> Identity? {
        var item: CFTypeRef?
        let asked = query.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        let answer = SecItemCopyMatching(asked as CFDictionary, &item)
        if answer == errSecSuccess, let data = item as? Data, let saved = try? JSONDecoder().decode(Identity.self, from: data) { return saved }
        // A new key means pairing every PC again, so only when there really is none. (An unsigned app on a simulator has no Keychain.)
        guard answer == errSecSuccess || answer == errSecItemNotFound || Staging.isOn else { Log.shared.add("Keychain: couldn't read the key (\(answer))"); return nil }
        guard let new = Identity.make(), let data = try? JSONEncoder().encode(new) else { return nil }
        SecItemDelete(query as CFDictionary)
        let status = SecItemAdd(query.merging([kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 } as CFDictionary, nil)
        if status != errSecSuccess { Log.shared.add("Keychain: couldn't save (\(status))") }
        return new
    }
}
