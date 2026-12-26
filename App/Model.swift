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
    private var known: KnownPCs { didSet { if pcs != oldValue.pcs { Saved.write(pcs, "pcs"); Log.shared.hide(pcs.map(\.name)) } } }
    var pcs: [PC] { known.pcs }
    private(set) var games: [String: [Game]] { didSet { Saved.write(games, "games") } }
    private(set) var pictures: [String: UIImage] = [:]
    private(set) var answers: [String: Answer] = [:]
    private(set) var pairing = Pairing.none
    private(set) var networkRefused = false
    /// Why a PC that was found can't be used.
    private(set) var unusable: String?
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

    @ObservationIgnored private var mine: Identity?
    /// Asked for again as long as the Keychain doesn't hand it over.
    private var identity: Identity? { if mine == nil { mine = Vault.identity() }; return mine }
    @ObservationIgnored private var finder: Finder?
    @ObservationIgnored private var rounds: Task<Void, Never>?
    @ObservationIgnored private var stopper: Stopper?
    /// PCs that announced themselves and haven't answered yet: address and port. The network tells of each only once, so they are asked again every round.
    @ObservationIgnored private var unanswered: [String: UInt16] = [:]

    private init() {
        player = Player(pads: pads)
        known = KnownPCs(Saved.read("pcs") ?? [])
        games = Saved.read("games") ?? [:]
        lastGame = Saved.read("last") ?? [:]
        Log.shared.hide(pcs.map(\.name) + [UIDevice.current.name])
        if Staging.isOn { Staging.set(self) }
    }

    func wake() {
        guard !Staging.isOn else { return }
        unanswered = [:]
        finder = Finder(found: { [weak self] address, port in MainActor.assumeIsolated { self?.met(address, port) } }, refused: { [weak self] in MainActor.assumeIsolated { self?.networkRefused = true } })
        finder?.start()
        rounds?.cancel()
        rounds = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.player.phase == .idle {
                    for pc in self.pcs { self.check(pc) }
                    for (address, port) in self.unanswered { self.met(address, port, again: true) }
                }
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

    /// Adds a PC by address. It proves who it is, so one that moved keeps its pairing, and nobody else gets it.
    private func met(_ address: String, _ port: UInt16, again: Bool = false) {
        unanswered[address] = nil
        Task {
            guard let problem = await add(address: address, port: port) else { return }
            unanswered[address] = port
            if !again { Log.shared.add("A PC announced itself, but: \(problem)") }
        }
    }

    func add(address: String, port: UInt16 = 47989) async -> String? {
        guard let client = client(PC(id: "", name: "", address: address, port: port)) else { return noKey }
        let mark = known.mark
        switch await off({ try client.find() }) {
        case .failure(let error):
            if (error as? PCError) == .authority { unusable = words(error) }
            return words(error)
        case .success(let found):
            networkRefused = false; unusable = nil
            if let pc = known.found(found, since: mark), player.phase == .idle { check(pc) }
            return nil
        }
    }

    private let noKey = "This device didn't hand over its key. Restart it and try again."

    func check(_ pc: PC) {
        guard let client = client(pc) else { answers[pc.id] = .silent(noKey); return }
        if answers[pc.id] == nil { answers[pc.id] = .asking }
        Task {
            let answer = await off { try client.info() }
            guard known.stillKnows(pc) else { return }
            switch answer {
            case .failure(let error): answers[pc.id] = .silent(words(error))
            case .success(let info):
                let news = answers[pc.id] != .here(info)
                answers[pc.id] = .here(info)
                if info.paired, news { known.change(pc.id) { $0.name = info.name; $0.mac = info.mac ?? $0.mac } }
                if info.paired, news || games[pc.id] == nil { await loadGames(pc, info) }
            }
        }
    }

    private func loadGames(_ pc: PC, _ info: PCInfo) async {
        guard var client = client(pc) else { return }
        client.securePort = info.securePort
        let asking = client
        guard case .success(let list) = await off({ try asking.games() }), known.stillKnows(pc) else { return }
        if games[pc.id] != list { games[pc.id] = list }
        for game in list where pictures[key(pc, game)] == nil {
            if case .success(let data) = await off({ try asking.picture(of: game) }), let image = UIImage(data: data), image.size.width > 1 { pictures[key(pc, game)] = image }
        }
    }

    func key(_ pc: PC, _ game: Game) -> String { "\(pc.id)/\(game.id)" }
    func info(_ pc: PC) -> PCInfo? { if case .here(let info) = answers[pc.id] { info } else { nil } }

    func pair(_ pc: PC) {
        guard let client = client(pc) else { return }
        stopPairing()
        let pin: String, stopper = Stopper()
        do { pin = try PCClient.newPIN() } catch { pairing = .failed(pc, words(error)); return }
        self.stopper = stopper
        pairing = .waiting(pc, pin: pin)
        // A plain word, so the PC's list of devices is readable without giving away anybody's name.
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        Task {
            let result = await off { try client.pair(pin: pin, info: try client.info(), deviceName: device, stopper: stopper) }
            guard self.stopper === stopper else { return }      // stopped, or begun anew
            switch result {
            case .success:
                known.change(pc.id) { $0.paired = true }
                pairing = .none
                if let now = pcs.first(where: { $0.id == pc.id }) { check(now) }
            case .failure(let error): pairing = (error as? PCError) == .cancelled ? .none : .failed(pc, words(error))
            }
        }
    }
    func stopPairing() { stopper?.stop(); stopper = nil; pairing = .none }

    func forget(_ pc: PC) {
        switch pairing { case .waiting(let other, _) where other.id == pc.id, .failed(let other, _) where other.id == pc.id: stopPairing(); default: break }
        known.forget(pc.id); games[pc.id] = nil; answers[pc.id] = nil
    }

    /// The game that runs on the PC, as far as is known.
    func running(_ pc: PC) -> RunningGame? { info(pc).flatMap { info in info.runningGame.map { RunningGame($0, games: games[pc.id] ?? [], pc: info) } } }

    /// Closes this game on the PC, and no other.
    func close(_ game: RunningGame, on pc: PC) {
        guard var client = client(pc), let info = info(pc) else { return }
        client.securePort = info.securePort
        let asking = client
        Task {
            if case .failure(let error) = await off({ try asking.close(game.id) }) { Log.shared.add("Not closed: \(words(error))") }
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
        known.change(pc.id) { $0.lastPlayed = Date() }
        // Whoever presses Play means to leave Desktop or Gaming Mode. For any other game the player is asked.
        let open = running(pc)
        player.play(game, on: pc, info: info, identity: identity, closing: open?.closing == .nothingToLose ? open?.id : nil)
    }

    /// For the pictures in the README: a made-up PC and games, only when asked for on the command line.
    func stage(_ pc: PC, _ list: [Game], _ info: PCInfo, pairing: Pairing = .none, pictures: [Int: UIImage] = [:]) {
        known = KnownPCs([pc]); games = [pc.id: list]; answers = [pc.id: .here(info)]; self.pairing = pairing
        for game in list { self.pictures[key(pc, game)] = pictures[game.id] }
    }
}

/// `-stage home|pair|play|tune|compare|table|about|colours|licences|checks` (or `recolour`: another colour while choosing; `wear`: closes the choice, which changes the icon; `display`: an iPad while a big display has the game; `first`: a PC that never answers; `close`, `closesteam`: another game is in the way) shows a screen without a PC, for taking pictures on a simulator.
/// `-shade blue` chooses the colour, and `-pictures YES` gives some games a picture of their own.
enum Staging {
    static let name: String? = UserDefaults.standard.string(forKey: "stage")
    static var isOn: Bool { name != nil }
    static var onTable: Bool { name?.hasPrefix("table") == true }
    @MainActor static func set(_ model: Model) {
        setvbuf(stdout, nil, _IONBF, 0)
        let pc = PC(id: "stage", name: "Living room PC", address: "192.0.2.1", paired: name != "pair")
        var info = PCInfo(); info.name = pc.name; info.paired = pc.paired; info.runningGame = 2; info.duoShine = name == "close" ? nil : 1; info.codecs = -1
        let games = ["Gaming Mode", "Night Harbour", "Paper Kingdoms", "Orbit Nine", "Desktop"].enumerated().map { Game(id: $0.offset + 1, name: $0.element) }
        model.stage(pc, games, info, pairing: name == "pair" ? .waiting(pc, pin: "4821") : .none,
                    pictures: UserDefaults.standard.bool(forKey: "pictures") ? [1: picture(1), 2: picture(2), 3: picture(3)] : [:])
        if ["play", "tune", "compare", "table", "tabletune", "display"].contains(name) { DispatchQueue.main.async { model.player.playSample() } }
        if name == "display" { model.bigDisplay = true }
        if name?.hasPrefix("close") == true, let other = model.running(pc) { DispatchQueue.main.async { model.player.ask(about: other, before: games[2], on: pc) } }
        if name == "first" { DispatchQueue.main.async { model.play(games[0], on: pc) } }
    }
    /// Something with the shape of a real cover: hills under a sky.
    @MainActor private static func picture(_ number: Int) -> UIImage {
        let colours: [(UIColor, UIColor)] = [(.systemTeal, .systemIndigo), (.systemOrange, .systemPurple), (.systemGreen, .systemBrown)], (sky, land) = colours[number % 3]
        return UIGraphicsImageRenderer(size: CGSize(width: 600, height: 900)).image { drawing in
            sky.setFill(); drawing.fill(CGRect(x: 0, y: 0, width: 600, height: 900))
            UIColor.white.withAlphaComponent(0.85).setFill(); drawing.cgContext.fillEllipse(in: CGRect(x: 330, y: 150, width: 150, height: 150))
            land.setFill(); drawing.cgContext.fillEllipse(in: CGRect(x: -250, y: 480, width: 800, height: 900)); drawing.cgContext.fillEllipse(in: CGRect(x: 150, y: 610, width: 900, height: 900))
        }
    }
}
