import DuoCore
import GameController
import SwiftUI

/// Where the app opens: the last game, one press away, and the others beside it.
struct HomeView: View {
    @Environment(Model.self) private var model
    @Environment(Player.self) private var player
    @State private var chosenPC: String?
    @State private var chosen = 0
    @State private var sheet: Sheet?
    @State private var asking: RunningGame?      // to be closed if the player says yes
    @State private var corner: Corner?           // where a controller is among the buttons at the top
    @AppStorage("shade") private var shade = Shade.sunset
    @Environment(\.colorScheme) private var scheme

    enum Sheet: Identifiable { case add, about, colours, settings; var id: Self { self } }
    private enum Corner: CaseIterable { case sample, settings, colours, about }

    private var pc: PC? { model.pcs.first { $0.id == chosenPC } ?? model.pcs.max { ($0.lastPlayed ?? .distantPast) < ($1.lastPlayed ?? .distantPast) } }

    /// The running game first, then the last one played, then the PC's own order.
    private var games: [Game] {
        guard let pc else { return [] }
        let running = model.info(pc)?.runningGame, last = model.lastGame[pc.id]
        return (model.games[pc.id] ?? []).enumerated().sorted { a, b in
            func rank(_ g: (offset: Int, element: Game)) -> Int { g.element.id == running ? -2 : g.element.id == last ? -1 : g.offset }
            return rank(a) < rank(b)
        }.map(\.element)
    }

    var body: some View {
        GeometryReader { space in
            let wide = space.size.width > space.size.height * 1.15
            ZStack {
                backdrop(wide)
                VStack(alignment: .leading, spacing: 0) {
                    top(narrow: space.size.width < 480)
                    Spacer(minLength: 8)
                    middle(wide, narrow: space.size.width < 480).padding(.bottom, wide ? 26 : 40)
                    if let pc, pc.paired, !games.isEmpty { shelf(pc, height: Self.shelf(space.size.height, wide)) }
                }
                .padding(.vertical, 18)
                // Nothing to read or press lies across the fold.
                .padding(.bottom, 4)
            }
        }
        .onAppear { model.pads.home = press }
        .onChange(of: pc?.id) { asking = nil }
        .task(id: front) {
            // Whoever runs along the shelf doesn't stop at every game.
            try? await Task.sleep(for: .milliseconds(150))
            guard let pc else { return }
            for i in [chosen, chosen + 1, chosen - 1, chosen + 2, chosen - 2] where games.indices.contains(i) && !Task.isCancelled { await model.fetchBackground(games[i], on: pc) }
        }
        .sheet(item: $sheet) { which in
            switch which {
            case .add: AddView()
            case .about: AboutView(pc: pc)
            case .colours: ColourView()
            case .settings: SettingsView(game: games.indices.contains(chosen) ? games[chosen] : nil, pc: pc)
            }
        }
        .onAppear { if ["checks", "about", "version", "licences"].contains(Staging.name) { sheet = .about }; if Staging.name == "colours" { sheet = .colours }; if Staging.words.first == "settings" || Staging.name == "settingspad" || Staging.words.first == "test" { sheet = .settings }; if Staging.name == "recolour" { sheet = .colours; Task { try? await Task.sleep(for: .seconds(5)); shade = .mint } }; if Staging.name == "wear" { sheet = .colours; Task { try? await Task.sleep(for: .seconds(4)); sheet = nil } } }
    }

    // MARK: Parts

    /// The game in front, and whether its PC is there to be asked for the picture behind it.
    private var front: String { pc.map { pc in games.indices.contains(chosen) ? "\(model.key(pc, games[chosen])) \(model.info(pc)?.duoShine != nil)" : "" } ?? "" }

    static func shelf(_ height: CGFloat, _ wide: Bool) -> CGFloat { min(height * (wide ? 0.34 : 0.27), 260) }

    private func backdrop(_ wide: Bool) -> some View {
        ZStack {
            Glow()
            if let behind { Behind(image: behind.image, sharp: behind.sharp, wide: wide).id(behind.key).transition(.opacity) }
        }
        .ignoresSafeArea()
        .animation(.smooth(duration: 0.5), value: behind?.key)
    }
    /// The chosen game's wide picture. Without one, its cover gives the page its colours.
    private var behind: (key: String, image: UIImage, sharp: Bool)? {
        guard let pc, games.indices.contains(chosen) else { return nil }
        let key = model.key(pc, games[chosen])
        if let image = model.backgrounds[key] { return ("wide \(key)", image, true) }
        return Cover.useful(model.pictures[key]).map { ("cover \(key)", $0, false) }
    }

