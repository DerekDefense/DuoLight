import DuoCore
import SwiftUI

extension FigureStyle {
    static let key = "figureStyle"
    static var saved: FigureStyle { UserDefaults.standard.string(forKey: key).flatMap { FigureStyle(rawValue: $0) } ?? .off }
    /// Up to 1.2.2 the figures were on or off, under another name.
    static func move() {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: "figures") != nil else { return }
        if defaults.object(forKey: key) == nil { defaults.set(FigureStyle(before: defaults.bool(forKey: "figures")).rawValue, forKey: key) }
        defaults.removeObject(forKey: "figures")
    }
}

extension FigureSize {
    static let key = "figureSize"
    static var saved: FigureSize { UserDefaults.standard.string(forKey: key).flatMap { FigureSize(rawValue: $0) } ?? .medium }
}

/// The figures over the game, in one of three styles. They hang from the middle of the top edge, so that a finger can stay where it is
/// and tap from one to the next. Gold means that something is wrong there.
struct PlayingFigures: View {
    /// Only on a big display: how much larger than on an iPad they are.
    var big: CGFloat?
    @Environment(Player.self) private var player
    @AppStorage(FigureStyle.key) private var style = FigureStyle.off
    @AppStorage(FigureSize.key) private var wanted = FigureSize.medium

    private static let gold = Color(hex: 0xFFB25E), ink = Color(hex: 0x2B1000)
    private static let pc = Color(hex: 0xFF7D9C), network = Color(hex: 0x8FE3EE), device = Color(hex: 0xC9A4FF)

    /// The room there is, on the whole screen, and how much of it the figures took.
    @State private var room = CGRect.zero
    @State private var size = CGSize.zero
    @State private var plate: Plate?
    /// Around the figures, for their shadow.
    private static let edge: CGFloat = 28

    /// What makes them look different.
    private struct Cause: Equatable { var board: Board?, style: FigureStyle, em: CGFloat, room: CGRect, scale: CGFloat }

    /// Here are only the place for a finger and the words for VoiceOver. What is seen becomes part of the game's picture: see `Plate`.
    var body: some View {
        let board = style == .off ? nil : player.board
        // The game is drawn in the screen's own pixels, which aren't always the interface's.
        let pixels = player.drawnScale, em = CGFloat(wanted.points(on: player.screen))
        Color.clear.allowsHitTesting(false).onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { room = $0 }
        // Over it, not beside it: the place for a finger still has the last picture's size when the room shrinks, as when the
        // controller's row opens, and beside it would keep the room as large as that.
        .overlay(alignment: .top) {
            if let board {
                // Not a button: one that is always there could be pressed by a keyboard in the middle of a game.
                Color.clear.frame(width: size.width, height: size.height).contentShape(.rect).onTapGesture { style = style.tapped }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Figures").accessibilityValue(spoken(board)).accessibilityHint("Shows them in the next style")
                    .accessibilityAddTraits([.isButton, .updatesFrequently]).accessibilityAction { style = style.tapped }
            }
        }
        .sensoryFeedback(.selection, trigger: style)
        .onChange(of: Cause(board: board, style: style, em: em, room: room, scale: pixels), initial: true) { _, now in draw(now) }
        .onDisappear(perform: lift)
    }

