// Plays from a real Sunshine without a screen, to test everything that isn't Apple's own.
//   duo-probe pair HOST PIN       duo-probe play HOST [knob=value ...] [seconds=8] [save=FILE] [game=Desktop] [yes=close] [stale=yes: a game that began a moment ago]
//   duo-probe find HOST PORT      looks who is there, as the app does. If it's the PC it knows, its new address is kept
import CEngine
import DuoCore
import Foundation

setvbuf(stdout, nil, _IOLBF, 0)
let words = CommandLine.arguments
let home = URL(fileURLWithPath: ProcessInfo.processInfo.environment["DUO_PROBE"] ?? "/tmp/duo-probe")
try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
func load<T: Decodable>(_ name: String, _: T.Type) -> T? { (try? Data(contentsOf: home.appendingPathComponent(name))).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
func save(_ name: String, _ value: some Encodable) { try! JSONEncoder().encode(value).write(to: home.appendingPathComponent(name)) }
func fail(_ error: Error) -> Never { print("failed:", (error as? PCError)?.message ?? (error as? StreamEnd)?.message ?? "\(error)"); exit(1) }

let identity = load("identity.json", Identity.self) ?? { let i = Identity.make()!; save("identity.json", i); return i }()
if ProcessInfo.processInfo.environment["DUO_VERBOSE"] != nil { duo_set_log { print("engine:", String(cString: $0!), terminator: "") } } else { duo_set_log { _ in } }

final class Screenless: PictureSink, SoundSink, ControllerSink, @unchecked Sendable {
    var file: FileHandle?, loudest: Float = 0, channels = 0, stream: GameStream?, record = false, keys = 0
    var recording = Data()
    func start(codec: Codec, tenBit: Bool, fullColour: Bool, size: Size, fps: Int) -> Bool {
        print("agreed: \(codec.name) \(tenBit ? "10-bit" : "8-bit") \(fullColour ? "4:4:4" : "4:2:0") \(size.text) \(fps) fps"); return true
    }
    func take(_ frame: EncodedFrame) -> Bool {
        if frame.isKey { keys += 1 }
        stream?.figures.shown(at: GameStream.now, decode: 0, wait: 0)
        if let file {
            for set in frame.parameterSets { try! file.write(contentsOf: Data([0, 0, 0, 1] + set)) }
            var data = Data(bytes: frame.data, count: frame.length)
            if stream?.plan.codec == .hevc || stream?.plan.codec == .h264 {
                var at = 0
                while at + 4 <= data.count {
                    let size = data[at..<at + 4].reduce(0) { $0 << 8 | Int($1) }
                    data.replaceSubrange(at..<at + 4, with: [0, 0, 0, 1]); at += 4 + size
                }
            }
            if stream?.plan.codec == .pyrowave { try! file.truncate(atOffset: 0) }   // only the newest frame, as each stands alone
            try! file.write(contentsOf: data)
        }
        return true
    }
    func start(rate: Int, channels: Int) -> Bool { self.channels = channels; return true }
    func take(_ samples: UnsafePointer<Float>, frames: Int) { for i in 0..<frames * channels { loudest = max(loudest, abs(samples[i])) } }
    func stop() {}
    func rumble(_ player: Int, low: Double, high: Double) { print("rumble \(player) \(low) \(high)") }
    func rumbleTriggers(_ player: Int, left: Double, right: Double) {}
    func motion(_ player: Int, gyro: Bool, hertz: Int) {}
    func light(_ player: Int, red: Double, green: Double, blue: Double) {}
    func triggers(_ player: Int, left: (UInt8, [UInt8])?, right: (UInt8, [UInt8])?) {}
}

guard words.count >= 3 else { print("duo-probe pair|play HOST …"); exit(2) }
do {
    switch words[1] {
    case "pair":
        let client = PCClient(try PCClient(PC(id: "", name: "", address: words[2]), identity).find(), identity)
        let info = try client.info()
        print("found \(info.name), version \(info.version)")
        save("pc.json", try client.pair(pin: words[3], info: info, deviceName: "Probe", stopper: Stopper()))
        print("paired")
    case "find":
        guard let pc = load("pc.json", PC.self) else { print("pair first"); exit(1) }
        var known = KnownPCs([pc])
        let found = try PCClient(PC(id: "", name: "", address: words[2], port: UInt16(words[3])!), identity).find()
        _ = known.found(found, since: known.mark)
        save("pc.json", known.pcs[0])
        print(found.id == pc.id ? "the PC it knows" : "another PC", "at port \(found.port); kept: port \(known.pcs[0].port); PCs now: \(known.pcs.count), paired: \(known.pcs.map(\.paired))")
    case "play":
        guard var pc = load("pc.json", PC.self) else { print("pair first"); exit(1) }
        pc.address = words[2]
        var client = PCClient(pc, identity)
        var info = try client.info()
        client.securePort = info.securePort
        var options: [String: String] = [:], changes: [Knob: Setting] = [.hdr: .flag(false), .megabits: .number(20), .fullColour: .flag(false), .tenBit: .flag(false), .speakers: .choice("stereo")]
        for word in words.dropFirst(3) {
            let pair = word.split(separator: "=", maxSplits: 1).map(String.init)
            if let knob = Knob(rawValue: pair[0]) { changes[knob] = pair[1] == "true" ? .flag(true) : pair[1] == "false" ? .flag(false) : Double(pair[1]).map { .number($0) } ?? .choice(pair[1]) }
            else { options[pair[0]] = pair[1] }
        }
        if changes[.speakers] == .number(5.1) { changes[.speakers] = .choice("5.1") }
        if changes[.speakers] == .number(7.1) { changes[.speakers] = .choice("7.1") }
        var ability = Ability()
        ability.av1 = true; ability.hevcFullColour = true; ability.av1FullColour = true; ability.pyrowave = true; ability.hdr = true
        if let size = options["screen"]?.split(separator: "x").compactMap({ Int($0) }), size.count == 2 { ability.pixels = Size(size[0], size[1]) } else { ability.pixels = Size(1280, 720) }
        let plan = Plan(Setup.standard(for: .inner).laying(changes), ability: ability, pc: info)
        for (knob, note) in plan.notes.sorted(by: { $0.key.rawValue < $1.key.rawValue }) { print("note: \(knob.rawValue): \(note)") }
        let games = try client.games()
        print("games: \(games.map(\.name)), codecs \(String(info.codecs, radix: 16)), DuoShine \(info.duoShine.map(String.init) ?? "no")")
        guard let game = games.first(where: { $0.name == options["game"] ?? "Desktop" }) else { print("no such game"); exit(1) }
        let sink = Screenless()
        if let path = options["save"] { FileManager.default.createFile(atPath: path, contents: nil); sink.file = FileHandle(forWritingAtPath: path) }
        let stream = GameStream(plan: plan, picture: sink, sound: sink, controller: sink) { event in
            switch event { case .step: break; case .ended(let end): print("ended:", end.message); exit(3); default: print("event:", event) }
        }
        sink.stream = stream
        let began = Date()
        if options["stale"] == "yes" { info.runningGame = nil }
        do { try stream.start(client, info: info, game: game) }
        catch PCError.otherGame(let other) {
            let question = RunningGame(other, games: games, pc: info).question(on: info.name, next: true)
            print("ASKED: \(question.title) \(question.words) [\(question.yes)]")
            guard options["yes"] == "close" else { print("no answer, so nothing is closed"); exit(4) }
            print("yes")
            try stream.start(client, info: try client.info(), game: game, closing: other)
        }
        print(String(format: "playing after %.2f s", Date().timeIntervalSince(began)))
        Thread.sleep(forTimeInterval: Double(options["seconds"] ?? "6")!)
        // touch=yes: a mouse that moves and clicks, and a controller that presses A, to see whether they reach the game
        if options["touch"] == "yes" {
            var pad = Pad(), traits = PadTraits(); traits.family = .playStation; traits.buttons = [.a, .b]
            GameInput.arrived(0, all: 1, traits)
            Thread.sleep(forTimeInterval: 1)
            for i in 0..<40 {
                GameInput.moveMouse(i < 20 ? -40 : 15, i < 20 ? -40 : 10)
                pad.buttons = i % 10 < 5 ? .a : []; GameInput.send(pad, player: 0, all: 1)
                usleep(30_000)
            }
            GameInput.click(true); usleep(50_000); GameInput.click(false); usleep(500_000)
        }
        // folds=100: from one size to the other and back, as a Duo does, each time waiting for the new picture
        if let folds = options["folds"].flatMap({ Int($0) }) {
            var late = 0
            for i in 0..<folds {
                changes[.sharpness] = .number(i % 2 == 0 ? 75 : 100)
                let keys = sink.keys, begun = Date()
                _ = try client.change(to: Plan(Setup.standard(for: .inner).laying(changes), ability: ability, pc: info))
                while sink.keys == keys, Date().timeIntervalSince(begun) < 8 { usleep(2000) }
                if sink.keys == keys { late += 1; print("fold \(i): no new picture") ; if late > 2 { break } }
                usleep(UInt32(100_000 + (i * 7919) % 300_000))
            }
            print("\(folds) folds, \(late) without a new picture")
        }
        // change=sharpness:50+speed:30   with DuoShine, while it plays
        if let wish = options["change"] {
            for part in wish.split(separator: "+") { let kv = part.split(separator: ":"); changes[Knob(rawValue: String(kv[0]))!] = .number(Double(kv[1])!) }
            let next = Plan(Setup.standard(for: .inner).laying(changes), ability: ability, pc: info)
            print("can change without starting over:", plan.canBecome(next))
            let before = stream.figures.read(now: GameStream.now, roundTrip: nil), begun = Date(), keys = sink.keys
            print(String(format: "before: %dx%d %.1f fps %.1f Mbps", before.picture?.width ?? 0, before.picture?.height ?? 0, before.arrivingFPS, before.megabits))
            let status = try client.change(to: next)
            while sink.keys == keys, Date().timeIntervalSince(begun) < 5 { usleep(1000) }
            print(String(format: "new picture after %.0f ms", Date().timeIntervalSince(begun) * 1000), status)
            Thread.sleep(forTimeInterval: 3)
            print("DuoShine says:", try client.shine().stream as Any)
        }
        let r = stream.figures.read(now: GameStream.now, roundTrip: stream.roundTrip, repaired: stream.repaired)
        print(String(format: "arriving %.1f fps, %.1f Mbps, PC %.1f ms, network %.1f ms, gather %.1f ms", r.arrivingFPS, r.megabits, r.pc ?? -1, r.network ?? -1, r.gather))
        print("picture:", r.picture.map { "\($0.width)x\($0.height) \($0.bits)-bit \($0.fullColour ? "4:4:4" : "4:2:0")" } ?? "unknown", "keys", sink.keys, "lost frames", r.lostFrames, "repaired", r.repaired, "of", r.pieces)
        print("sound: \(r.channels) channels, loudest \(sink.loudest)")
        stream.stop()
        if options["quit"] == "yes" { try client.close(game.id) }
        print("stopped")
    default: print("unknown command"); exit(2)
    }
} catch { fail(error) }