    private func top(narrow: Bool) -> some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: narrow ? 8 : 10) {
                if let pc {
                    Menu {
                        ForEach(model.pcs) { other in Button { chosenPC = other.id; chosen = 0 } label: { Label(other.name, systemImage: other.id == pc.id ? "checkmark" : "desktopcomputer") } }
                        Divider()
                        Button("Add a PC", systemImage: "plus") { sheet = .add }
                        Button("Forget \(pc.name)", systemImage: "trash", role: .destructive) { model.forget(pc) }
                    } label: {
                        HStack(spacing: 8) {
                            Circle().fill(dot(pc)).frame(width: 9, height: 9)
                            Text(pc.name).fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.8)
                            if !narrow, model.info(pc)?.duoShine != nil { Text("DuoShine").font(.caption.weight(.medium)).foregroundStyle(.secondary) }
                            Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, narrow ? 14 : 16).frame(height: 44)
                    }
                    .glassEffect(.regular.interactive())
                }
                Spacer(minLength: 0)
                Button { player.playSample() } label: { 
                    Group { if narrow { Image(systemName: "slider.horizontal.3").frame(width: 44) } else { Label("Try the picture", systemImage: "slider.horizontal.3").lineLimit(1).padding(.horizontal, 16) } }.frame(height: 44)
                }.glassEffect(glass(.sample)).accessibilityLabel("Try the picture")
                Button { sheet = .settings } label: { Image(systemName: "gearshape").frame(width: 44, height: 44) }.glassEffect(glass(.settings)).accessibilityLabel("Settings")
                Button { sheet = .colours } label: { Image(systemName: "paintpalette").frame(width: 44, height: 44) }.glassEffect(glass(.colours)).accessibilityLabel("Colour")
                Button { sheet = .about } label: { Image(systemName: "info").frame(width: 44, height: 44) }.glassEffect(glass(.about)).accessibilityLabel("About this device")
            }
        }
        .buttonStyle(.plain).foregroundStyle(shade.ink)
        .padding(.horizontal, 24)
    }

    private func glass(_ one: Corner) -> Glass { corner == one ? .regular.tint(shade.button.opacity(0.85)).interactive() : .regular.interactive() }

    private func dot(_ pc: PC) -> Color {
        switch model.answers[pc.id] { case .here: .green; case .silent: model.waking.contains(pc.id) ? .orange : .red; default: .gray }
    }

    @ViewBuilder private func middle(_ wide: Bool, narrow: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if let pc {
                if case .waiting(let other, let pin) = model.pairing, other.id == pc.id { PINView(pin: pin, pc: pc) { model.stopPairing() } }
                else if case .failed(let other, let why) = model.pairing, other.id == pc.id {
                    headline("Pairing didn’t work", why)
                    BigButton("Try again", "arrow.clockwise") { model.pair(pc) }
                } else if !pc.paired || model.info(pc)?.paired == false {
                    headline(pc.name, "Found on your network. Pair once, and it’s yours to play from here.")
                    BigButton("Pair", "link") { model.pair(pc) }
                } else if case .silent = model.answers[pc.id], model.waking.contains(pc.id) {
                    headline("Waking \(pc.name)…", "This can take up to a minute.")
                    ProgressView().tint(shade.ink)
                } else if case .silent = model.answers[pc.id], model.asleep.contains(pc.id) {
                    headline("\(pc.name) stayed asleep", "Waking needs a network cable at the PC, and Wake on LAN in its BIOS. On SteamOS it also needs DuoShine 1.3.1 or newer.")
                    BigButton("Try again", "power") { model.wakeUp(pc) }
                } else if case .silent(let why) = model.answers[pc.id] {
                    headline("\(pc.name) is quiet", why)
                    if pc.mac != nil { BigButton("Wake it", "power") { model.wakeUp(pc) } }
                } else if let game = asking {
                    let ask = game.question(on: pc.name, next: false)
                    headline(ask.title, ask.words)
                    HStack(spacing: 14) {
                        BigButton(ask.yes, "stop.fill") { close(game, on: pc) }
                        SmallButton(ask.no, .back) { asking = nil }
                    }
                } else if games.indices.contains(chosen) {
                    let game = games[chosen], open = model.running(pc), running = open?.id == game.id
                    VStack(alignment: .leading, spacing: 4) {
                        Text(running ? "Still running" : " ").font(.subheadline.weight(.medium)).opacity(0.75)
                        Text(game.name).font(.system(size: wide ? 58 : narrow ? 36 : 44, weight: .bold).width(.expanded)).lineLimit(2).minimumScaleFactor(0.5).contentTransition(.opacity)
                    }
                    HStack(spacing: 14) {
                        BigButton(running ? "Continue" : "Play", "play.fill") { model.play(game, on: pc) }
                        if running, let open { SmallButton(open.button, .second) { asking = open } }
                        if !narrow { Hint(.tune, "Settings") }
                    }
                } else { headline(pc.name, "Reading its games…"); ProgressView() }
            } else if model.networkRefused {
                headline("DuoLight can’t see your network", "Allow it in Settings, Apps, DuoLight, Local Network. It’s only used to reach your PC.")
                BigButton("Open Settings", "gear") { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }
            } else {
                headline("Looking for your PC", model.unusable ?? "Turn it on, with Sunshine or DuoShine running, on the same network as this device.")
                HStack(spacing: 14) { BigButton("Enter its address", "keyboard") { sheet = .add }; ProgressView().tint(shade.ink) }
            }
        }
        .foregroundStyle(shade.ink)
        .padding(.horizontal, 28)
        .frame(maxWidth: 720, alignment: .leading)
        .animation(.smooth(duration: 0.3), value: chosen)
    }

    private func headline(_ title: String, _ words: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 40, weight: .bold).width(.expanded)).minimumScaleFactor(0.5)
            Text(words).font(.title3).opacity(0.8).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func shelf(_ pc: PC, height: CGFloat) -> some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    ForEach(Array(games.enumerated()), id: \.element.id) { i, game in
                        Button { if chosen == i { model.play(game, on: pc) } else { chosen = i; asking = nil } } label: {
                            Cover(game: game, image: model.pictures[model.key(pc, game)], letters: true)
                                .frame(width: height * 0.72, height: height * 0.96)
                                .clipShape(.rect(cornerRadius: 22))
                                .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(i != chosen ? Color.white.opacity(0.2) : scheme == .dark ? Color.white.opacity(0.95) : shade.button, lineWidth: i == chosen ? 3 : 1))
                                .scaleEffect(i == chosen ? 1 : 0.92, anchor: .bottom)
                                .shadow(color: .black.opacity(scheme == .dark ? 0.4 : 0.18), radius: i == chosen ? 18 : 6, y: 8)
                        }
                        .buttonStyle(.plain).id(i).accessibilityLabel(game.name)
                    }
                }
                .padding(.horizontal, 28).padding(.vertical, 6)
            }
            .scrollClipDisabled()
            .onChange(of: chosen) { withAnimation(.smooth(duration: 0.3)) { scroll.scrollTo(chosen, anchor: .center) } }
        }
        .animation(.smooth(duration: 0.25), value: chosen)
    }

    // MARK: Controller

    private func close(_ game: RunningGame, on pc: PC) { asking = nil; model.close(game, on: pc) }

    private func press(_ press: Press) {
        if let sheet {
            if let page = model.pads.pages[sheet] { page(press) }
            else if sheet == .colours, press == .left || press == .right, let i = Shade.allCases.firstIndex(of: shade) {
                shade = Shade.allCases[(i + (press == .right ? 1 : Shade.allCases.count - 1)) % Shade.allCases.count]
            } else if press == .back || sheet == .colours && press == .accept { self.sheet = nil }
            return
        }
        if press == .tune { sheet = .settings; return }
        if let place = corner {
            let all = Corner.allCases, i = all.firstIndex(of: place)!
            switch press {
            case .left: corner = all[max(i - 1, 0)]
            case .right: corner = all[min(i + 1, all.count - 1)]
            case .down, .back: corner = nil
            case .accept: switch place { case .sample: player.playSample(); case .settings: sheet = .settings; case .colours: sheet = .colours; case .about: sheet = .about }
            default: break
            }
            return
        }
        if press == .up { corner = .settings; return }
        guard let pc else { if press == .accept { sheet = .add }; return }
        if case .waiting = model.pairing { if press == .back { model.stopPairing() }; return }
        if let game = asking {
            if press == .accept { close(game, on: pc) } else if press == .back { asking = nil }
            return
        }
        switch press {
        case .left: chosen = max(0, chosen - 1)
        case .right: chosen = min(max(games.count - 1, 0), chosen + 1)
        case .previous, .next:
            guard model.pcs.count > 1, let i = model.pcs.firstIndex(where: { $0.id == pc.id }) else { return }
            chosenPC = model.pcs[(i + (press == .next ? 1 : model.pcs.count - 1)) % model.pcs.count].id; chosen = 0
        case .first: player.playSample()
        case .second: if games.indices.contains(chosen), let open = model.running(pc), games[chosen].id == open.id { asking = open } else { sheet = .about }
        case .accept:
            if !pc.paired || model.info(pc)?.paired == false { model.pair(pc) }
            else if case .silent = model.answers[pc.id] { model.wakeUp(pc) }
            else if games.indices.contains(chosen) { model.play(games[chosen], on: pc) }
        default: break
        }
    }
}

