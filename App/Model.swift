import DuoCore
import Observation
import SwiftUI
import UIKit

/// The PCs this device knows, their games, and whether they answer.
@MainActor @Observable
final class Model {
    static let shared = Model()

    enum Hinge { case closed, half, open }
    enum Answer: Equatable { case asking, here(PCInfo), silent(String) }
    enum Pairing: Equatable { case none, waiting(PC, pin: String), failed(PC, String) }

    let pads = Controllers()
    let player: Player
    private(set) var pcs: [PC] { didSet { Saved.write(pcs, "pcs"); Log.shared.hide(pcs.map(\.name)) } }
    private(set) var games: [String: [Game]] { didSet { Saved.write(games, "games") } }
    private(set) var pictures: [String: UIImage] = [:]
    private(set) var answers: [String: Answer] = [:]
    private(set) var pairing = Pairing.none
    private(set) var networkRefused = false
    private(set) var hinge: Hinge?
    @ObservationIgnored private var folding: Task<Void, Never>?
    /// Opening and closing pass through half folded. Only a Duo that stays there is meant to be.
    func fold(to new: Hinge?) {
        folding?.cancel()
        guard new != hinge else { return }
        guard new == .half else { settle(new); return }
        folding = Task { try? await Task.sleep(for: .milliseconds(600)); if !Task.isCancelled { settle(.half) } }
    }
    private func settle(_ new: Hinge?) {
        if Staging.isOn { print("FOLD \(new.map { "\($0)" } ?? "none")") }
        hinge = new
    }
    var bigDisplay = false
    var lastGame: [String: Int] { didSet { Saved.write(lastGame, "last") } }

    @ObservationIgnored private var known: Identity?
    /// Asked for again as long as the Keychain doesn't hand it over.
    private var identity: Identity? { if known == nil { known = Vault.identity() }; return known }
    @ObservationIgnored private var finder: Finder?
    @ObservationIgnored private var rounds: Task<Void, Never>?
    @ObservationIgnored private var stopper: Stopper?

    private init() {
        player = Player(pads: pads)
        pcs = Saved.read("pcs") ?? []
        games = Saved.read("games") ?? [:]
        lastGame = Saved.read("last") ?? [:]
        Log.shared.hide(pcs.map(\.name) + [UIDevice.current.name])
        if Staging.isOn { Staging.set(self) }
    }

    func wake() {
        guard !Staging.isOn else { return }
        finder = Finder(found: { [weak self] address, port in MainActor.assumeIsolated { self?.met(address, port) } }, refused: { [weak self] in MainActor.assumeIsolated { self?.networkRefused = true } })
        finder?.start()
        rounds?.cancel()
        rounds = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.player.phase == .idle { for pc in self.pcs { self.check(pc) } }
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }
    func rest() { finder?.stop(); finder = nil; rounds?.cancel() }

    private func client(_ pc: PC) -> PCClient? { identity.map { PCClient(pc, $0) } }

