import SwiftUI

/// One screen, only to find out what a cloud agent can build and see.
struct StreamScreen: View {
    @Environment(\.horizontalSizeClass) private var width
    @State private var video = "starting"
    @State private var size = CGSize.zero

    var body: some View {
        ZStack {
            SampleVideo { video = $0; print("DUOLIGHT video: \($0)") }
                .ignoresSafeArea()
            VStack {
                HStack {
                    Label("Trial PC", systemImage: "desktopcomputer")
                        .padding(.horizontal, 18).padding(.vertical, 12)
                        .glassEffect()
                    Spacer()
                    Button("End", systemImage: "xmark") {}
                        .labelStyle(.iconOnly).buttonStyle(.glass).controlSize(.large)
                }
                Spacer()
                Text("\(width == .regular ? "Wide" : "Compact") · \(Int(size.width)) × \(Int(size.height)) · \(video)")
                    .font(.footnote.monospacedDigit())
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .glassEffect()
                HStack(alignment: .bottom) { stick; Spacer(); buttons }
            }
            .padding()
        }
        .background(.black)
        .preferredColorScheme(.dark)
        .onGeometryChange(for: CGSize.self) { $0.size } action: {
            size = $0
            print("DUOLIGHT size: \($0) \(width == .regular ? "wide" : "compact")")
        }
    }

    private var stick: some View {
        Circle().fill(.clear).frame(width: 130, height: 130)
            .glassEffect(.clear.interactive(), in: .circle)
            .overlay { Circle().fill(.white.opacity(0.25)).frame(width: 54, height: 54) }
            .accessibilityLabel("Left stick")
    }

    private var buttons: some View {
        GlassEffectContainer(spacing: 10) {
            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                GridRow { gap; key("Y", .yellow); gap }
                GridRow { key("X", .blue); gap; key("B", .red) }
                GridRow { gap; key("A", .green); gap }
            }
        }
    }

    private var gap: some View { Color.clear.frame(width: 48, height: 48) }

    private func key(_ name: String, _ tint: Color) -> some View {
        Button(name) {}
            .font(.title3.bold()).buttonStyle(.plain)
            .frame(width: 48, height: 48)
            .glassEffect(.regular.tint(tint.opacity(0.35)).interactive(), in: .circle)
    }
}