    private func draw(_ now: Cause) {
        guard let board = now.board, now.room.width > 0, now.room.height > 0 else { lift(); return }
        // On a big display they are laid out as on an iPad, and drawn with that many more pixels.
        let scale = now.scale, by = big ?? 1
        let renderer = ImageRenderer(content: face(board, now.em).foregroundStyle(.white).lineLimit(1).padding(Self.edge).environment(\.colorScheme, .dark))
        renderer.proposedSize = ProposedViewSize(width: now.room.width / by + 2 * Self.edge, height: now.room.height / by + 2 * Self.edge)
        renderer.scale = scale * by
        guard var image = renderer.cgImage else { lift(); return }
        // Should none of the shapes fit, the finished picture is made smaller.
        let shrink = CGFloat(FigureSize.shrink(width: Double(CGFloat(image.width) / renderer.scale - 2 * Self.edge), height: Double(CGFloat(image.height) / renderer.scale - 2 * Self.edge),
                                               roomWidth: Double(now.room.width / by), roomHeight: Double(now.room.height / by)))
        if shrink < 1 {
            renderer.scale *= shrink
            guard let smaller = renderer.cgImage else { lift(); return }
            image = smaller
        }
        let edge = Self.edge * by * shrink
        let whole = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        size = CGSize(width: max(0, whole.width - 2 * edge), height: max(0, whole.height - 2 * edge))
        // On whole pixels, so that the letters stay sharp.
        let corner = CGPoint(x: ((now.room.midX - whole.width / 2) * scale).rounded(), y: ((now.room.minY - edge) * scale).rounded())
        guard let new = Plate(image, at: corner) else { lift(); return }
        player.drawing.lay(new)
        plate = new
    }
    private func lift() { player.drawing.lift(plate); plate = nil }

    /// The largest that fits, first in full and then with less in it. `em` is the size of the words, and everything else goes by it.
    @ViewBuilder private func face(_ board: Board, _ em: CGFloat) -> some View {
        switch style {
        case .off: EmptyView()
        case .line:
            ViewThatFits(in: .horizontal) {
                line(board, em, all: true)
                line(board, em * 0.87, all: true)
                line(board, em, all: false)
                line(board, em * 0.8, all: false)
                line(board, em * 0.7, all: false)
                // Beside the menu for fingers on the Duo's outer screen, what is wrong needs a line of its own.
                twoLines(board, em * 0.87)
                twoLines(board, em * 0.78)
                twoLines(board, em * 0.7)
            }
        case .card:
            ViewThatFits {
                card(board, em, .everything)
                card(board, em * 0.87, .everything)
                card(board, em * 0.87, .delay)
                card(board, em * 0.87, .bar)
                card(board, em * 0.87, .speed)
                card(board, em * 0.75, .everything)
                card(board, em * 0.75, .speed)
                // Beside the menu for fingers on the Duo's outer screen.
                card(board, em * 0.75, .everything, narrow: true)
                card(board, em * 0.75, .speed, narrow: true)
            }
        case .path:
            ViewThatFits(in: .horizontal) {
                path(board, em, .full)
                path(board, em * 0.87, .full)
                path(board, em * 0.94, .words)
                path(board, em * 0.8, .words)
                path(board, em * 0.66, .words)
                path(board, em, .times)
                path(board, em * 0.8, .times)
            }
        }
    }

    // MARK: Line

