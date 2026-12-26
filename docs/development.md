# Development

## Structure

| Folder | Contents |
| --- | --- |
| `App/` | the app: SwiftUI, Metal, VideoToolbox. `Model.swift` holds the state, `Player.swift` runs a stream, `GameView.swift` and `Shaders.metal` draw it, `Deck.swift` is the tuning interface |
| `Kit/Sources/DuoCore` | everything that doesn't need Apple's frameworks: pairing, settings, stream planning, frame pacing. Builds on Linux |
| `Kit/Sources/CEngine` | Moonlight's engine with [small changes](../THIRD-PARTY.md#changes-to-moonlight-common-c) |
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

`-stage home|pair|play|tune|compare|table|about|colours|licences|checks` as a launch argument shows a screen of the app without a PC. `-shade blue` chooses a colour, and `-pictures YES` gives some games a picture.

**The icon** exists once for each colour, in the format of Apple's Icon Composer. `tools/icon/make_icons.py` writes all of them. Its colours are the same as in `App/Shade.swift`.

## Automated checks

| Workflow | What it does |
| --- | --- |
| *App* | builds the IPA on every change. By hand, it photographs the chosen screens on a simulator, and `tools/log.sh FOLDER` fetches the pictures |
| *Fold* | folds a simulated iPhone Duo during a game |
| *Traffic* | uses the app on a simulator, records all network traffic, and fails if anything goes to an unexpected address. Runs when the network code changes, or by hand |
| *Release* | attests the IPA that *App* built from the same source, or builds it, and prepares a release as a draft. Started by hand |

Macs with Xcode 27 are scarce. Add `[skip ci]` to commits that only change documentation, and when `main` receives what a branch has already built. GitHub gives up a job that has waited 15 minutes for a Mac; re-run it then.

## Publishing a release

1. Update [CHANGELOG.md](../CHANGELOG.md), and `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in the Xcode project.
2. Run *Actions, Release* with the new number and a short summary. It works from `main`, lists the IPA in `checksums.txt`, has GitHub attest both, and puts them into a draft that only the repository's owner sees.
3. Open [DuoSign](https://github.com/DerekDefense/DuoLoader/blob/main/docs/development.md#publishing-a-release), which is part of DuoLoader, on the Mac that has the key. It shows the draft. Enter the release code, which is the beginning of the commit that was meant to be released, such as `1a2b3c4`. DuoSign checks GitHub's proof that every file was built from that commit. Then **Sign and Publish** signs `checksums.txt` and publishes the draft. DuoLoader then offers it as an update.

Only sign a release that you expect, with a code that you know from elsewhere than its release page. Until it is published, a number can be prepared again. After that it is used up, and the release is never changed.

## Design decisions

- **A PC is identified by its public key.** Name and address are accepted only from a PC that has proven its key. Certificates are compared by key, so a renewed certificate doesn't require pairing again.
- **A game is closed only with consent** for exactly that game. `GameStream.way` is the only place that decides it, and an answer counts for one start.
- **`pcs.json`** may only gain optional fields, so that saved PCs survive updates.
- **Frame pacing holds a steady delay.** Always showing the newest frame was uneven in 48% of steps in a simulation; a steady delay was even in all of them.
- **The receive buffer covers 60 ms at any bitrate.** The engine's fixed size is only 29 ms at 800 Mbps, less than a common Wi-Fi pause.
- **After a failed start, one demand is dropped at a time** (`Rescue`), only if no picture ever arrived, and the dial explains it.
- **The window is created by hand** (`DuoLightApp.swift`). SwiftUI's own window didn't return to portrait after a game had asked for landscape, which made the half-folded layout unreachable.
- **Only the pages around a game follow the light appearance.** What lies over a game has to be readable on any picture, so it is always dark.
- **The icon changes once,** when the choice of colours is closed, because iOS shows a message each time.
- **PyroWave on Windows** isn't supported yet. It would need a shared Direct3D texture and a shader for HDR, and hardware to test it on.