    private func off<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async -> Result<T, Error> {
        await withCheckedContinuation { done in DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: Result { try work() }) } }
    }
    private func words(_ error: Error) -> String { (error as? PCError)?.message ?? error.localizedDescription }

    /// Adds a PC by address. It says who it is, so one that moved keeps its pairing.
    private func met(_ address: String, _ port: UInt16) { Task { _ = await add(address: address, port: port) } }

    func add(address: String, port: UInt16 = 47989) async -> String? {
        guard let client = client(PC(id: "", name: "", address: address, port: port)) else { return noKey }
        switch await off({ try client.info() }) {
        case .failure(let error): return words(error)
        case .success(let info):
            networkRefused = false
            if let i = pcs.firstIndex(where: { $0.id == info.id }) {
                if pcs[i].address != address || pcs[i].port != port { pcs[i].address = address; pcs[i].port = port }
                if pcs[i].name != info.name { pcs[i].name = info.name }
            } else {
                pcs.append(PC(id: info.id, name: info.name, address: address, port: port))
                answers[info.id] = .here(info)
            }
            return nil
        }
    }

    private let noKey = "This device didn't hand over its key. Restart it and try again."

    func check(_ pc: PC) {
        guard let client = client(pc) else { answers[pc.id] = .silent(noKey); return }
        if answers[pc.id] == nil { answers[pc.id] = .asking }
        Task {
            switch await off({ try client.info() }) {
            case .failure(let error): answers[pc.id] = .silent(words(error))
            case .success(let info):
                guard info.id == pc.id else { answers[pc.id] = .silent(PCError.unreachable.message); return }
                let news = answers[pc.id] != .here(info)
                answers[pc.id] = .here(info)
                if let i = pcs.firstIndex(where: { $0.id == pc.id }), let mac = info.mac, pcs[i].mac != mac { pcs[i].mac = mac }
                if info.paired, news || games[pc.id] == nil { await loadGames(pc, info) }
            }
        }
    }

    private func loadGames(_ pc: PC, _ info: PCInfo) async {
        guard var client = client(pc) else { return }
        client.securePort = info.securePort
        let asking = client
        guard case .success(let list) = await off({ try asking.games() }) else { return }
        if games[pc.id] != list { games[pc.id] = list }
        for game in list where pictures[key(pc, game)] == nil {
            if case .success(let data) = await off({ try asking.picture(of: game) }), let image = UIImage(data: data), image.size.width > 1 { pictures[key(pc, game)] = image }
        }
    }

    func key(_ pc: PC, _ game: Game) -> String { "\(pc.id)/\(game.id)" }
    func info(_ pc: PC) -> PCInfo? { if case .here(let info) = answers[pc.id] { info } else { nil } }

    func pair(_ pc: PC) {
        guard let client = client(pc) else { return }
        let pin = PCClient.newPIN(), stopper = Stopper()
        self.stopper = stopper
        pairing = .waiting(pc, pin: pin)
        // A plain word, so the PC's list of devices is readable without telling anyone the owner's name.
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        Task {
            let result = await off { () throws -> (PC, PCInfo) in
                let info = try client.info()
                return (try client.pair(pin: pin, info: info, deviceName: device, stopper: stopper), info)
            }
            switch result {
            case .success(let (paired, _)):
                if let i = pcs.firstIndex(where: { $0.id == pc.id }) { pcs[i].certificate = paired.certificate }
                pairing = .none
                if let now = pcs.first(where: { $0.id == pc.id }) { check(now) }
            case .failure(let error): pairing = (error as? PCError) == .cancelled ? .none : .failed(pc, words(error))
            }
        }
    }
    func stopPairing() { stopper?.stop(); pairing = .none }

    func forget(_ pc: PC) { pcs.removeAll { $0.id == pc.id }; games[pc.id] = nil; answers[pc.id] = nil }

    /// Closes the game that is running on the PC.
    func quit(on pc: PC) {
        guard var client = client(pc), let info = info(pc) else { return }
        client.securePort = info.securePort
        let asking = client
        Task {
            _ = await off { try asking.quit() }
            check(pc)
        }
    }

    func wakeUp(_ pc: PC) {
        guard let client = client(pc) else { return }
        answers[pc.id] = .asking
        Task { _ = await off { client.wake() } }
    }

    func play(_ game: Game, on pc: PC) {
        guard let identity, let info = info(pc) else { return }
        lastGame[pc.id] = game.id
        if let i = pcs.firstIndex(where: { $0.id == pc.id }) { pcs[i].lastPlayed = Date() }
        player.play(game, on: pc, info: info, identity: identity)
    }

    /// For the pictures in the README: a made-up PC and games, only when asked for on the command line.
    func stage(_ pc: PC, _ list: [Game], _ info: PCInfo, pairing: Pairing = .none) {
        pcs = [pc]; games = [pc.id: list]; answers = [pc.id: .here(info)]; self.pairing = pairing
    }
}

/// `-stage home|pair|play|tune|compare|table|about|checks` (or `display`: an iPad while a big display has the game; `first`: a PC that never answers) shows a screen without a PC, for taking pictures on a simulator.
enum Staging {
    static let name: String? = UserDefaults.standard.string(forKey: "stage")
    static var isOn: Bool { name != nil }
    static var onTable: Bool { name?.hasPrefix("table") == true }
    @MainActor static func set(_ model: Model) {
        setvbuf(stdout, nil, _IONBF, 0)
        var pc = PC(id: "stage", name: "Living room PC", address: "192.0.2.1"); pc.certificate = name == "pair" ? nil : "-"
        var info = PCInfo(); info.id = pc.id; info.name = pc.name; info.paired = pc.certificate != nil; info.runningGame = 2; info.duoShine = 1; info.codecs = -1
        let games = ["Gaming Mode", "Night Harbour", "Paper Kingdoms", "Orbit Nine", "Desktop"].enumerated().map { Game(id: $0.offset + 1, name: $0.element) }
        model.stage(pc, games, info, pairing: name == "pair" ? .waiting(pc, pin: "4821") : .none)
        if ["play", "tune", "compare", "table", "tabletune", "display"].contains(name) { DispatchQueue.main.async { model.player.playSample() } }
        if name == "display" { model.bigDisplay = true }
        if name == "first" { DispatchQueue.main.async { model.play(games[0], on: pc) } }
    }
}
