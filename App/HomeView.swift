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
    @AppStorage("shade") private var shade = Shade.sunset
    @Environment(\.colorScheme) private var scheme

    enum Sheet: Identifiable { case add, about, colours; var id: Self { self } }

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
                backdrop
                VStack(alignment: .leading, spacing: 0) {
                    top(narrow: space.size.width < 480)
                    // Upright on a tablet there is room to show the game's cover as it is.
                    if !wide, space.size.height > 800, let pc, games.indices.contains(chosen), model.pairing == .none, pc.paired {
                        Cover(game: games[chosen], image: model.pictures[model.key(pc, games[chosen])], letters: true)
                            .aspectRatio(0.72, contentMode: .fit).clipShape(.rect(cornerRadius: 36)).shadow(color: .black.opacity(scheme == .dark ? 0.5 : 0.25), radius: 40, y: 24)
                            .id(games[chosen].id).transition(.opacity)
                            .frame(maxWidth: .infinity, maxHeight: .infinity).padding(.vertical, 36)
                    } else { Spacer(minLength: 8) }
                    middle(wide, narrow: space.size.width < 480).padding(.bottom, wide ? 26 : 40)
                    if let pc, pc.paired, !games.isEmpty { shelf(pc, height: min(space.size.height * (wide ? 0.34 : 0.27), 260)) }
                }
                .padding(.vertical, 18)
                // Nothing to read or press lies across the fold.
                .padding(.bottom, 4)
            }
        }
        .onAppear { model.pads.give(toInterface: press) }
        .onChange(of: sheet) { _, now in if now == nil { model.pads.give(toInterface: press) } }
        .onChange(of: pc?.id) { asking = nil }
        .onChange(of: model.pairing) { model.pads.give(toInterface: press) }
        .sheet(item: $sheet) { which in
            switch which {
            case .add: AddView()
            case .about: AboutView()
            case .colours: ColourView()
            }
        }
        .onAppear { if ["checks", "about", "licences"].contains(Staging.name) { sheet = .about }; if Staging.name == "colours" { sheet = .colours }; if Staging.name == "recolour" { sheet = .colours; Task { try? await Task.sleep(for: .seconds(5)); shade = .mint } }; if Staging.name == "wear" { sheet = .colours; Task { try? await Task.sleep(for: .seconds(4)); sheet = nil } } }
    }

    // MARK: Parts

    private var backdrop: some View {
        ZStack {
            Glow()
            // A game with a picture of its own colours the page, under a veil that keeps the words easy to read.
            if let pc, games.indices.contains(chosen), let image = Cover.useful(model.pictures[model.key(pc, games[chosen])]) {
                let page = shade.glow(dark: false)[2]
                Color.clear.overlay { Image(uiImage: image).resizable().scaledToFill() }.clipped().blur(radius: 50, opaque: true).scaleEffect(1.3)
                    .overlay { LinearGradient(colors: scheme == .dark ? [.black.opacity(0.25), .black.opacity(0.1), .black.opacity(0.75)] : [page.opacity(0.5), page.opacity(0.66), page.opacity(0.9)], startPoint: .top, endPoint: .bottom) }
                    .id(games[chosen].id)
                    .transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .animation(.smooth(duration: 0.5), value: chosen)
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
                }.glassEffect(.regular.interactive()).accessibilityLabel("Try the picture")
                Button { sheet = .colours } label: { Image(systemName: "paintpalette").frame(width: 44, height: 44) }.glassEffect(.regular.interactive()).accessibilityLabel("Colour")
                Button { sheet = .about } label: { Image(systemName: "info").frame(width: 44, height: 44) }.glassEffect(.regular.interactive()).accessibilityLabel("About this device")
            }
        }
        .buttonStyle(.plain).foregroundStyle(shade.ink)
        .padding(.horizontal, 24)
    }

    private func dot(_ pc: PC) -> Color {
        switch model.answers[pc.id] { case .here: .green; case .silent: .red; default: .gray }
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
                        if !narrow { Hint(.first, "Try the picture") }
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
        guard sheet == nil else {
            if sheet == .colours, press == .left || press == .right, let i = Shade.allCases.firstIndex(of: shade) {
                shade = Shade.allCases[(i + (press == .right ? 1 : Shade.allCases.count - 1)) % Shade.allCases.count]
            } else if press == .back || sheet == .colours && press == .accept { sheet = nil }
            return
        }
        if press == .up { sheet = .colours; return }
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

/// A game's picture, or one drawn from its name when the PC has none.
struct Cover: View {
    let game: Game, image: UIImage?, letters: Bool
    @Environment(\.shade) private var shade
    @Environment(\.colorScheme) private var scheme

    private var number: Int { Int(game.name.unicodeScalars.reduce(UInt32(2166136261)) { ($0 ^ $1.value) &* 16777619 } >> 8) }
    /// Covers stand upright. Anything else is a stand-in from the PC.
    static func useful(_ image: UIImage?) -> UIImage? { image.flatMap { $0.size.height > $0.size.width ? $0 : nil } }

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
    @MainActor static func symbol(_ press: Press, _ pads: Controllers) -> String {
        let pad = pads.connected.first?.controller.extendedGamepad
        return switch press {
        case .accept: pad?.buttonA.sfSymbolsName ?? "a.circle"
        case .back: pad?.buttonB.sfSymbolsName ?? "b.circle"
        case .first: pad?.buttonX.sfSymbolsName ?? "x.circle"
        case .second: pad?.buttonY.sfSymbolsName ?? "y.circle"
        case .previous: pad?.leftShoulder.sfSymbolsName ?? "l1.rectangle.roundedbottom"
        case .next: pad?.rightShoulder.sfSymbolsName ?? "r1.rectangle.roundedbottom"
        default: "dpad"
        }
    }
}
