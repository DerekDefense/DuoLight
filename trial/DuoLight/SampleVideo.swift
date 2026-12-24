import AVFoundation
import SwiftUI

/// Plays a recorded Sunshine stream through the same system layer Moonlight uses for live video.
struct SampleVideo: UIViewRepresentable {
    let onStatus: @MainActor (String) -> Void

    final class LayerView: UIView {
        override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
        var display: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }
        var playing: Task<Void, Never>?
    }

    func makeUIView(context: Context) -> LayerView {
        let view = LayerView()
        view.backgroundColor = .black
        view.display.videoGravity = .resizeAspect
        view.playing = Task { @MainActor [weak view] in
            do {
                let frames = try await Self.frames()
                onStatus("\(frames.count) frames read")
                var shown = 0
                while !Task.isCancelled, let renderer = view?.display.sampleBufferRenderer {
                    let frame = frames[shown % frames.count]
                    Self.showImmediately(frame)
                    if renderer.status == .failed {
                        onStatus("video failed: \(renderer.error?.localizedDescription ?? "unknown")")
                        renderer.flush()
                    }
                    renderer.enqueue(frame)
                    shown += 1
                    if shown % 30 == 0, renderer.status != .failed { onStatus("\(shown) frames shown") }
                    try await Task.sleep(for: .milliseconds(33))
                }
            } catch {
                onStatus("video error: \(error.localizedDescription)")
            }
        }
        return view
    }

    func updateUIView(_ view: LayerView, context: Context) {}

    static func dismantleUIView(_ view: LayerView, coordinator: ()) { view.playing?.cancel() }

    private static func frames() async throws -> [CMSampleBuffer] {
        let asset = AVURLAsset(url: Bundle.main.url(forResource: "sample", withExtension: "mp4")!)
        let track = try await asset.loadTracks(withMediaType: .video)[0]
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil) // still compressed, as from the network
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }
        var all: [CMSampleBuffer] = []
        while let next = output.copyNextSampleBuffer() {
            if CMSampleBufferGetNumSamples(next) > 0 { all.append(next) }
        }
        return all
    }

    private static func showImmediately(_ frame: CMSampleBuffer) {
        guard let list = CMSampleBufferGetSampleAttachmentsArray(frame, createIfNecessary: true),
              CFArrayGetCount(list) > 0 else { return }
        let entry = unsafeBitCast(CFArrayGetValueAtIndex(list, 0), to: CFMutableDictionary.self)
        CFDictionarySetValue(entry,
                             Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                             Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
    }
}
