/// The PCs this device knows, one for each key. Finding and asking take a while, so every answer is held against the list as it is by then.
public struct KnownPCs: Sendable {
    public private(set) var pcs: [PC]
    private var forgotten: [String] = []
    public init(_ pcs: [PC]) { self.pcs = pcs }

    /// To be taken before a search begins.
    public var mark: Int { forgotten.count }

    /// A PC has proven its key at an address. A paired one keeps its name until it gives another over the secure port.
    /// One that was forgotten while the search went on doesn't come back. Returns the PC as it is known now.
    public mutating func found(_ pc: PC, since mark: Int) -> PC? {
        guard !forgotten[mark...].contains(pc.id) else { return nil }
        guard let i = pcs.firstIndex(where: { $0.id == pc.id }) else { pcs.append(pc); return pc }
        pcs[i].address = pc.address
        pcs[i].port = pc.port
        if !pcs[i].paired { pcs[i].name = pc.name }
        return pcs[i]
    }

    /// `pc` was asked how it is. False when it was forgotten, paired or found elsewhere since then: the answer no longer counts.
    public func stillKnows(_ pc: PC) -> Bool { pcs.contains { $0.id == pc.id && $0.address == pc.address && $0.port == pc.port && $0.paired == pc.paired } }

    public mutating func change(_ id: String, _ how: (inout PC) -> Void) { if let i = pcs.firstIndex(where: { $0.id == id }) { how(&pcs[i]) } }

    public mutating func forget(_ id: String) { pcs.removeAll { $0.id == id }; forgotten.append(id) }
}
