import DuoCore
import SwiftUI

/// The colours to choose from. Each has a light and a dark side, and an icon of its own: tools/icon/make_icons.py has the same colours.
enum Shade: String, CaseIterable, Identifiable {
    case sunset, blue, violet, mint, graphite, dusk
    var id: Self { self }
    var name: String { rawValue.capitalized }

    /// The upper and the lower colour of the icon.
    var top: Color { switch self { case .sunset: Color(hex: 0xFFB25E); case .blue: Color(hex: 0x36B0FF); case .violet: Color(hex: 0xB796FF); case .mint: Color(hex: 0x5FE3BD); case .graphite: Color(hex: 0xC9D0DB); case .dusk: Color(hex: 0xFF7A6B) } }
    var low: Color { switch self { case .sunset: Color(hex: 0xF03A70); case .blue: Color(hex: 0x1450F0); case .violet: Color(hex: 0x6531EE); case .mint: Color(hex: 0x07917F); case .graphite: Color(hex: 0x667182); case .dusk: Color(hex: 0x5A5CF0) } }
    /// White words are easy to read on it.
    var button: Color { switch self { case .sunset: Color(hex: 0xD92C5C); case .blue: Color(hex: 0x1261FF); case .violet: Color(hex: 0x7440F2); case .mint: Color(hex: 0x07806F); case .graphite: Color(hex: 0x4D5868); case .dusk: Color(hex: 0x8A45D6) } }
    /// For words and small marks, so it's lighter in the dark.
    var accent: Color {
        let dark = switch self { case .sunset: Color(hex: 0xFF8093); case .blue: Color(hex: 0x4FA2FF); case .violet: Color(hex: 0xAE92FF); case .mint: Color(hex: 0x4AD2B0); case .graphite: Color(hex: 0xB6C0CE); case .dusk: Color(hex: 0xBE92FF) }
        return Color(light: button, dark: dark)
    }
    /// Words that lie on the glow.
    var ink: Color {
        let light = switch self { case .sunset: Color(hex: 0x4A1020); case .blue: Color(hex: 0x0A1C4A); case .violet: Color(hex: 0x241052); case .mint: Color(hex: 0x053B36); case .graphite: Color(hex: 0x1B1F27); case .dusk: Color(hex: 0x231536) }
        return Color(light: light, dark: .white)
    }

    /// Light from above, then the page's own colour.
    func glow(dark: Bool) -> [Color] {
        if dark {
            let deep = switch self { case .sunset: Color(hex: 0x13050C); case .blue: Color(hex: 0x030719); case .violet: Color(hex: 0x080418); case .mint: Color(hex: 0x020F10); case .graphite: Color(hex: 0x07080A); case .dusk: Color(hex: 0x0B0A18) }
            return [top.mixed(low, 0.35), low.mixed(.black, 0.45), deep]
        }
        if self == .dusk { return [top.mixed(.white, 0.35), Color(hex: 0xC9B8F5).mixed(.white, 0.62), Color(hex: 0xC9D0FF).mixed(.white, 0.88)] }
        return [top.mixed(.white, 0.2), top.mixed(.white, 0.62), top.mixed(.white, 0.88)]
    }

    /// Relatives of the colour, for games without a picture, so that covers look well beside each other and can be told apart.
    func cover(_ number: Int) -> (top: Color, low: Color) {
        let i = number % 5
        if self == .dusk { return [(Color(hex: 0xFF8A4C), Color(hex: 0xF0418C)), (Color(hex: 0x5CC4FF), Color(hex: 0x4A4EF0)), (Color(hex: 0xC06BF0), Color(hex: 0x5A2FD0)), (Color(hex: 0xFF6F91), Color(hex: 0x8A3FD0)), (Color(hex: 0x7FA8FF), Color(hex: 0x3A3FAE))][i] }
        let much = [0, 0.16, 0.3, 0.08, 0.38][i]
        return i % 2 == 0 ? (top.mixed(low, much), low.mixed(top, much)) : (top.mixed(.white, much), low.mixed(.black, much * 1.6))
    }

    // MARK: The icon

    /// Sunset is the app's own icon. The others are its alternates.
    private var icon: String? { self == .sunset ? nil : "Icon-\(name)" }

    /// iOS tells the person each time, so this is done once, when they have chosen.
    @MainActor func wear() {
        let app = UIApplication.shared
        guard app.supportsAlternateIcons, app.alternateIconName != icon else { return }
        Task {
            do { try await app.setAlternateIconName(icon) } catch { Log.shared.add("The icon stayed as it was: \(error.localizedDescription)"); if Staging.isOn { print("CHECK icon:", error) } }
            if Staging.isOn { print("CHECK icon: iOS uses \(app.alternateIconName ?? "the app's own")") }
        }
    }
}

extension Color {
    init(hex: UInt32) { self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }
    init(light: Color, dark: Color) { self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light) }) }
    func mixed(_ other: Color, _ part: Double) -> Color { mix(with: other, by: part, in: .device) }
}