/// The page behind the games, as in Gaming Mode: the chosen game's wide picture, which fades into its own colours where the words and the covers are.
private struct Behind: View {
    let image: UIImage, sharp: Bool, wide: Bool
    @Environment(\.shade) private var shade
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { space in
            let dark = scheme == .dark, page = dark ? Color.black : shade.glow(dark: false)[2]
            let width = space.size.width, height = space.size.height
            // Where the words begin, as a part of the height. Below them are the button and the shelf.
            let words: CGFloat = min(max(1 - (HomeView.shelf(height, wide) + 262) / height, 0.05), 0.9)
            let part: CGFloat = wide ? 0.8 : words + 0.1
            ZStack(alignment: .top) {
                filled.frame(width: width, height: height).clipped().blur(radius: 50, opaque: true).scaleEffect(1.3)
                    .overlay { fade(page, [(0, dark ? 0.3 : 0.5), (words, dark ? 0.5 : 0.72), (1, dark ? 0.8 : 0.9)]) }
                if sharp {
                    filled.frame(width: width, height: height * part).clipped()
                        .overlay { if wide { aside(page, dark: dark, width: width, words: words, over: part) } }
                        .overlay { fade(page, [(0, 0.45), (min(140 / height, 0.24), 0)], over: part) }     // for the buttons at the top
                        .mask { fade(.black, wide ? [(0.36, 1), (0.8, 0)] : [(max(words - 0.2, 0), 1), (words + 0.1, 0)], over: part) }
                }
            }
        }
    }
    /// On a wide screen the words lie on the picture, so it stays quiet around them: 940 points from the left, and from a little above them.
    private func aside(_ page: Color, dark: Bool, width: CGFloat, words: CGFloat, over part: CGFloat) -> some View {
        let first: Double = max(0, 1 - Double(words) / 0.3)
        let stops: [Gradient.Stop] = [.init(color: page.opacity(dark ? 0.8 : 0.85), location: 0), .init(color: page.opacity(dark ? 0.62 : 0.72), location: 0.49), .init(color: page.opacity(0), location: 1)]
        return LinearGradient(stops: stops, startPoint: .leading, endPoint: UnitPoint(x: 940 / width, y: 0.5))
            .mask { fade(.black, [(max(words - 0.3, 0), first), (words, 1)], over: part) }
    }
    private var filled: some View { Color.clear.overlay { Image(uiImage: image).resizable().scaledToFill() } }
    /// From top to bottom, at parts of the whole page's height. `over`: how much of it this covers.
    private func fade(_ colour: Color, _ stops: [(at: CGFloat, much: Double)], over part: CGFloat = 1) -> LinearGradient {
        LinearGradient(stops: stops.map { Gradient.Stop(color: colour.opacity($0.much), location: min($0.at / part, 1)) }, startPoint: .top, endPoint: .bottom)
    }
}

