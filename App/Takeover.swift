import AVFoundation
import DuoCore
import UIKit

/// Has the system set a connected display up for one layer's picture, as it does for a film, instead of for the desktop that an iPad puts there.
///
/// The desktop's picture is put together larger than the display and then shrunk. What a film player gets, the display in a mode for the film
/// alone, `AVPlayer` only gives to what it plays itself. For live pictures there is `AVCaptureExternalDisplayConfigurator`, made for a camera's
/// preview. It takes any layer, and asks for a camera because it can follow that one's frame rate and colours. Here it follows neither: the camera
/// is only named, never opened, and no picture of it is ever asked for.
@MainActor final class Takeover {
    private var configurator: AVCaptureExternalDisplayConfigurator?
    private var camera: AVCaptureDevice?
    private var looks: Task<Void, Never>?

    /// The layer has to be on the display by now.
    func begin(_ layer: CALayer, on screen: UIScreen) {
        guard configurator == nil else { return }
        typealias Kind = AVCaptureExternalDisplayConfigurator
        Log.shared.add("Taking over the display: it can be given a size \(Kind.isPreferredResolutionSupported), a frame rate \(Kind.isMatchingFrameRateSupported), its own colours \(Kind.isBypassingColorSpaceConversionSupported)")
        guard let camera = AVCaptureDevice.default(for: .video) else {
            Log.shared.add("Taking over the display: the system names no camera, and it needs one")
            return
        }
        let wishes = AVCaptureExternalDisplayConfiguration()
        // Anything that isn't supported ends the app. Without a size it is the display's own.
        if Kind.isPreferredResolutionSupported, let size = screen.currentMode?.size {
            wishes.preferredResolution = CMVideoDimensions(width: Int32(size.width), height: Int32(size.height))
        }
        self.camera = camera
        let made = Kind(device: camera, previewLayer: layer, configuration: wishes)
        configurator = made
        looks = Task { [weak self, weak screen] in
            for pause in [1.0, 3.0] {
                try? await Task.sleep(for: .seconds(pause))
                guard !Task.isCancelled, let self, self.configurator === made, let screen else { return }
                BigDisplay.say(screen, "Display taken over: \(made.isActive ? "yes" : "no"), \(made.activeExternalDisplayFrameRate) Hz")
            }
        }
    }

    func end() {
        guard let configurator else { return }
        looks?.cancel(); looks = nil
        configurator.stop()
        self.configurator = nil; camera = nil
        Log.shared.add("The display was given back")
    }
}
