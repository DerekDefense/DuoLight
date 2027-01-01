# Development

## Structure

| Folder | Contents |
| --- | --- |
| `App/` | the app: SwiftUI, Metal, VideoToolbox. *Test your setup* is `TestView.swift` with `Tester.swift`, which runs the tests, `WifiIntent.swift` is the action for Shortcuts, and `SlowNote.swift` the note about a slow Wi-Fi. `Model.swift` holds the state, `Player.swift` runs a stream, `GameView.swift` and `Shaders.metal` draw it, `Deck.swift` and `GameMenu.swift` are the menus, `PlayingFigures.swift` is what is shown while playing, `PlayView.swift` lays these over the game for this device and for a display (`OverGame`), and `DisplayPage.swift` is this device while a display has the game, with the keyboard |
| `Kit/Sources/DuoCore` | everything that doesn't need Apple's frameworks: pairing, settings, stream planning, changes to a running stream (`Changes.swift`), frame pacing, and what the figures say (`Board.swift`). Also the network test (`NetworkTest.swift` judges and climbs, `Trial.swift` runs it), clips and what the decoder test makes of its times (`Clips.swift`, `DecoderTest.swift`), what the page of tests decides (`Testing.swift`), the watch for a slow Wi-Fi (`SlowWifi.swift`) and the link rate from Shortcuts (`WifiSpeed.swift`). Builds on Linux |
| `Kit/Sources/CEngine` | Moonlight's engine with [small changes](../THIRD-PARTY.md#changes-to-moonlight-common-c), and in `duo/` what is DuoLight's own, such as the receiver of the network test |
| `Kit/Sources/PyroWave` | PyroWave's Metal decoder |
| `Kit/Sources/duo-probe` | a command line client without a screen, for tests |
| `tools/` | setup, test PC, screenshots, traffic recording. Each script explains itself at the top |

## Building

**The app** needs Xcode 27.1: open `DuoLight.xcodeproj`. `tools/make_ipa.sh VERSION` builds the unsigned IPA.

**The core** builds and runs on Ubuntu 24.04 too, with a test PC in the same container:

```bash
tools/setup.sh --swift && tools/pc start
export PATH=$HOME/.duo/swift/usr/bin:$PATH LD_LIBRARY_PATH=$HOME/.duo/swift/usr/lib/swift/linux DUO_PROBE=$HOME/.duo/probe
cd Kit && swift build && swift test
.build/debug/duo-probe play 127.0.0.1 codec=hevc speed=60 seconds=5
```

With DuoShine as the test PC, `duo-probe trial HOST` runs the network test and prints every step, and `duo-probe clip HOST codec=pyrowave size=1920x1080 megabits=800 save=FILE` fetches a clip as the decoder test gets it. To see the test find a limit, run the probe in a network namespace behind a `tc` token bucket.

PyroWave's reader has a check of its own, for whole and damaged frames. How to run it is at the top of `tools/try_frames.cpp`.

`-stage home|pair|play|tune|tunepad|compare|table|about|version|colours|settings|licences|checks|display|display-menu|display-keyboard|tv|tv-menu|tv-video|tv-video-half|test|test-network|test-decoder|test-wifi|slow|slow-pad` as a launch argument shows a screen of the app without a PC. `-shade blue` chooses a colour, and `-pictures YES` gives some games a picture. `settings-peak`, or another name in `Knob`, scrolls to that setting.

Stages that need a game from a PC are put together from words, with made-up measurements:

