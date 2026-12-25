import DuoCore
import Foundation
import Security

/// Looks for PCs on the network. Sunshine announces itself.
final class Finder: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    private var browser: NetServiceBrowser?
    private var resolving: [NetService] = []
    private let found: (String, UInt16) -> Void
    private let refused: () -> Void

    init(found: @escaping (String, UInt16) -> Void, refused: @escaping () -> Void) { self.found = found; self.refused = refused }

    func start() {
        stop()
        let browser = NetServiceBrowser()
        browser.delegate = self
        browser.searchForServices(ofType: "_nvstream._tcp", inDomain: "local.")
        self.browser = browser
    }
    func stop() { browser?.stop(); browser = nil; resolving.forEach { $0.stop() }; resolving = [] }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        service.delegate = self
        resolving.append(service)
        service.resolve(withTimeout: 5)
    }
    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch error: [String: NSNumber]) {
        // -72008 is what the system says when the owner said no to the local network.
        if error[NetService.errorCode]?.intValue == -72008 { refused() }
    }
    func netServiceDidResolveAddress(_ service: NetService) {
        var best: String?
        for data in service.addresses ?? [] {
            var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let status = data.withUnsafeBytes { getnameinfo($0.bindMemory(to: sockaddr.self).baseAddress, socklen_t(data.count), &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST) }
            guard status == 0 else { continue }
            let address = String(cString: text)
            if !address.contains(":") { best = address; break }
            if best == nil, !address.hasPrefix("fe80") { best = address }
        }
        if let best { found(best, UInt16(service.port)) }
        service.stop()
        resolving.removeAll { $0 === service }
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
