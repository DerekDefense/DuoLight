import SwiftUI

@main
struct DecoderTestApp: App {
    init() { setvbuf(stdout, nil, _IOLBF, 0) } // or simctl's --stdout file stays empty until the app quits

    var body: some Scene {
        WindowGroup { TestScreen() }
    }
}
