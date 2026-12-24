import SwiftUI
import UIKit

struct TestScreen: View {
    @State private var runner = Runner()
    @State private var copied = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("Finds out how much video this device can decode at 120 frames a second. It takes about two and a half minutes. Keep the app open until it finishes.")
                    if case .stopped(let reason) = runner.state {
                        Label(reason, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                    if runner.state == .running { running }
                    if runner.state == .finished { finished }
                    if !runner.results.isEmpty { table }
                    if runner.state == .finished { legend }
                }
                .frame(maxWidth: 760, alignment: .leading)
                .padding()
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("Decoder test")
            .safeAreaInset(edge: .bottom) { buttons.padding() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { runner.leftScreen() }
        }
        .task {
            // Lets the check on GitHub's Macs start the test without a finger.
            if ProcessInfo.processInfo.arguments.contains("-start") { runner.start() }
        }
    }

    private var running: some View {
        VStack(alignment: .leading, spacing: 8) {
            ProgressView(value: runner.progress)
            if let clip = runner.current {
                Text("\(clip.format) at \(clip.mbps) Mbps").font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private var finished: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("This device keeps up with").font(.headline)
            ForEach(runner.summaryLines, id: \.self) { Text($0) }
        }
    }

    private var table: some View {
        Grid(horizontalSpacing: 6, verticalSpacing: 6) {
            GridRow {
                Text("Mbps").gridColumnAlignment(.trailing)
                ForEach(runner.formats, id: \.self) { format in
                    Text(format.replacingOccurrences(of: " ", with: "\n")).multilineTextAlignment(.center).frame(maxWidth: .infinity)
                }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            ForEach(runner.bitrates, id: \.self) { mbps in
                GridRow {
                    Text("\(mbps)").font(.callout.weight(.semibold)).monospacedDigit()
                    ForEach(runner.formats, id: \.self) { ResultCell(result: runner.result($0, mbps)) }
                }
            }
        }
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("The big number is the usual time to decode one frame, in milliseconds. At 120 frames a second there are 8.3 for each. The small number is the most frames a second the device managed.")
            Text("**Easy**: nearly every frame was ready before the next one arrived.")
            Text("**Keeps up**: it never fell behind, but some frames took longer, which adds a little delay.")
            Text("**Too slow**: a stream like this would stutter.")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }

    private var buttons: some View {
        HStack(spacing: 12) {
            if runner.state == .finished {
                ShareLink(item: runner.reportText) { Label("Share results", systemImage: "square.and.arrow.up").padding(6) }
                    .buttonStyle(.glassProminent)
                Button {
                    UIPasteboard.general.string = runner.reportText
                    copied = true
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc").padding(6)
                }
                .buttonStyle(.glass)
            } else {
                Button { copied = false; runner.start() } label: {
                    Text(runner.state == .running ? "Testing…" : "Start").frame(minWidth: 140).padding(6)
                }
                .buttonStyle(.glassProminent)
                .disabled(runner.state == .running || runner.list == nil)
            }
        }
        .font(.headline)
    }
}

private struct ResultCell: View {
    let result: Result?

    var body: some View {
        VStack(spacing: 2) {
            if let m = result?.measurement {
                if m.verdict == .failed {
                    Image(systemName: "nosign").font(.title3)
                } else {
                    Text(m.typical * 1000, format: .number.precision(.fractionLength(1))).font(.title3.weight(.semibold))
                    Text("\(Int(m.topSpeed)) fps").font(.caption2)
                }
                Text(m.verdict.rawValue).font(.caption2.weight(.semibold))
                if m.problem == nil, !m.hardware { Text("no video chip").font(.caption2) }
                if m.problem == nil, !m.pictureCorrect { Text("wrong picture").font(.caption2) }
            }
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .padding(4)
        .frame(maxWidth: .infinity, minHeight: 68)
        .background(colour.opacity(0.22), in: .rect(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }

    private var colour: Color {
        switch result?.measurement.verdict {
        case .easy: .green
        case .keepsUp: .yellow
        case .tooSlow: .red
        case .failed, nil: .gray
        }
    }
}