extension EnvironmentValues { @Entry var shade = Shade.sunset }

/// Gives the chosen colour to everything inside.
struct Shaded<Content: View>: View {
    @AppStorage("shade") private var shade = Shade.sunset
    @ViewBuilder let content: Content
    var body: some View { content.environment(\.shade, shade).tint(shade.accent).animation(.smooth(duration: 0.4), value: shade) }
}

/// The page behind everything: the colour's light, falling from above.
struct Glow: View {
    @Environment(\.shade) private var shade
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let colours = shade.glow(dark: scheme == .dark)
        EllipticalGradient(stops: [.init(color: colours[0], location: 0), .init(color: colours[1], location: 0.47), .init(color: colours[2], location: 1)],
                           center: UnitPoint(x: 0.42, y: -0.14), startRadiusFraction: 0, endRadiusFraction: 1)
    }
}

/// The icon in small, drawn here, so that it can be shown in each colour.
struct ShadeIcon: View {
    let shade: Shade
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark, two = shade == .dusk
        let page: [Color] = two ? (dark ? [Color(hex: 0x171A30), Color(hex: 0x07080F)] : [Color(hex: 0xFBF3F4), Color(hex: 0xDFE3F6)]) : dark ? [shade.low.mixed(.black, 0.62), shade.glow(dark: true)[2]] : [shade.top, shade.low]
        let left: [Color] = two ? [Color(hex: 0xFF8A4C), Color(hex: 0xF0418C)] : dark ? [shade.top.mixed(shade.low, 0.2), shade.low] : [.white.opacity(0.55), .white.opacity(0.45)]
        let right: [Color] = two ? [Color(hex: 0x5CC4FF), Color(hex: 0x4A4EF0)] : dark ? [shade.top.mixed(.white, 0.65), shade.top.mixed(.white, 0.2)] : [.white, .white.opacity(0.92)]
        GeometryReader { space in
            let side = space.size.width
            ZStack {
                RoundedRectangle(cornerRadius: side * 0.225, style: .continuous).fill(LinearGradient(colors: page, startPoint: .top, endPoint: .bottom))
                Panel(points: [(186, 334), (486, 258), (486, 766), (186, 690)]).fill(LinearGradient(colors: left, startPoint: .top, endPoint: .bottom))
                Panel(points: [(538, 258), (838, 334), (838, 690), (538, 766)]).fill(LinearGradient(colors: right, startPoint: .top, endPoint: .bottom))
                Panel(points: [(612, 396), (794, 512), (612, 628)]).fill(two ? .white : dark ? shade.glow(dark: true)[2] : shade.low)
                RoundedRectangle(cornerRadius: side * 0.225, style: .continuous).strokeBorder(.primary.opacity(0.12), lineWidth: 0.5)
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private struct Panel: Shape {
        let points: [(CGFloat, CGFloat)]
        func path(in rect: CGRect) -> Path {
            let all = points.map { CGPoint(x: $0.0 / 1024 * rect.width, y: $0.1 / 1024 * rect.height) }, last = all[all.count - 1]
            var path = Path()
            path.move(to: CGPoint(x: (last.x + all[0].x) / 2, y: (last.y + all[0].y) / 2))
            for (i, corner) in all.enumerated() { path.addArc(tangent1End: corner, tangent2End: all[(i + 1) % all.count], radius: rect.width * 0.035) }
            path.closeSubpath()
            return path
        }
    }
}

/// Choosing the colour. The page behind changes at once, and the icon when this is closed.
struct ColourView: View {
    @AppStorage("shade") private var stored = Shade.sunset
    @Environment(\.shade) private var shade
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 16) {
                    ForEach(Shade.allCases) { one in
                        Button { stored = one } label: { Tile(shade: one, isChosen: one == shade) }
                        .buttonStyle(.plain).accessibilityAddTraits(one == shade ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 20).padding(.top, 12)
                Text("Follows light and dark mode. The icon changes too.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 20).padding(.vertical, 16)
            }
            .navigationTitle("Colour").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .onDisappear { stored.wear() }
    }

    private struct Tile: View {
        let shade: Shade, isChosen: Bool
        var body: some View {
            VStack(spacing: 8) {
                ShadeIcon(shade: shade).frame(width: 76)
                    .padding(5).overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(isChosen ? AnyShapeStyle(shade.accent) : AnyShapeStyle(.clear), lineWidth: 3) }
                Text(shade.name).font(.subheadline.weight(isChosen ? .semibold : .regular))
            }.frame(maxWidth: .infinity).contentShape(.rect)
        }
    }
}
