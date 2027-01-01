// Plays from a real Sunshine without a screen, to test everything that isn't Apple's own.
//   duo-probe pair HOST PIN       duo-probe play HOST [knob=value ...] [seconds=8] [save=FILE] [game=Desktop] [yes=close] [stale=yes: a game that began a moment ago] [wireless=0|1]
//   duo-probe find HOST PORT      looks who is there, as the app does. If it's the PC it knows, its new address is kept
//   duo-probe trial HOST [wireless=0|1] [fps=120] [protection=20] [stop=SECONDS]     the network test, with every step and the result
//   duo-probe clip HOST [codec=hevc] [size=1280x720] [fps=60] [megabits=50] [frames=32] [bits=8|10] [full=1] [hdr=1] [save=FILE]
//                                 a clip as the decoder test gets it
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
// DUO_VERBOSE: the engine's words as they come. DUO_REPORT: at the end, everything as a report would have it.
if ProcessInfo.processInfo.environment["DUO_REPORT"] != nil { GameStream.startLogging() }
else if ProcessInfo.processInfo.environment["DUO_VERBOSE"] != nil { duo_set_log { print("engine:", String(cString: $0!), terminator: "") } } else { duo_set_log { _ in } }

final class Screenless: PictureSink, SoundSink, ControllerSink, @unchecked Sendable {
    var file: FileHandle?, loudest: Float = 0, channels = 0, stream: GameStream?, record = false, keys = 0, heard = 0
    var recording = Data(), codec: Codec?, last: UInt64 = 0, longest: UInt64 = 0
    func start(codec: Codec, tenBit: Bool, fullColour: Bool, size: Size, fps: Int) -> Bool {
        self.codec = codec; keys = 0
        print("agreed: \(codec.name) \(tenBit ? "10-bit" : "8-bit") \(fullColour ? "4:4:4" : "4:2:0") \(size.text) \(fps) fps"); return true
    }
    func take(_ frame: EncodedFrame) -> Bool {
        if frame.isKey { keys += 1 }
        let now = GameStream.now
        longest = max(longest, now - max(last, 1)); last = now
        stream?.figures.decoded(arrived: frame.lastPacket, ready: GameStream.now)
        stream?.figures.shown(at: GameStream.now, decode: 0, wait: 0)
        if let file {
            let codec = stream?.plan.codec
            if codec == .pyrowave { try! file.truncate(atOffset: 0) }   // only the newest frame, as each stands alone
            try! file.write(contentsOf: written(frame, codec))
        }
        return true
    }
    func start(rate: Int, channels: Int) -> Bool { self.channels = channels; return true }
    func take(_ samples: UnsafePointer<Float>, frames: Int) { heard += frames; for i in 0..<frames * channels { loudest = max(loudest, abs(samples[i])) } }
    func stop() {}
    func rumble(_ player: Int, low: Double, high: Double) { print("rumble \(player) \(low) \(high)") }
    func rumbleTriggers(_ player: Int, left: Double, right: Double) {}
    func motion(_ player: Int, gyro: Bool, hertz: Int) {}
    func light(_ player: Int, red: Double, green: Double, blue: Double) {}
    func triggers(_ player: Int, left: (UInt8, [UInt8])?, right: (UInt8, [UInt8])?) {}
}

/// Takes the parameter sets and the frame as the decoder gets them back to what a file holds, with start codes.
func written(_ frame: EncodedFrame, _ codec: Codec?) -> Data {
    var data = Data(), rest = Data(bytes: frame.data, count: frame.length)
    for set in frame.parameterSets { data += Data([0, 0, 0, 1] + set) }
    if codec == .hevc || codec == .h264 {
        var at = 0
        while at + 4 <= rest.count {
            let size = rest[at..<at + 4].reduce(0) { $0 << 8 | Int($1) }
            rest.replaceSubrange(at..<at + 4, with: [0, 0, 0, 1]); at += 4 + size
        }
    }
    return data + rest
}