| Stage | Shows |
| --- | --- |
| `line`, `card`, `path` | the figures in this style |
| `display`, `display-menu`, `display-keyboard` | the device while a display has the game, also with the menu or the keyboard |
| `tv`, `tv-menu` | what the display shows, 16:9 on the device: figures, or the controller's row |
| `tv-video`, `tv-video-half` | the same picture by the video layer, with full colour or 4:2:0. It has to look like `tv` |
| `leave` | the ring while both middle buttons are kept down |
| `test`, `test-network`, `test-decoder`, `test-wifi` | *Test your setup*: after *Find the best settings*, in the middle of a network test, with two decoder results, and at the guide for Shortcuts |
| `slow`, `slow-pad` | the offer for a slow Wi-Fi over the game, and the controller's row with its tile |
| `knob-ownScreen`, `knob-peak`, or any other name in `Knob` | the menu at this setting. Needs `-touch` or `-pad` |
| … `-pc`, `-wifi`, `-late`, `-device`, `-game` | what isn't well: the PC, lost frames, late frames, the device, or only a slow game |
| … `-off`, `-restart`, `-old` | what the PC says about a screen for the device: switched off, waiting for a restart, or an older DuoShine |
| `knob-accurate` with `-finding`, `-yours`, `-unknown` | what the setting says about the brightness, instead of that it is right |
| … `-small`, `-large` | the figures in that size. `settings-figures` is where it is chosen |
| … `-note` | the note that the screen is being set for HDR |
| … `-touch`, `-pad`, `-hint` | the open menu for fingers or for a controller, or the hint about the controller's buttons |

`path-wifi-pad` is one example.

**The icon** exists once for each colour, in the format of Apple's Icon Composer. `tools/icon/make_icons.py` writes all of them. Its colours are the same as in `App/Shade.swift`.

## Automated checks

| Workflow | What it does |
| --- | --- |
| *App* | builds the IPA on every change. By hand, it photographs the chosen screens on a simulator, and `tools/log.sh FOLDER` fetches the pictures |
| *Fold* | folds a simulated iPhone Duo during a game |
| *Traffic* | uses the app on a simulator, records all network traffic, and fails if anything goes to an unexpected address. Runs when the network code changes, or by hand |
| *Release* | attests the IPA that *App* built from the same source with the same tools, or builds it, and prepares a release as a draft. Started by hand |

Macs with Xcode 27 are scarce. Add `[skip ci]` to commits that only change documentation, and when `main` receives what a branch has already built. GitHub gives up a job that has waited 15 minutes for a Mac; re-run it then.

## Publishing a release