    private func line(_ board: Board, _ em: CGFloat, all: Bool) -> some View {
        let trouble = board.verdict.place != nil
        return HStack(spacing: 0) {
            if trouble { fault(board, em); rule(em) }
            pair(board.fps, board.most, "fps", em).foregroundStyle(trouble ? Self.gold : .white)
            rule(em)
            pair(board.delay, 10, "ms delay", em)
            if all {
                rule(em)
                pair(board.megabits, 100, "Mbps", em)
                rule(em)
                Text(board.codec).font(.system(size: em * 1.05, weight: .bold))
            }
        }
        .fixedSize().padding(.horizontal, em * 1.35).padding(.vertical, em * 0.6).pane(Capsule())
    }
    private func twoLines(_ board: Board, _ em: CGFloat) -> some View {
        VStack(spacing: em * 0.35) {
            fault(board, em)
            HStack(spacing: 0) {
                pair(board.fps, board.most, "fps", em).foregroundStyle(Self.gold)
                rule(em)
                pair(board.delay, 10, "ms delay", em)
            }
        }
        .fixedSize().padding(.horizontal, em * 1.35).padding(.vertical, em * 0.7).pane(RoundedRectangle(cornerRadius: em * 1.7, style: .continuous))
    }
    /// What is wrong, if something is.
    @ViewBuilder private func fault(_ board: Board, _ em: CGFloat) -> some View {
        if let words = words(board) {
            HStack(spacing: em * 0.55) {
                Circle().fill(Self.gold).frame(width: em * 0.6, height: em * 0.6)
                Text(words).font(.system(size: em, weight: .bold)).foregroundStyle(Self.gold)
            }
        }
    }
    private func rule(_ em: CGFloat) -> some View { Rectangle().fill(.white.opacity(0.18)).frame(width: 1, height: em * 1.3).padding(.horizontal, em * 0.95) }
    private func pair(_ value: Int, _ usual: Int, _ unit: String, _ em: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: em * 0.28) { digits(value, usual).font(.system(size: em * 1.12, weight: .bold)); small(unit, em) }
    }
    /// Takes the room of as many digits as usual, so that nothing moves when 100 becomes 99.
    private func digits(_ value: Int, _ usual: Int) -> some View {
        Text(String(repeating: "0", count: max("\(value)".count, "\(usual)".count))).hidden().overlay(alignment: .trailing) { Text("\(value)").fixedSize() }.monospacedDigit()
    }
    private func small(_ words: String, _ em: CGFloat) -> some View { Text(words).font(.system(size: em * 0.82, weight: .medium)).opacity(0.78) }
    private func bold(_ words: String, _ em: CGFloat) -> some View { Text(words).font(.system(size: em, weight: .bold)).monospacedDigit() }

    // MARK: Card

    /// How far down it goes. Above a controller's menu on a low screen there is only room for the beginning.
    private enum Depth: Int { case speed, bar, delay, everything }

    private func card(_ board: Board, _ em: CGFloat, _ depth: Depth, narrow: Bool = false) -> some View {
        let trouble = board.verdict.place != nil, tint = trouble ? Self.gold : .white, inside = em * (narrow ? 16.4 : 20.6)
        return VStack(alignment: .leading, spacing: em * 0.8) {
            HStack(alignment: .firstTextBaseline) { bold(title(board), em).minimumScaleFactor(0.8); if !narrow { Spacer(minLength: em); small(board.codec, em) } }.foregroundStyle(tint)
            HStack(alignment: .bottom, spacing: em * 1.1) {
                HStack(alignment: .firstTextBaseline, spacing: em * 0.28) {
                    digits(board.fps, board.most).font(.system(size: em * 2.8, weight: .bold).width(.expanded))
                    small("fps", em)
                }
                // The line stands on the same ground as the number, without the room that a font leaves below it.
                .fixedSize().padding(.vertical, em * -0.45).foregroundStyle(tint)
                Graph(recent: board.recent, most: board.most, tint: tint).frame(height: em * 2.4)
            }
            if depth.rawValue >= Depth.bar.rawValue {
                VStack(alignment: .leading, spacing: em * 0.45) {
                    HStack(alignment: .firstTextBaseline) { small("Delay", em); Spacer(); bold("\(board.delay) ms", em) }
                    bar(board, em, inside)
                    if depth.rawValue >= Depth.delay.rawValue {
                        HStack(alignment: .top, spacing: 0) {
                            fact(.leading, name("PC", Self.pc, em), board.pc.map { "\($0) ms" } ?? "–", em, bad: board.verdict.place == .pc)
                            fact(.center, name(player.networkName, Self.network, em), board.network.map { "\($0) ms" } ?? "–", em, bad: board.verdict.place == .network)
                            fact(.trailing, name(player.deviceName, Self.device, em), "\(board.device) ms", em, bad: board.verdict.place == .device)
                        }
                    }
                }
            }
            if depth == .everything {
                Rectangle().fill(.white.opacity(0.14)).frame(height: 1)
                HStack(alignment: .top, spacing: 0) {
                    fact(.leading, small("Bitrate", em), "\(board.megabits) Mbps", em)
                    fact(.center, small("Lost", em), "\(board.lost)", em, bad: board.lost > 0)
                    fact(.trailing, small("Picture", em), board.picture, em)
                }
            }
        }
        .frame(width: inside).padding(em * 1.2).pane(RoundedRectangle(cornerRadius: em * 1.7, style: .continuous))
    }

    private func title(_ board: Board) -> String {
        switch board.verdict {
        case .settling: "Measuring"
        case .smooth: "Running smoothly"
        case .slowGame: "The game runs at \(board.made) fps"
        default: words(board) ?? ""
        }
    }
    private func name(_ words: String, _ colour: Color, _ em: CGFloat) -> some View {
        HStack(spacing: em * 0.4) { Circle().fill(colour).frame(width: em * 0.55, height: em * 0.55); small(words, em) }
    }
    /// One of three equal columns: at the left edge, in the middle and at the right edge.
    private func fact(_ side: HorizontalAlignment, _ name: some View, _ value: String, _ em: CGFloat, bad: Bool = false) -> some View {
        VStack(alignment: side, spacing: em * 0.1) { name; bold(value, em) }
            .frame(maxWidth: .infinity, alignment: Alignment(horizontal: side, vertical: .top)).foregroundStyle(bad ? Self.gold : .white)
    }
    /// The whole delay, shared between the three as it is spent.
    private func bar(_ board: Board, _ em: CGFloat, _ width: CGFloat) -> some View {
        let parts: [(Int, Color)] = [(board.pc ?? 0, Self.pc), (board.network ?? 0, Self.network), (board.device, Self.device)].filter { $0.0 > 0 }
        let room = width - 2 * CGFloat(max(parts.count - 1, 0)), all = CGFloat(max(board.delay, 1))
        return HStack(spacing: 2) {
            if parts.isEmpty { Rectangle().fill(.white.opacity(0.18)) }
            ForEach(Array(parts.enumerated()), id: \.offset) { _, part in Rectangle().fill(part.1).frame(width: room * CGFloat(part.0) / all) }
        }
        .frame(width: width, height: em * 0.62).clipShape(.capsule)
    }

    /// The last half minute. The newest is at the right.
    private struct Graph: View {
        let recent: RecentRate, most: Int, tint: Color
        var body: some View {
            let points = recent.line(top: Double(most)).map { CGPoint(x: $0.x, y: 1 - $0.y) }
            ZStack {
                Trace(points: points, closed: true).fill(tint.opacity(0.2))
                Trace(points: points, closed: false).stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
        }
    }
    private struct Trace: Shape {
        let points: [CGPoint], closed: Bool
        func path(in rect: CGRect) -> Path {
            var path = Path()
            guard points.count > 1, let first = points.first, let last = points.last else { return path }
            // Half the line's width stays inside at the top.
            func place(_ p: CGPoint) -> CGPoint { CGPoint(x: rect.minX + p.x * rect.width, y: rect.minY + 1 + p.y * (rect.height - 2)) }
            path.addLines(points.map(place))
            if closed {
                path.addLine(to: CGPoint(x: place(last).x, y: rect.maxY)); path.addLine(to: CGPoint(x: place(first).x, y: rect.maxY))
                path.closeSubpath()
            }
            return path
        }
    }

    // MARK: Path

    /// With symbols and words, without the symbols, or only a symbol and the time that each takes.
    private enum Detail { case full, words, times }

    private func path(_ board: Board, _ em: CGFloat, _ detail: Detail) -> some View {
        let all = detail == .full, pad = UIDevice.current.userInterfaceIdiom == .pad
        return HStack(spacing: 0) {
            stop("desktopcomputer", "\(board.made) fps", "PC", board.pc, em, detail, bad: board.verdict.place == .pc)
            if all { way(em) }
            stop(player.byCable ? "cable.connector" : "wifi", board.verdict == .lost ? "\(board.lost) lost" : "\(board.megabits) Mbps", player.networkName, board.network, em, detail, bad: board.verdict.place == .network)
            if all { way(em) }
            stop(pad ? "ipad.landscape" : "iphone.landscape", "\(board.fps) fps", player.deviceName, board.device, em, detail, bad: board.verdict.place == .device)
            Rectangle().fill(.white.opacity(0.18)).frame(width: 1, height: em * 2.2).padding(.horizontal, em * (all ? 0.4 : 0.2))
            VStack(spacing: em * 0.15) { bold("\(board.delay) ms", em * 1.2); small("delay", em) }.fixedSize().frame(minWidth: em * 3.6).padding(.horizontal, em * (all ? 0.8 : 0.5))
        }
        .fixedSize().padding(em * 0.42).pane(RoundedRectangle(cornerRadius: em * 1.9, style: .continuous))
    }
    private func way(_ em: CGFloat) -> some View { Capsule().fill(.white.opacity(0.33)).frame(width: em * 0.9, height: 2) }

    /// One of three equal parts, in the order in which the picture travels.
    private func stop(_ symbol: String, _ value: String, _ name: String, _ time: Int?, _ em: CGFloat, _ detail: Detail, bad: Bool) -> some View {
        let all = detail == .full, time = time.map { "\($0) ms" } ?? "–"
        return HStack(spacing: em * 0.7) {
            if all { Image(systemName: symbol).font(.system(size: em * 1.35, weight: .medium)).frame(width: em * 2) }
            if detail == .times {
                VStack(spacing: em * 0.35) { Image(systemName: symbol).font(.system(size: em * 1.2, weight: .medium)).frame(height: em * 1.3); bold(time, em) }
            } else {
                VStack(alignment: .leading, spacing: em * 0.15) {
                    bold(value, em * 1.2)
                    Text(name + ", " + time).font(.system(size: em * 0.82, weight: .medium)).monospacedDigit().opacity(bad ? 0.9 : 0.78)
                }
                .minimumScaleFactor(0.7)
            }
        }
        .padding(.vertical, em * 0.6).padding(.horizontal, em * (all ? 1 : detail == .words ? 0.7 : 0))
        .frame(width: em * (all ? 11.6 : detail == .words ? 8.4 : 3.7), alignment: detail == .times ? .center : .leading)
        .foregroundStyle(bad ? Self.ink : .white)
        .background(bad ? Self.gold : .clear, in: .rect(cornerRadius: em * 1.5, style: .continuous))
    }

    // MARK: Words

    private func words(_ board: Board) -> String? { board.verdict.words(device: player.deviceName, network: player.networkName) }

    private func spoken(_ board: Board) -> String {
        [words(board) ?? title(board), "\(board.fps) frames a second", "\(board.delay) milliseconds delay", "\(board.megabits) megabits a second", board.codec, board.picture].joined(separator: ", ")
    }
}

