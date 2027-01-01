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
    /// The wide pictures that Steam shows behind a game, from DuoShine. Only of the games looked at last, as each takes about 5 MB.
    private(set) var backgrounds: [String: UIImage] = [:]
    @ObservationIgnored private var latest: [String] = []
    @ObservationIgnored private var without: Set<String> = []
    /// PCs whose games are being read, and those of which something didn't come.
    @ObservationIgnored private var reading: Set<String> = []
    @ObservationIgnored private var unfinished: Set<String> = []
    private(set) var answers: [String: Answer] = [:]
    /// PCs that are being woken, and those that stayed asleep.
    private(set) var waking: Set<String> = []
    private(set) var asleep: Set<String> = []
    @ObservationIgnored private var misses: [String: Int] = [:]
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
    /// The menu of the running game, one for this device and for a big display.
    @ObservationIgnored let deck = Deck()
    /// A test of the network or the decoder runs, and nothing else should be on the air.
    @ObservationIgnored var testing = false
    /// A big display has the game, and this device the controls.
    var bigDisplay = false
    /// DuoLight's own window lies on a big display, which an iPad allows.
    var isOnDisplay = false
    /// A display is connected that a game could have.
    var displayAvailable = false
    /// Whether a game has a big display now, or would have it.
    var hasDisplay: Bool { bigDisplay || isOnDisplay || displayAvailable }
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
        deck.player = player
        deck.pads = pads
        player.slowChanged = { [deck] in deck.slowTile($0) }
        known = KnownPCs(Saved.read("pcs") ?? [])
        games = Saved.read("games") ?? [:]
        lastGame = Saved.read("last") ?? [:]
        Log.shared.hide(pcs.map(\.name) + [UIDevice.current.name])
        if Staging.isOn { Staging.set(self) }
    }

    func wake() {
        guard !Staging.isOn else { return }
        unanswered = [:]; without = []
        unfinished = Set(pcs.map(\.id))     // a game may have been installed since
        finder = Finder(found: { [weak self] address, port in MainActor.assumeIsolated { self?.met(address, port) } }, refused: { [weak self] in MainActor.assumeIsolated { self?.networkRefused = true } })
        finder?.start()
        rounds?.cancel()
        rounds = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.player.phase == .idle, !self.testing {
                    self.finder?.resume()
                    for pc in self.pcs { self.check(pc) }
                    for (address, port) in self.unanswered { self.met(address, port, again: true) }
                } else { self.finder?.stop() }     // nothing else on the air while a game is played
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }
    func rest() { finder?.stop(); finder = nil; rounds?.cancel() }

    func client(_ pc: PC) -> PCClient? { identity.map { PCClient(pc, $0) } }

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
            case .failure(let error):
                // One that has just been there gets a second chance. It may only be busy ending a game's stream.
                misses[pc.id, default: 0] += 1
                if case .here = answers[pc.id], misses[pc.id] == 1 { return }
                answers[pc.id] = .silent(words(error))
            case .success(let info):
                misses[pc.id] = nil
                if waking.contains(pc.id) { waking.remove(pc.id); Log.shared.add("Wake: the PC is there") }
                if asleep.contains(pc.id) { asleep.remove(pc.id) }
                let news = answers[pc.id] != .here(info)
                answers[pc.id] = .here(info)
                if info.paired, news { known.change(pc.id) { $0.name = info.name; $0.mac = info.mac ?? $0.mac } }
                if info.paired, news || games[pc.id] == nil || unfinished.contains(pc.id) { await loadGames(pc, info) }
            }
        }
    }

    private func loadGames(_ pc: PC, _ info: PCInfo) async {
        guard !reading.contains(pc.id), var client = client(pc) else { return }
        reading.insert(pc.id); defer { reading.remove(pc.id) }
        unfinished.remove(pc.id)
        client.securePort = info.securePort
        let asking = client
        guard case .success(let list) = await off({ try asking.games() }), known.stillKnows(pc) else { return }
        if games[pc.id] != list { games[pc.id] = list }
        for game in list where pictures[key(pc, game)] == nil {
            guard case .success(let data) = await off({ try asking.picture(of: game) }) else { unfinished.insert(pc.id); continue }     // the next round asks again
            if let image = UIImage(data: data), image.size.width > 1 { pictures[key(pc, game)] = image }
        }
    }

    func fetchBackground(_ game: Game, on pc: PC) async {
        let key = key(pc, game)
        if backgrounds[key] != nil { latest.removeAll { $0 == key }; latest.append(key); return }
        guard !without.contains(key), let info = info(pc), info.paired, info.duoShine != nil, var client = client(pc) else { return }
        client.securePort = info.securePort
        let asking = client
        // Unpacked here and not while it is being drawn.
        let answer = await off { try asking.background(of: game).flatMap { UIImage(data: $0)?.preparingForDisplay() } }
        guard case .success(let image) = answer else { return }
        guard let image, image.size.width > image.size.height else { without.insert(key); return }
        backgrounds[key] = image
        latest.append(key)
        if latest.count > 9 { backgrounds[latest.removeFirst()] = nil }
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
        guard let client = client(pc), let signal = WakeSignal(pc), !waking.contains(pc.id) else { return }
        waking.insert(pc.id); asleep.remove(pc.id)
        Task {
            // Most are there after ten seconds. The signal goes out anew a few times, as nothing says whether it arrived.
            let waker = Waker()
            for turn in 0..<4 where waking.contains(pc.id) {
                waker.send(signal)
                if case .success(let sent) = await off({ client.wake() }), turn == 0 { Log.shared.add("Wake: to the PC \(sent.toPC ? "sent" : "refused"), to everybody \(sent.toAll ? "sent" : "refused")") }
                try? await Task.sleep(for: .seconds(11))
            }
            waker.stop()
            if waking.contains(pc.id) { waking.remove(pc.id); asleep.insert(pc.id); Log.shared.add("Wake: no answer from the PC") }
        }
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
    func stage(_ pc: PC, _ list: [Game], _ info: PCInfo, pairing: Pairing = .none, pictures: [Int: UIImage] = [:], backgrounds: [Int: UIImage] = [:]) {
        known = KnownPCs([pc]); games = [pc.id: list]; answers = [pc.id: .here(info)]; self.pairing = pairing
        for game in list { self.pictures[key(pc, game)] = pictures[game.id]; self.backgrounds[key(pc, game)] = backgrounds[game.id] }
    }
    func lose(_ pc: PC) { answers[pc.id] = .silent(words(PCError.unreachable)); wakeUp(pc) }
}