/// A game's picture, or one drawn from its name when the PC has none.
struct Cover: View {
    let game: Game, image: UIImage?, letters: Bool
    @Environment(\.shade) private var shade
    @Environment(\.colorScheme) private var scheme

    private var number: Int { Int(game.name.unicodeScalars.reduce(UInt32(2166136261)) { ($0 ^ $1.value) &* 16777619 } >> 8) }
    /// Covers stand upright. Anything else is a stand-in from the PC, and so is a very small one: Sunshine's is a grey box, 130 wide.
    static func useful(_ image: UIImage?) -> UIImage? { image.flatMap { $0.size.height > $0.size.width && $0.size.width >= 200 ? $0 : nil } }

    var body: some View {
        if let image = Self.useful(image) { Color.clear.overlay { Image(uiImage: image).resizable().scaledToFill() }.clipped() }
        else {
            GeometryReader { g in
                let (light, middle) = shade.cover(number), lean = Float(number / 8 % 100) / 100, night = scheme == .dark
                let dark = middle.mixed(.black, night ? 0.6 : 0.28), corner = middle.mixed(.black, night ? 0.85 : 0.42)
                MeshGradient(width: 3, height: 3, points: [[0, 0], [0.5, 0], [1, 0], [0, 0.45], [0.25 + lean * 0.5, 0.35 + lean * 0.15], [1, 0.5], [0, 1], [0.5, 1], [1, 1]],
                             colors: [middle, light, middle, dark, middle, dark, dark, dark, corner])
                if letters {
                    Text(game.name).font(.system(size: g.size.width * 0.14, weight: .heavy).width(.expanded)).foregroundStyle(.white)
                        .lineLimit(3).minimumScaleFactor(0.6).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).padding(g.size.width * 0.1)
                }
            }
        }
    }
}