1. Update [CHANGELOG.md](../CHANGELOG.md), and `MARKETING_VERSION`, `PRERELEASE` and `CURRENT_PROJECT_VERSION` in the Xcode project.
2. Run *Actions, Release* with the new number and a short summary. A number such as `1.0.1-beta.1` makes a prerelease, which GitHub marks as one. For iOS, which knows only numbers, the project then has `MARKETING_VERSION = 1.0.1`, and beside it `PRERELEASE = "-beta.1"`, which is `""` for a final version. The app shows both together. `CURRENT_PROJECT_VERSION` goes up with each prerelease. `tools/number.sh` and the workflow check that all of them agree. It works from `main`, lists the IPA in `checksums.txt`, has GitHub attest both, and puts them into a draft that only the repository's owner sees.
3. Open [DuoSign](https://github.com/DerekDefense/DuoLoader/blob/main/docs/development.md#publishing-a-release), which is part of DuoLoader, on the Mac that has the key. It shows the draft. Enter the release code, which is the beginning of the commit that was meant to be released, such as `1a2b3c4`. DuoSign checks GitHub's proof that every file was built from that commit. Then **Sign and Publish** signs `checksums.txt` and publishes the draft. DuoLoader then offers it as an update.

Only sign a release that you expect, with a code that you know from elsewhere than its release page. Until it is published, a number can be prepared again. After that it is used up, and the release is never changed.

## Design decisions

- **A PC is identified by its public key.** Name and address are accepted only from a PC that has proven its key. Certificates are compared by key, so a renewed certificate doesn't require pairing again.
- **A game is closed only with consent** for exactly that game. `GameStream.way` is the only place that decides it, and an answer counts for one start.
- **`pcs.json`** may only gain optional fields, so that saved PCs survive updates.
- **Frame pacing holds a steady delay.** Always showing the newest frame was uneven in 48% of steps in a simulation; a steady delay was even in all of them.
- **The delay has to be long enough, not almost.** The clocks of the PC and the screen are never quite the same, so the delay slowly shrinks or grows. Up to 1.3.0-beta.1 it could become 1 ms shorter than the frames need. For the seconds in which that was so, frames were missed again and again. `PaceTests` plays such streams on paper, with the real timing, figures and verdicts: on a screen with 120 Hz, 94 hitches a minute have become 6 at 119.88 fps, and 55 have become 2 at 119.98. Those streams wait 1.5 ms longer on average. One that didn't hitch waits no longer, or 0.7 ms on average if the game is a hair faster than the screen.
- **A skipped frame has a reason** (`Passed`). The same work is done again on paper, with frames that come when they usually do. If the frame would have been in time, the network is to blame, otherwise the decoder. For PyroWave, what the decoder needs is counted without the time that a frame waited for the one before it.
- **A device that folds is one screen to the PC** (`FoldingScreens`). Folded, half folded or open, it is asked for the inner screen's pixels and the best frame rate and HDR that either screen has shown, and the outer screen's settings lie over the inner's (`Screen.follows`). So folding asks the PC for nothing. The system composes the inner screen at 2853 × 2007 and shrinks that onto the panel's 2670 × 1878, and the scale that came out of it for the app was 2007 / 951, too few pixels. So `Panel` works out the Duo's pixels and scale itself, the game's surface is the panel's size, and the figures are drawn in the scale of the surface they lie on.
- **A PyroWave frame with three newer ones behind it isn't decoded.** If the graphics chip needs 9 to 10 ms for a frame, the picture is then about 65 ms behind the PC instead of 120.
- **The receive buffer covers 60 ms at any bitrate.** The engine's fixed size is only 29 ms at 800 Mbps, less than a common Wi-Fi pause.
- **PyroWave's decoder can let Metal compress its working memory, and each device finds out whether that's faster.** On Apple's chips the decoder waits for memory more than for arithmetic. Metal compresses textures without loss, but never one that was made with `pixelFormatView`, says [Apple's page](https://developer.apple.com/documentation/metal/mtltextureusage/pixelformatview). The original sets that option, and doesn't need it: Apple asks for it only where a view has another component layout. *Check decoding speed* runs `PyroCheck`, which compares both ways value by value (4:4:4 and 4:2:0, 8 and 10 bits, sizes that don't fill the last block, frames with missing pieces) and in time. Only if every value is the same and the time at least 3% shorter does the device use it from then on (`PyroDecoder.compressed`). Until then, the decoder works as published. The stage `checks` compares damaged frames too. Times on a virtual Mac mean nothing: in one run, the same change was 40% slower on one simulator and 27% faster on the next.
- **The figures take their time.** `Judge` waits three seconds after every change, says that something is wrong once it has been so for one second, and takes it back after two. A game that draws fewer frames by itself is never called a fault.
- **Nothing lies over the game while it is played.** A view above it, even a small one that never changes, makes iOS put the whole screen together anew for every frame, on the graphics chip that also draws the game and decodes PyroWave. The figures therefore become a small picture, twice a second at most, and `Painter` draws it into the game's own (`Plate` in `GameView.swift`). Above the game is only the place for a finger. For the same reason they aren't real glass, only paint.
- **Automatic HDR brightness** is the screen's headroom times 203 nits, which is white in an HDR picture (ITU-R BT.2408), between 400 and 1,600. iOS doesn't tell the screen's brightness in nits.
- **Accurate brightness** (`WhiteSearch`, `ScreenLight.swift`) works that out from the headroom: ordinary white has the screen's peak divided by it. Above 8 on an iPhone and 16 on an iPad Pro iOS doesn't say more, and on an iPhone the right place lies at that very edge, so the last step follows the curve seen before it. Once found, only the slider is held, because the headroom also falls with heat. The peak is taken as 1,600 nits. An iPhone from before the 14 Pro reaches 1,200, and its white comes out about a quarter too dark.
- **HDR reaches Core Animation as light, not as PQ** (`prepareLayer` in `GameView.swift`), in half floats where 1 is ordinary white, which stands for 203 nits (ITU-R BT.2408). For a layer in PQ, Core Animation takes 100 nits for ordinary white ([WWDC21, *Explore HDR rendering with EDR*](https://developer.apple.com/videos/play/wwdc2021/10161/)), so ordinary white and everything around it would be twice as bright as it was made. Chromium hands it over in the same way. It takes twice the memory of ten bits, about 13 MB more a frame on an iPhone. If the first drawable after a change still has ten bits, it gets PQ scaled to 100 nits. A display that gets HDR by *Force HDR* is given the same, although the system names no headroom for it: tried on an OLED TV, where twice as much made the test picture *Brightest* end at half the TV's real figure.
- **Every setting has one home** (`Knob.home`): the way to the PC, the screen, or everywhere. Setting everything twice, once for Wi-Fi and once for a cable, would have been simpler to build, but then a controller's settings change when a cable is plugged in. Encryption is agreed on when a stream begins, so it can't go by the way.
- **A stream goes over to another way without a stop** (`GameStream.goOver`, `duo_move.c`). The way is the one that the system would take to the PC now, found by connecting a UDP socket, which sends nothing. DuoShine is told over the new way first, with the ping text that only this stream has, so a cable that leads nowhere changes nothing. Then picture and sound get a second socket each. The old one is read until something arrives at the new one and until it is empty, and only then closed. The control stream needs only a new socket, as ENet goes by what it can decrypt and not by where that came from. If the old way is gone, errors of the engine's sockets are forgiven for up to eight seconds (`duo_way_forgives`), and the app waits up to six for another way (`GameStream.patience`). After the move a key frame is asked for every 400 ms until one is decoded, and after three seconds without one the stream is begun anew. A way that didn't work is tried every second for 30 seconds, then every ten (`Retry`). Wi-Fi gets its smaller picture with the move, and a cable its larger one after it.
- **A display isn't given its largest mode** (`DisplayMode`). iPadOS can offer a mode that is drawn larger and shrunk again, which blurs a video picture. 3840 x 2160 is taken where there is one. It is chosen before the window is made, even if it is the current mode, as UIKit lets an app choose only then, and the log says whether points times scale then come to the mode (`DisplayMode.isExact`).
- **Which mode is exact is measured** (`ModeTest`, *Test display modes*). `DisplayMode.trials` puts the modes in order, and returns to the first one after each of the same shape. Each is chosen without a window on the screen, and read before and after there is one. A change of mode may replace the display's scene, so the test waits for the next.
- **The system's shrinking can be made up for, if its filter is known** (`Shrink`, *Compare fine lines*). Of 6,016 points for 3,840 pixels there are more than are needed, so a picture can be found that comes out as the wanted one, with single points up to twice as bright. With a filter over the two or four nearest points it is exact, with a wider one only closer. 47 points and 30 pixels make a period, and the squares of the test begin on whole ones. `App/Clips/lines.mp4` is the film for the same question, made with libx265 from drawn lines.
- **A game's picture is corrected in two steps** (`Corrected`, `Shrink.Correction`, the shader's `correct`). It is painted with the display's own pixels first, and then each of the layer's points is a mix of eight of those, across and then down, from a table that repeats with the period. The table is the calmed inverse of the system's filter, cut to eight. The middle strength takes the filter for a Lanczos of two lobes over sRGB's numbers, which looked the most even on an iPad Pro with iPadOS 27.3. Worked out for fine detail of medium brightness, the mean error falls to a fifth or less where the guess is right, and to a third where the filter is softer. What needs less than black or more than white can't be drawn. HDR is corrected in numbers of gamma 2.2 that go on above 1, which is closer than no correction, or no worse, whether the system shrinks those, PQ or light. Which one it is hasn't been measured.
- **On a display, the game can go through a video layer** (`VideoWay`, *Way to the display*). An iPad gave a television of 3840 x 2160 a screen of 3008 x 1692 points at a scale of 2, which comes to 6016 x 3384 pixels. A Metal layer of exactly 3840 x 2160 looked wavy there. So the shader writes the picture as a video has it, ten bits in the video range (`VideoColours`), into a pixel buffer of the display's own size, and `AVSampleBufferDisplayLayer` shows it. It is handed over when the graphics chip has finished, to be shown immediately, and `CADisplayLink` gives the beat. The report has `numberOfFramesDisplayedUsingOptimizedCompositing`, which counts the pictures that weren't put together with anything else. The shader writes PQ as true nits. On a simulator's own screen the system takes 100 nits of a video for ordinary white, so photographs of `tv-video` are twice as bright as those of `tv`; on a television, 203 written as 100 was too dark. The system doesn't say when one was seen, so the screen's part of the delay is an estimate. If the layer fails for three seconds, the game goes back to the Metal layer.
- **A display can be taken over for the game** (`Takeover`). On an iPad Pro with a 4K television, none of the video layer's pictures went to the display without being put together with something else, and lines stayed wavy. `AVPlayer` has the system leave its *external screen mode* for an *external playback mode*, but only for what it plays itself. `AVCaptureExternalDisplayConfigurator` sets a display up for a camera's preview and takes any layer, so the game's Metal layer is given to it, with the display's size and nothing else. The camera is named with `AVCaptureDevice.default`, and no session or input is ever made.
- **Nothing of the picture has to pass through Metal** (`StraightWay`). `VideoDecoder` hands the packed frame to an `AVSampleBufferDisplayLayer`, which decodes it, in a second window of the display's scene. The window with the interface is hidden meanwhile, and comes back whenever there is something to say over the game. Going over, either way, waits for a key frame, as whoever comes next hasn't seen the frames before. The app doesn't learn when a picture was seen, so the figures count what arrived and not what was shown. The report says how many pictures weren't put together with anything else, as it does for `VideoWay`.
- **What lies over a game on a display is laid out on a smaller sheet and enlarged** (`DisplayMode.enlargement`), so that a television of any number of points shows the same, about 1.4 times as large as on an iPad. The figures are drawn with that many more pixels instead.
- **Typed keys go down and up in one go** (`GameInput.type`), and Ctrl, Alt and Shift are only kept by the app until the next key, so no key can stay down on the PC.
- **A game that comes back waits for the screen it is about to have** (`Player.awaitsOtherScreen`), 2.5 seconds at most, whether a display was just asked for or has been unplugged. The last word of a view that is going away doesn't count, and neither does the goodbye of a `BigDisplay` that has been replaced.
- **A display is asked for only while a game runs** (`Front`). Since iOS 27, a scene for an external display is only connected for a view controller that has registered a scene accessory. On an iPad it would otherwise take the display's desktop away while DuoLight does nothing with it.
- **After a failed start, one demand is dropped at a time** (`Rescue`), only if no picture ever arrived, and the setting explains it. In a game that was playing, a newly chosen codec or colour is tried twice more first, and a screen of the game's own that has shown it isn't blamed.
- **A change without an answer doesn't end the stream** (`Changes`). One change is on its way at a time, and then the newest. Without an answer DuoShine is asked what it sends, and told again if that isn't it. A codec counts once a picture in it is decoded that arrived after the last one of the old codec (`Figures.Reading.decodedCodec`). After 0.8 seconds without one a key frame is asked for, after 1.5 the newest choice is sent again, and after 6 the stream begins anew. Requests about a running stream end with it (`Player.quick`).
- **DuoShine hears when a device leaves for good** (`duoLeaves=1` at the start, then `leaving` to `/duoshine/stream`), so that it needn't wait for it. Where DuoLight starts over by itself, it says nothing.
- **The window is created by hand** (`DuoLightApp.swift`). SwiftUI's own window didn't return to portrait after a game had asked for landscape, which made the half-folded layout unreachable.
- **Only the pages around a game follow the light appearance.** What lies over a game has to be readable on any picture, so it is always dark.
- **The icon changes once,** when the choice of colours is closed, because iOS shows a message each time.
- **PyroWave on Windows** isn't supported yet. It would need a shared Direct3D texture and a shader for HDR, and hardware to test it on.