/// `-stage home|homepad|settings|settingspad|pair|play|tune|tunepad|compare|table|about|version|colours|licences|checks|test|test-network|test-decoder|test-wifi|slow|slow-pad` (or `settings-` and a setting's name in the code: scrolled to it; `version`: the end of the About page; `recolour`: another colour while choosing; `wear`: closes the choice, which changes the icon; `display`: this device while a big display has the game, `display-menu`: with the menu for fingers, `display-keyboard`: with the keyboard; `tv`: what the display shows, 16:9 on the device, `tv-menu`: with the controller's row, `tv-video` and `tv-video-half`: the picture as a display gets it, as a video; `first`: a PC that never answers; `asleep`: one that is being woken, and stays asleep; `close`, `closesteam`: another game is in the way) shows a screen without a PC, for taking pictures on a simulator.
/// `settings-` with `wifi`, `cable` or `game` in it: the page for Wi-Fi, for the cable, or for one game with changes of its own. `every` with it: for every game, `own`: at the list of such games, `reset`: asking before one is reset. `moved` and `cable` after any stage with a game: it comes by cable, and has just gone over to it.
/// `test`: *Test your setup* after *Find the best settings*, with made-up results; `-network` in the middle of a run, `-decoder` with two results, `-wifi` the guide. `slow`: the offer for a slow Wi-Fi over the game; `-pad`: the row with its tile.
/// The screen passes for one of 120 Hz, which no simulator has. `-shade blue` chooses the colour, and `-pictures YES` gives some games a picture of their own.
enum Staging {
    static let name: String? = UserDefaults.standard.string(forKey: "stage")
    static var isOn: Bool { name != nil }
    static var onTable: Bool { name?.hasPrefix("table") == true }
    /// The display's picture, on the device.
    static var isTV: Bool { words.first == "tv" }
    /// Stages with a game that a PC seems to send are put together from words:
    /// `line`, `card`, `path`: the figures. With `-pc`, `-wifi`, `-late`, `-device` or `-game` something isn't well, and with
    /// `-small` or `-large` they are of that size. `settings-figures` is where the size is chosen.
    /// `knob-ownScreen`, `knob-peak`, or any other setting's name in the code. With `-off` or `-restart`, or `-old` for an older DuoShine, that is what the PC says.
    /// `knob-accurate`, also with `-finding`, `-yours` or `-unknown`: what it says about the brightness.
    /// `leave`: the ring. `-note` adds the note about the brightness. Any of them can end in `-touch` or `-pad`, for the menu in that shape, or in `-hint`, for the controller's combinations.
    static let words = name?.split(separator: "-").map(String.init) ?? []
    static var knob: Knob? { words.first == "knob" && words.count > 1 ? Knob(rawValue: words[1]) : nil }
    private static var style: FigureStyle? { words.first.flatMap { FigureStyle(rawValue: $0) } }
    @MainActor static func set(_ model: Model) {
        setvbuf(stdout, nil, _IONBF, 0)
        let pc = PC(id: "stage", name: "Living room PC", address: "192.0.2.1", paired: name != "pair", mac: "02:00:5E:12:34:56")
        var info = PCInfo(); info.name = pc.name; info.paired = pc.paired; info.runningGame = 2; info.duoShine = name == "close" ? nil : 1; info.codecs = -1
        let games = ["Gaming Mode", "Night Harbour", "Paper Kingdoms", "Orbit Nine", "Desktop"].enumerated().map { Game(id: $0.offset + 1, name: $0.element) }
        model.stage(pc, games, info, pairing: name == "pair" ? .waiting(pc, pin: "4821") : .none,
                    pictures: UserDefaults.standard.bool(forKey: "pictures") ? [1: picture(1), 2: picture(2), 3: picture(3)] : [:],
                    backgrounds: UserDefaults.standard.bool(forKey: "pictures") ? [1: picture(1, wide: true), 2: picture(2, wide: true), 3: picture(3, wide: true)] : [:])
        if name == "homepad" { walk(model) }
        if name == "asleep" { DispatchQueue.main.async { model.lose(pc) } }
        if ["play", "tune", "tunepad", "compare", "table", "tabletune"].contains(name) { DispatchQueue.main.async { model.player.playSample() } }
        if style != nil || knob != nil || ["leave", "tv", "display", "slow"].contains(words.first) {
            info.ownScreen = words.contains("off") ? .off : words.contains("restart") ? .restart : words.contains("old") ? nil : .ready
            DispatchQueue.main.async { [info] in
                model.player.pose(games[1], on: pc, info: info, trouble)
                // This device shows no game then, so nothing else says which screen it is on.
                if words.first == "display" { model.player.shown(on: .display, pixels: Size(3840, 2160), hertz: 120, headroom: 4) }
            }
        }
        UserDefaults.standard.set((style ?? (isTV ? .card : .off)).rawValue, forKey: FigureStyle.key)
        UserDefaults.standard.set((words.compactMap { FigureSize(rawValue: $0) }.first ?? .medium).rawValue, forKey: FigureSize.key)
        if words.first == "display" { model.bigDisplay = true }
        if name?.hasPrefix("close") == true, let other = model.running(pc) { DispatchQueue.main.async { model.player.ask(about: other, before: games[2], on: pc) } }
        if name == "first" { DispatchQueue.main.async { model.play(games[0], on: pc) } }
    }
    /// Measurements as they are when something isn't well. What is said about them is found out as in a real game.
    private static func trouble(_ r: inout Figures.Reading) {
        func all(_ fps: Double) { r.madeFPS = fps; r.arrivingFPS = fps; r.shownFPS = fps }
        for word in words.dropFirst() {
            switch word {
            case "pc": all(93); r.pc = 11.5
            case "wifi": r.arrivingFPS = 113; r.shownFPS = 113; r.lostLately = 7; r.network = 8
            case "late": r.arrivingFPS = 117; r.shownFPS = 114; r.pauses = 3; r.longestPause = 80; r.network = 22
            case "device": r.shownFPS = 84; r.decode = 12.6
            case "game": all(60)
            default: break
            }
        }
    }
    /// From a game's menu back home, and on with the controller: who gets its presses then?
    @MainActor private static func walk(_ model: Model) {
        Task {
            model.player.playSample()
            try? await Task.sleep(for: .seconds(2))
            model.pads.taker?(.back)      // leaves the sample from both shapes of the menu, as Leave does
            try? await Task.sleep(for: .seconds(2))
            for press in [Press.right, .up] { model.pads.taker?(press) }
            print("CHECK pad: at home \(model.pads.atHome), \(model.pads.taker == nil ? "nobody" : "somebody") listens")
        }
    }
    /// Something with the shape of a real cover, or of the wide picture behind a game: hills under a sky.
    @MainActor private static func picture(_ number: Int, wide: Bool = false) -> UIImage {
        let colours: [(UIColor, UIColor)] = [(.systemTeal, .systemIndigo), (.systemOrange, .systemPurple), (.systemGreen, .systemBrown)], (sky, land) = colours[number % 3]
        if wide {
            return UIGraphicsImageRenderer(size: CGSize(width: 1920, height: 620)).image { drawing in
                sky.setFill(); drawing.fill(CGRect(x: 0, y: 0, width: 1920, height: 620))
                UIColor.white.withAlphaComponent(0.85).setFill(); drawing.cgContext.fillEllipse(in: CGRect(x: 1240, y: 70, width: 150, height: 150))
                land.setFill()
                for (x, y, size) in [(-300, 330, 1100), (500, 260, 900), (1150, 380, 1200)] { drawing.cgContext.fillEllipse(in: CGRect(x: x, y: y, width: size, height: size)) }
            }
        }
        return UIGraphicsImageRenderer(size: CGSize(width: 600, height: 900)).image { drawing in
            sky.setFill(); drawing.fill(CGRect(x: 0, y: 0, width: 600, height: 900))
            UIColor.white.withAlphaComponent(0.85).setFill(); drawing.cgContext.fillEllipse(in: CGRect(x: 330, y: 150, width: 150, height: 150))
            land.setFill(); drawing.cgContext.fillEllipse(in: CGRect(x: -250, y: 480, width: 800, height: 900)); drawing.cgContext.fillEllipse(in: CGRect(x: 150, y: 610, width: 900, height: 900))
        }
    }
}
