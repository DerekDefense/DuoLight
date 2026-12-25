# Progress

What is true now, for whoever carries on. "Container": seen working on Linux here. "Simulator": on GitHub's Macs. "Nobody yet": only the owner's machines can say.

Read [BRIEF.md](BRIEF.md) first. The other half is [DuoShine](https://github.com/DerekDefense/DuoShine); its own state is in `docs/duoshine.md` there.

## Works, and where that was seen

| What | Where |
| --- | --- |
| Engine and core (`Kit/`): pairing with ordinary Sunshine v2026.516, game list, H.264 and HEVC at 720p and up to 120 fps, 2, 6 and 8 channels | container, with `duo-probe` |
| 800 Mbps asked for at 60 fps: 637 Mbps of picture and its protection arrive, nothing lost. Above that Sunshine's own pacing (about 800 Mbps) is the limit | container, with frames of noise in place of an encoder |
| 2% of the network's packets thrown away: 59 of 60 frames, nothing lost. 12%: 28 frames a second, and it recovers | container |
| Changing size, speed, bitrate and protection during a stream with DuoShine, on the same connection: 11 to 190 ms, nothing lost | container |
| Gaming Mode: DuoShine captures a real Gamescope, the game gets exactly the device's shape, and Steam gets its screen back afterwards | container, Gamescope running in software |
| HDR out of Gaming Mode through DuoShine's own patched Gamescope, 10-bit PQ, colours measured | container, as PyroWave, with an SDR program as the game |
| PyroWave from PC to engine, 4:4:4 10-bit | container |
| Settings, dials, notes, header reading, frame pacing, report scrubbing | `swift test` in `Kit/` |
| The published DuoShine package on the newest Arch Linux with a real Gamescope 3.17.4: pairs, plays, changes size in the middle, puts everything back | GitHub, on every change to DuoShine |
| The app builds for real devices, release configuration | GitHub's Macs |
| The app on the iPad Pro simulator: home, the sample scene (HEVC 4:4:4 10-bit HDR), the dials, the split line, the speed check | simulator, looked at in pictures |

## Nobody yet

HDR and 120 Hz on a real screen, decoding speed on real devices, controllers and their extras, folding a real Duo, a display on the iPad's USB-C, real Wi-Fi, a real SteamOS, a real graphics card on the PC, Windows. [TRY-IT.md](TRY-IT.md) goes through the ones that matter.

## Where things are

- `App/`: the app. `Model.swift` holds the state and the `-stage` switches used for screenshots, `Player.swift` runs a stream, `GameView.swift` and `Shaders.metal` draw it, `Deck.swift` is the tuning.
- `Kit/`: `DuoCore` is everything that doesn't need Apple, and builds on Linux. `CEngine` is Moonlight's engine, `PyroWave` its Metal version, `duo-probe` a client without a screen for testing.
- `tools/`: see the top of each file. `tools/log.sh FOLDER` fetches the last Mac run's log and pictures.

```bash
tools/setup.sh --swift && tools/pc start
export PATH=$HOME/.duo/swift/usr/bin:$PATH LD_LIBRARY_PATH=$HOME/.duo/swift/usr/lib/swift/linux DUO_PROBE=$HOME/.duo/probe
cd Kit && swift build && swift test
.build/debug/duo-probe play 127.0.0.1 codec=hevc speed=60 seconds=5
```

A push that touches `App/`, `Kit/` or the workflow cancels a Mac run that is still waiting, so gather changes first. Runs are sometimes given up by GitHub after 15 minutes of waiting ("not acquired by Runner"); push again.

## Tried and dropped

- PyroWave on Windows: possible through a shared D3D11 texture and a shader for HDR, but it could only have been compiled, never run. An Nvidia 50 card does 4:4:4 in HEVC already.
- Running the real `gamescope` package in the container: it wants a graphics card. `docs/duoshine.md` in DuoShine says how it runs without one.

- Frame pacing by always showing the newest frame: uneven in 48% of steps in a simulation. What is there now holds a steady lag and was even in all of them.
- Buffers of the engine's size at every bitrate: 29 ms at 800 Mbps. Now 60 ms at any.
- `decoder-test/`: its clips and its clip maker live on in the app's speed checks.