struct PINView: View {
    let pin: String, pc: PC, stop: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Type this on \(pc.name)").font(.title2.weight(.semibold))
            HStack(spacing: 12) {
                ForEach(Array(pin.enumerated()), id: \.offset) { _, digit in
                    Text(String(digit)).font(.system(size: 54, weight: .bold).width(.expanded)).frame(width: 76, height: 92).glassEffect(.regular, in: .rect(cornerRadius: 20))
                }
            }
            Text(verbatim: "With DuoShine in Gaming Mode: Quick Access, then DuoShine. Otherwise open https://localhost:47990 on the PC and choose PIN.").font(.body).opacity(0.8).fixedSize(horizontal: false, vertical: true)
            SmallButton("Cancel", .back, action: stop)
        }
    }
}

struct AddView: View {
    @Environment(Model.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var problem: String?
    @State private var busy = false
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("192.168.1.20", text: $address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().onSubmit(add)
                } footer: { Text(problem ?? "The PC’s address on your network. In Gaming Mode, DuoShine shows it in Quick Access.") }
            }
            .navigationTitle("Add a PC")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { if busy { ProgressView() } else { Button("Add", action: add).disabled(address.isEmpty) } }
            }
        }
    }
    private func add() {
        busy = true
        Task { problem = await model.add(address: address.trimmingCharacters(in: .whitespaces)); busy = false; if problem == nil { dismiss() } }
    }
}

struct SmallButton: View {
    let title: String, press: Press, action: () -> Void
    @Environment(Model.self) private var model
    init(_ title: String, _ press: Press, action: @escaping () -> Void) { self.title = title; self.press = press; self.action = action }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if !model.pads.connected.isEmpty { Image(systemName: Hint.symbol(press, model.pads)) }
                Text(title)
            }.font(.body.weight(.medium)).lineLimit(1).fixedSize().padding(.horizontal, 6).padding(.vertical, 4)
        }.buttonStyle(.glass).controlSize(.large)
    }
}

struct BigButton: View {
    let title: String, symbol: String, action: () -> Void
    @Environment(Model.self) private var model
    @Environment(\.shade) private var shade
    init(_ title: String, _ symbol: String, action: @escaping () -> Void) { self.title = title; self.symbol = symbol; self.action = action }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: model.pads.connected.isEmpty ? symbol : Hint.symbol(.accept, model.pads))
                Text(title)
            }
            .font(.title3.weight(.semibold)).lineLimit(1).fixedSize().padding(.horizontal, 14).padding(.vertical, 4)
        }
        .buttonStyle(.glassProminent).controlSize(.large).tint(shade.button).foregroundStyle(.white)
    }
}

/// What a controller button does here, with that controller's own symbol. Shown only when there is one.
struct Hint: View {
    let press: Press, words: String
    @Environment(Model.self) private var model
    init(_ press: Press, _ words: String) { self.press = press; self.words = words }
    var body: some View {
        if !model.pads.connected.isEmpty {
            HStack(spacing: 5) { Image(systemName: Self.symbol(press, model.pads)); Text(words) }.font(.footnote.weight(.medium)).opacity(0.8).fixedSize()
        }
    }
    /// The two small buttons in the middle: View and Menu, Create and Options, or − and +.
    @MainActor static func middle(_ pads: Controllers) -> (left: String, right: String) {
        let pad = pads.connected.first?.controller.extendedGamepad
        return (pad?.buttonOptions?.sfSymbolsName ?? "rectangle.on.rectangle", pad?.buttonMenu.sfSymbolsName ?? "line.3.horizontal")
    }
    @MainActor static func symbol(_ press: Press, _ pads: Controllers) -> String {
        let pad = pads.connected.first?.controller.extendedGamepad
        return switch press {
        case .accept: pad?.buttonA.sfSymbolsName ?? "a.circle"
        case .back: pad?.buttonB.sfSymbolsName ?? "b.circle"
        case .first: pad?.buttonX.sfSymbolsName ?? "x.circle"
        case .second: pad?.buttonY.sfSymbolsName ?? "y.circle"
        case .previous: pad?.leftShoulder.sfSymbolsName ?? "l1.rectangle.roundedbottom"
        case .next: pad?.rightShoulder.sfSymbolsName ?? "r1.rectangle.roundedbottom"
        case .tune: middle(pads).right
        default: "dpad"
        }
    }
}