/// The PC that is paired, at this address, asked how it is.
func paired(_ address: String) throws -> (PCClient, PCInfo) {
    guard var pc = load("pc.json", PC.self) else { print("pair first"); exit(1) }
    pc.address = address
    var client = PCClient(pc, identity)
    let info = try client.info()
    client.securePort = info.securePort
    return (client, info)
}

func options(from: Int) -> [String: String] {
    Dictionary(words.dropFirst(from).compactMap { word in
        let pair = word.split(separator: "=", maxSplits: 1).map(String.init)
        return pair.count == 2 ? (pair[0], pair[1]) : nil
    }) { $1 }
}

guard words.count >= 3 else { print("duo-probe pair|find|play|trial|clip HOST …"); exit(2) }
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
        let way: Way = options["wireless"] == "0" ? .cable : .wireless
        var ability = Ability()
        ability.av1 = true; ability.hevcFullColour = true; ability.av1FullColour = true; ability.pyrowave = true; ability.hdr = true
        if let size = options["screen"]?.split(separator: "x").compactMap({ Int($0) }), size.count == 2 { ability.pixels = Size(size[0], size[1]) } else { ability.pixels = Size(1280, 720) }
        if options["trust"] == "no" { info.codecs = 0x7fff_ffff }      // as if the PC could make everything, to see what it does when it can't
        // sharpness=75: a part of the screen's height, as scripts have it that were written before there was a resolution
        func sharpness(_ part: Double) { changes[.resolution] = .choice("own"); changes[.ownHeight] = .number((Double(min(ability.pixels.width, ability.pixels.height)) * part / 100).rounded()) }
        if let part = options["sharpness"].flatMap(Double.init) { sharpness(part) }
        func planFor(_ way: Way) -> Plan { Plan(Setup.standard(for: .inner).laying(changes), ability: ability, pc: info, way: way) }
        let plan = planFor(way)
        for (knob, note) in plan.notes.sorted(by: { $0.key.rawValue < $1.key.rawValue }) { print("note: \(knob.rawValue): \(note)") }
        let games = try client.games()
        // pictures=yes: only what the PC has to show for each game
        if options["pictures"] == "yes" {
            for game in games { print("\(game.name): cover \((try? client.picture(of: game))?.count ?? -1) bytes, behind it \((try client.background(of: game))?.count ?? 0)") }
            exit(0)
        }
        print("games: \(games.map(\.name)), codecs \(String(info.codecs, radix: 16)), DuoShine \(info.duoShine.map(String.init) ?? "no"), a screen of its own: \(info.ownScreen?.rawValue ?? "no")")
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
        // turns=hevc,pyrowave,av1 rounds=10: another codec each time while the stream runs on, as DuoShine can do it
        if let list = options["turns"]?.split(separator: ",").map(String.init), let rounds = Int(options["rounds"] ?? "10") {
            var failed = 0, times: [Double] = [], now = plan
            guard try client.shine().changesCodec else { print("this DuoShine can't change the codec"); exit(6) }
            for i in 0..<rounds {
                let words = list[i % list.count].split(separator: "+").map(String.init)     // pyrowave+444+10+hdr
                changes[.codec] = .choice(words[0]); changes[.fullColour] = .flag(words.contains("444")); changes[.tenBit] = .flag(words.contains("10") || words.contains("hdr")); changes[.hdr] = .flag(words.contains("hdr"))
                let next = planFor(way), begun = Date(), different = next.codec != now.codec
                for (knob, note) in next.notes where [.codec, .fullColour, .tenBit, .hdr].contains(knob) { print("note: \(knob.rawValue): \(note)") }
                guard now.canBecome(next, codec: true) else { print("can't become"); exit(6) }
                stream.expect(next)
                let status = try client.change(to: next), keys = sink.keys
                // pace=0.6: the next one comes after so long, picture or not, as when somebody scrolls through them. Only the last has to arrive.
                if let pace = Double(options["pace"] ?? ""), i < rounds - 1 { usleep(UInt32(pace * 1_000_000)); now = next; continue }
                while different ? sink.codec != next.codec || sink.keys == 0 : sink.keys == keys, Date().timeIntervalSince(begun) < 6 { usleep(1000) }
                let took = Date().timeIntervalSince(begun), fine = took < 6
                if fine { times.append(took); now = next } else { failed += 1; print("turn \(i) to \(words): NO PICTURE in it. Refused: \((try? client.shine())?.refused ?? status.refused ?? [:])") }
                if Double(options["rest"] ?? "0.4")! > 0 { usleep(UInt32(Double(options["rest"] ?? "0.4")! * 1_000_000)) }
            }
            let seen = stream.figures.read(now: GameStream.now, roundTrip: nil)
            print(String(format: "%d turns, %d failed, the new codec came after %.2f s, at worst %.2f s; %d frames lost in all", rounds, failed, times.reduce(0, +) / Double(max(times.count, 1)), times.max() ?? 0, seen.lostFrames))
            if let session = stream.session { try? client.leave(session) }
            stream.stop(); exit(failed == 0 ? 0 : 5)
        }
        // roam=20: for so many seconds it goes along whenever another way leads to the PC. With wifi=hevc:200 and cable=pyrowave:800 it takes
        // these on each, by the interface's name: eth0 is the cable. gaps=yes: what was the longest without a picture.
        if let seconds = Double(options["roam"] ?? "") {
            guard try client.shine().followsDevice || options["blind"] == "yes" else { print("this DuoShine doesn't follow"); exit(6) }
            func planned(on interface: String) -> Plan {
                if let wish = options[interface == "eth0" ? "cable" : "wifi"]?.split(separator: ":").map(String.init) { changes[.codec] = .choice(wish[0]); changes[.megabits] = .number(Double(wish[1])!) }
                return planFor(interface == "eth0" ? .cable : .wireless)
            }
            let until = Date().addingTimeInterval(seconds)
            var now = plan, moves = 0
            sink.last = GameStream.now; sink.longest = 0
            while Date() < until {
                usleep(20_000)
                guard let route = stream.newWay else { continue }
                let begun = Date(), lost = stream.figures.read(now: GameStream.now, roundTrip: nil).lostFrames, next = planned(on: route.interface)
                var first = route.interface == "eth0" ? now : next      // with less to carry, the less first
                first.wireless = next.wireless
                let status: ShineStatus
                do throws(MoveProblem) { status = try stream.goOver(with: client, plan: first) } catch {
                    print(String(format: "not moved to %@ after %.3f s: \(error)", route.address, Date().timeIntervalSince(begun)))
                    if case .broken = error { stream.turnToNewWay(); stream.stop(); if ProcessInfo.processInfo.environment["DUO_REPORT"] != nil { print(Log.shared.report(facts: [])) }; exit(7) }
                    usleep(1_000_000); continue
                }
                let done = Date().timeIntervalSince(begun)
                if first != next { stream.expect(next); _ = try client.change(to: next, session: stream.session) }
                while sink.codec != next.codec, Date().timeIntervalSince(begun) < 6 { usleep(1000) }
                let turned = Date().timeIntervalSince(begun)
                now = next; moves += 1
                sink.heard = 0; sink.loudest = 0
                usleep(1_000_000)
                let after = stream.figures.read(now: GameStream.now, roundTrip: nil)
                print(String(format: "moved to %@ on %@: %@arriving there after %.3f s, %@ after %.3f s; %d frames lost, longest without a picture %.0f ms, control %.1f ms, %d ms of sound in the next second, as loud as %.2f, refused %@",
                             route.address, route.interface, route.isOnly ? "the old way was gone, " : "", done, sink.codec?.name ?? "", turned,
                             after.lostFrames - lost, Double(sink.longest) / 1000, stream.roundTrip ?? -1, sink.heard / 48, sink.loudest, "\(status.refused ?? [:])"))
                sink.longest = 0
            }
            let seen = stream.figures.read(now: GameStream.now, roundTrip: nil)
            print("\(moves) moves, \(sink.keys) key frames, \(seen.arrivedFrames) frames, \(seen.lostFrames) lost in all, loudest \(sink.loudest)")
            if ProcessInfo.processInfo.environment["DUO_REPORT"] != nil { print(Log.shared.report(facts: [])) }
            stream.stop(); exit(0)
        }
        // codecs=hevc,pyrowave,av1 rounds=10: another codec each time, which begins the stream anew, as the app does it. How long until the next picture?
        if let list = options["codecs"]?.split(separator: ",").map(String.init), let rounds = Int(options["rounds"] ?? "10") {
            var old = stream, slowest = 0.0, failed = 0
            for i in 0..<rounds {
                changes[.codec] = .choice(list[i % list.count])
                let begun = Date(), screenless = Screenless()
                // hasty=2.5: half of them are given up at some moment within so many seconds, as when somebody turns through the codecs
                let hasty = Double(options["hasty"] ?? "0")! * Double((i * 7919) % 100) / 100, gone = i % 2 == 0 && hasty > 0
                func since() -> String { String(format: "%.2f", Date().timeIntervalSince(begun)) }
                old.cancel(); old.stop()
                var line = "round \(i): \(list[i % list.count]), let go after \(since())"
                let fresh = GameStream(plan: planFor(way), picture: screenless, sound: screenless, controller: screenless) { event in
                    if case .ended(let end) = event { print("ended:", end.message) }
                }
                screenless.stream = fresh; old = fresh
                do {
                    if gone { DispatchQueue.global().asyncAfter(deadline: .now() + hasty) { fresh.cancel() } }
                    client.stopper = fresh.stopper
                    info = try client.info(); client.securePort = info.securePort; line += ", answered \(since())"
                    try fresh.start(client, info: info, game: game); line += ", playing \(since())"
                    while screenless.keys == 0, !gone, Date().timeIntervalSince(begun) < 20 { usleep(2000) }
                    line += screenless.keys == 0 ? ", NO PICTURE" : ", picture \(since())"
                    if screenless.keys == 0, !gone { failed += 1 }
                } catch { failed += gone ? 0 : 1; line += ", FAILED \(since()): \((error as? PCError)?.message ?? (error as? StreamEnd)?.message ?? "\(error)")" }
                print(line); slowest = max(slowest, Date().timeIntervalSince(begun))
                if !gone { usleep(UInt32(300_000 + (i * 7919) % 700_000)) }
            }
            client.stopper = nil
            print(String(format: "%d codec changes, %d failed, the slowest took %.1f s", rounds, failed, slowest))
            old.cancel(); old.stop(); exit(failed == 0 ? 0 : 5)
        }
        // folds=100: from one size to the other and back, as a Duo does, each time waiting for the new picture
        if let folds = options["folds"].flatMap({ Int($0) }) {
            var late = 0
            for i in 0..<folds {
                sharpness(i % 2 == 0 ? 75 : 100)
                let keys = sink.keys, begun = Date()
                _ = try client.change(to: planFor(way))
                while sink.keys == keys, Date().timeIntervalSince(begun) < 8 { usleep(2000) }
                if sink.keys == keys { late += 1; print("fold \(i): no new picture") ; if late > 2 { break } }
                usleep(UInt32(100_000 + (i * 7919) % 300_000))
            }
            print("\(folds) folds, \(late) without a new picture")
        }
        // change=sharpness:50+speed:30, or ownScreen:tv+peak:800   with DuoShine, while it plays
        if let wish = options["change"] {
            for part in wish.split(separator: "+") {
                let kv = part.split(separator: ":")
                if kv[0] == "sharpness" { sharpness(Double(kv[1])!); continue }
                changes[Knob(rawValue: String(kv[0]))!] = Double(kv[1]).map { .number($0) } ?? .choice(String(kv[1]))
            }
            let next = planFor(way)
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
        print("brightest: \(stream.brightest?.peak ?? -1) nits, asked for \(plan.peak ?? -1)")
        print("sound: \(r.channels) channels, loudest \(sink.loudest)")
        // leave=no: as when DuoLight only starts over, or can't say it
        if options["leave"] != "no", let session = stream.session { try? client.leave(session) }
        stream.stop()
        if options["quit"] == "yes" { try client.close(game.id) }
        print("stopped")
    case "trial":
        let (client, info) = try paired(words[2]), options = options(from: 3)
        let way: Way = options["wireless"] == "0" ? .cable : .wireless
        var told = 0
        // stop=5: given up after so long, as when somebody leaves the page
        let stopper = Stopper()
        if let after = options["stop"].flatMap(Double.init) {
            DispatchQueue.global().asyncAfter(deadline: .now() + after) { print("stopping at \(after) s"); stopper.stop() }
        }
        let began = Date()
        defer { print(String(format: "over after %.2f s", Date().timeIntervalSince(began))) }
        let result = try NetworkTest.run(client, info: info, way: way, fps: Int(options["fps"] ?? "") ?? 120, protection: Int(options["protection"] ?? "") ?? 20, stopper: stopper) { progress in
            for step in progress.steps.dropFirst(told) { print(step.line, step.good ? "- good" : "- bad") }
            told = progress.steps.count
        }
        print("links here: \(Links.words); the PC's \(result.pcLink.map { "\($0) Mbps" } ?? "unknown"), tried up to \(result.top)")
        print("held \(result.held) Mbps, advice \(result.advice) Mbps, limit \(result.limit.rawValue), ping \(result.ping.map { String(format: "%.1f ms", $0) } ?? "-")")
        print(result.words)
        if ProcessInfo.processInfo.environment["DUO_REPORT"] != nil { print(Log.shared.report(facts: [])) }
    case "clip":
        let (client, _) = try paired(words[2]), options = options(from: 3)
        guard let codec = Codec(rawValue: options["codec"] ?? "hevc") else { print("no such codec"); exit(2) }
        let numbers = (options["size"] ?? "1280x720").split(separator: "x").compactMap { Int($0) }
        guard numbers.count == 2 else { print("size=WxH"); exit(2) }
        let megabits = Int(options["megabits"] ?? "") ?? 50
        let wish = ClipWish(codec: codec, size: Size(numbers[0], numbers[1]), fps: Int(options["fps"] ?? "") ?? 60,
                            kilobits: ClipWish.picture(megabits: megabits, protection: 20, channels: 2), bits: Int(options["bits"] ?? "") ?? 8,
                            fullColour: options["full"] == "1", hdr: options["hdr"] == "1", frames: Int(options["frames"] ?? "") ?? 32)
        let began = Date()
        let frames = try client.clip(wish)
        print(String(format: "%d frames of %d asked at %d kilobits, after %.2f s", frames.count, wish.frames, wish.kilobits, Date().timeIntervalSince(began)))
        for frame in frames {
            print("frame \(frame.number)\(frame.isKey ? " key" : ""): \(frame.length) bytes, \(frame.wireBytes) as sent, parameter sets \(frame.parameterSets.map(\.count))")
        }
        let total = frames.reduce(0) { $0 + $1.wireBytes }
        print(String(format: "together %d bytes, %.1f Mbps at %d fps", total, Double(total) * 8 * Double(wish.fps) / Double(frames.count) / 1e6, wish.fps))
        if codec == .pyrowave, let facts = PictureFacts(pyrowave: UnsafeRawBufferPointer(start: frames[0].data, count: frames[0].length), like: nil) {
            print("the first frame says \(facts.width)x\(facts.height)")
        }
        if let path = options["save"] {
            let saved = codec == .pyrowave ? written(frames[frames.count - 1], codec) : frames.reduce(Data()) { $0 + written($1, codec) }
            try saved.write(to: URL(fileURLWithPath: path))
        }
    default: print("unknown command"); exit(2)
    }
} catch { fail(error) }