private extension View {
    /// Looks like the app's glass and is only paint, because it becomes part of the game's picture.
    func pane(_ shape: some InsettableShape) -> some View {
        background { shape.fill(Color(hex: 0x1D1A22).opacity(0.78)).shadow(color: .black.opacity(0.35), radius: 12, y: 4) }
            .overlay { shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.36), .white.opacity(0.13)], startPoint: .top, endPoint: .bottom), lineWidth: 1) }
    }
}

/// Fills while both middle buttons are kept down. When it is full, the game is left.
struct LeaveRing: View {
    @State private var isSeen = false
    @State private var isFull = false

    var body: some View {
        // For a picture it stands still.
        let part: CGFloat = Staging.words.first == "leave" ? 0.65 : isFull ? 1 : 0
        ZStack {
            Color.black.opacity(0.45).ignoresSafeArea()
            VStack(spacing: 14) {
                ZStack {
                    Circle().stroke(.white.opacity(0.2), lineWidth: 7)
                    Circle().trim(from: 0, to: part).stroke(.white, style: StrokeStyle(lineWidth: 7, lineCap: .round)).rotationEffect(.degrees(-90))
                    Image(systemName: "house.fill").font(.title2)
                }
                .frame(width: 84, height: 84)
                Text("Keep holding to leave").font(.headline)
            }
            .foregroundStyle(.white).padding(.horizontal, 32).padding(.vertical, 24).glassEffect(.regular, in: .rect(cornerRadius: 32))
        }
        .opacity(isSeen ? 1 : 0).allowsHitTesting(false)
        .onAppear {
            // A short press only opens or closes the menu, and shouldn't make this flash.
            withAnimation(.easeOut(duration: 0.15).delay(BothMiddleButtons.quiet)) { isSeen = true }
            withAnimation(.linear(duration: BothMiddleButtons.patience - BothMiddleButtons.quiet).delay(BothMiddleButtons.quiet)) { isFull = true }
        }
    }
}
