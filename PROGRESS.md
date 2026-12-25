# Progress

What is true now, for whoever carries on. "Container": seen working on Linux here. "Simulator": on GitHub's Macs. "Nobody yet": only the owner's machines can say.

Read [BRIEF.md](BRIEF.md) first. The other half is [DuoShine](https://github.com/DerekDefense/DuoShine); its own state is in `docs/duoshine.md` there.

## The check before installing (25 December 2026)

The owner asked for good reasons to trust both before they go on their devices. The answer for them is [TRUST.md](TRUST.md), the recordings are in [docs/traffic.md](docs/traffic.md). **Their rule for this: no attacks.** No code that crashes, breaks into or abuses anything, not even our own old version to prove a fix. For Sunshine's security fixes, Sunshine's own code and tests, and nothing beyond.

| Part | State |
| --- | --- |
| 1. Sunshine's six fixes compared, its tests run, the App run green | compared, and nothing was lost except two of Sunshine's tests, which are in now. 357 of its tests pass on GitHub (DuoShine run 51780300592), 7 need hardware or Windows. App run 51804380076 is green, with the search that stays on the local network. No app code has changed since |
| 2. DuoLight's traffic, recorded on GitHub's Macs (`tools/traffic/`, workflow *Traffic*) | iPad: complete and clean, run 51812484046; its job is red only because of a check in the script that was wrong, mended since. Duo: only a part, run 51804380053; [docs/traffic.md](docs/traffic.md) says what is missing. Three more tries got no Mac (run 51819475936). To make it: *Actions, Traffic, Run workflow, iPhone Duo* |
| 3. DuoShine's traffic (`scripts/duoshine/record_traffic.sh` there) | done: DuoShine run 51786165739, only the device and the local search |
| 4. `duoshine extras hdr` removed | done; an update takes the right away, tried in the container |
| 5. Numbered releases, `duoshine update` asks, checksums in the source, attestations, pinned actions | **DuoShine 1.0.0 is published** (Release run 51807833247). Installing, updating, uninstalling and the signatures were tried with the published files (DuoShine run 51811814638, 18 of 18). The old release "latest" now holds the same files |
| 6. The freeze at the end of a game | found and fixed: two threads used PulseAudio's connection at once. 24 of 24 sessions clean since, 2 of 4 before |
| 7. [TRUST.md](TRUST.md) and the other documents | done |

Borrowed parts are compared with their makers' by `tools/compare_parts.sh`: all the same, except 36 marked lines in the engine.

## Works, and where that was seen

| What | Where |
| --- | --- |
| Engine and core (`Kit/`): pairing with ordinary Sunshine v2026.516, game list, H.264 and HEVC at 720p and up to 120 fps, 2, 6 and 8 channels | container, with `duo-probe` |
| 800 Mbps asked for at 60 fps: 637 Mbps of picture and its protection arrive, nothing lost. Ordinary Sunshine sends 800 Mbps at most, repair data included, so the app stops at 780 there and says so. DuoShine follows what was asked: with 1,200 a frame arrived at a rate of 935, as fast as the container could | container, with frames of noise in place of an encoder |
| 2% of the network's packets thrown away: 59 of 60 frames, nothing lost. 12%: 28 frames a second, and it recovers | container |
| Changing size, speed, bitrate and protection during a stream with DuoShine, on the same connection: 11 to 190 ms, nothing lost | container |
| Gaming Mode: DuoShine captures a real Gamescope, the game gets exactly the device's shape, and Steam gets its screen back afterwards | container, Gamescope running in software |
| HDR out of Gaming Mode through DuoShine's own patched Gamescope, 10-bit PQ, colours measured | container, as PyroWave, with an SDR program as the game |
| PyroWave from PC to engine, 4:4:4 10-bit | container |
| Settings, dials, notes, header reading, frame pacing, report scrubbing, what is tried next when a stream fails, leaving while a PC is silent, sound channels that stay together | `swift test` in `Kit/` |
| `duoshine screen` with SteamOS's own session files under a real systemd: on, off, a Gamescope that hangs, breaks or keeps ending, Desktop Mode | container and GitHub, `scripts/duoshine/try_session.sh` in DuoShine; Gamescope, Steam and the login screen are stand-ins |
| The DuoShine package on the newest Arch Linux with a real Gamescope 3.17.4: pairs, plays, changes size in the middle, puts everything back | GitHub, on every change to DuoShine |
| Folding over and over: 200 folds in one game (HEVC), 80 each with PyroWave and on DuoShine's own HDR screen, no picture missing | container; 40 more on GitHub on every change to DuoShine |
| Mouse, click and a PlayStation 5 controller from `duo-probe` arrive in a game inside DuoShine's own Gamescope | GitHub, on every change to DuoShine, with real virtual devices |
| The app builds for real devices, release configuration | GitHub's Macs |
| One game on a simulated Duo that is really folded: closed, opened, half folded like a book and like a laptop, opened, closed. It never starts over, and each screen gets its own size and setup | simulator, unfolded with duoctl (`tools/fold_on_mac.sh`), pictures and the app's own words |
| The app on the iPad Pro simulator: home, the sample scene (HEVC 4:4:4 10-bit HDR), the dials, the split line, the speed check | simulator, looked at in pictures |

## Nobody yet

HDR and 120 Hz on a real screen, decoding speed on real devices, controllers and their extras, folding a real Duo, a display on the iPad's USB-C, real Wi-Fi, a real SteamOS, a real graphics card on the PC, Windows. [TRY-IT.md](TRY-IT.md) goes through the ones that matter.

## Next

1. What the owner reports from [TRY-IT.md](TRY-IT.md). First PyroWave's times and HDR out of Gaming Mode: they decide which codec to recommend and whether DuoShine's own screen is worth its dark TV.
2. If HDR works there: a game that draws in HDR itself, and what brightness it should be told (`DUOSHINE_HDR`, 1,000 nits now).
3. PyroWave on Windows, if it proves its worth on SteamOS.

## Where things are

- `App/`: the app. `Model.swift` holds the state and the `-stage` switches used for screenshots, `Player.swift` runs a stream, `GameView.swift` and `Shaders.metal` draw it, `Deck.swift` is the tuning.
- `Kit/`: `DuoCore` is everything that doesn't need Apple, and builds on Linux. `CEngine` is Moonlight's engine, `PyroWave` its Metal version, `duo-probe` a client without a screen for testing.
- **Releases:** *Actions, Release, Run workflow* builds an unsigned `DuoLight.ipa` (`tools/make_ipa.sh`), signs where it came from, and publishes it under a new number. DuoLoader reads it from there. **1.0.0 is out** (run 51829162509, built from 3eb4575); nobody has installed it on a real device yet. Publishing needs the owner's yes.
- `tools/`: see the top of each file. `tools/log.sh FOLDER` fetches the last Mac run's log and pictures.

```bash
tools/setup.sh --swift && tools/pc start
export PATH=$HOME/.duo/swift/usr/bin:$PATH LD_LIBRARY_PATH=$HOME/.duo/swift/usr/lib/swift/linux DUO_PROBE=$HOME/.duo/probe
cd Kit && swift build && swift test
.build/debug/duo-probe play 127.0.0.1 codec=hevc speed=60 seconds=5
```

A push that touches `App/`, `Kit/` or the workflow cancels a Mac run that is still waiting, so gather changes first. GitHub gives up a job that has waited 15 minutes for a Mac ("not acquired by Runner"), and few are free at a time, so the jobs go one after another; start the lost ones again with `gh api -X POST repos/DerekDefense/DuoLight/actions/runs/RUN/rerun-failed-jobs`.

## A review, and what came of it

Another agent read both repositories. What it found, and how each fix was checked:

| Found | Now | Checked by |
| --- | --- | --- |
| SteamOS refuses a restart of Gaming Mode's service, and ends a silent Gamescope after 5 s | the login ends and SteamOS logs in again; every start is a trial of a minute | `try_session.sh` |
| Steam is set up afresh after three sessions under a minute | none is ended sooner | `try_session.sh` |
| The first game was asked for at a stand-in's size | it waits for the screen | the `ASKING` line of `-stage first` on the simulator: once, at 2034 × 1398 |
| No picture meant giving up PyroWave, 4:4:4 and HDR for good, also when only the network failed | `Rescue`: one thing at a time, only for a picture that never came, and the dial says so | `RescueTests` |
| Leaving while the PC was silent took up to a minute | broken off at once | `RescueTests`, against a PC that takes the call and says nothing |
| Frames that arrive and are never decoded went unnoticed | `Vigil` notices after 4 s | `RescueTests` |
| Before and Now with HDR on one side only | the ordinary side is shown at HDR's paper white | compiled; needs eyes |
| Sound after a phone call; channels in headphones | starts again; the first channel to ask decides, whichever it is | `SoundTests` for the second |
| A controller that comes back had no settings | gets them | compiled |
| A Keychain that doesn't answer led to a new key, and pairing again | only when there is none | compiled |
| DuoShine killed while playing left Steam at the phone's size | sizes are kept on Gamescope's display and given back at the next start | container, real Gamescope |
| DuoShine ended itself after a few folds in a row: one picture of the old size reached the encoder of the new one (found on the way) | leftovers are always cleared, and the encoder checks | 200 folds; the version before died after 2 to 4 |
| Gamescope can end when a capture closes at the wrong moment: seen twice on GitHub | paused first, fewer captures, and a lock in our own Gamescope | GitHub, DuoShine's `measure.yml` with a Gamescope like SteamOS's: the old DuoShine ended it 35 times in 60 games, today's never in 60 games and 360 folds. Not ruled out |
| `latest` was replaced before the trials had passed, and a trial passed although Gamescope had died | only what passed is offered | GitHub: two failed trials offered nothing |
| A PC that refuses to start a game was blamed on the picture | only once it has started the game | `RescueTests` |
| The last frames of an old stream counted for the new one | each counts for its own | compiled |
| No mouse on DuoShine's own screen | its Gamescope takes them through the login session | GitHub, `try_gamescope.sh` |

## An independent review of 1.0.0 (25 December 2026)

It named two concerns in DuoLight, and following them up gave four changes. They are in the source and **not released**.

| Found | Now | Checked by |
| --- | --- | --- |
| Starting or connecting again closed any other game that ran on the PC. Seen in the container: game A ended when B began | One rule, `GameStream.way`: another game is closed only with a yes for exactly that game, which counts for one start. Every path in the app ends in the same question (`Player.Phase.asking`). Leaving *Desktop*, or DuoShine's *Gaming Mode*, by pressing Play needs no yes: they start nothing | `PCTests`; the same steps with `duo-probe`: A stays, `yes=close` closes it |
| A PC's address, port and name were taken from the open port | A PC **is** its public key (`PC.id`). `KnownPCs` takes an address only once the key was shown there, pairing hands the same key to the engine, `duo_net.c` compares keys, not certificates. A paired PC's name comes from the secure port | `PCTests`; an ordinary pairing, then the same Sunshine at another port with a renewed certificate |
| No PIN could be made: "0000" | no pairing, and it says so | `PCTests` |
| "Close it" promised too much. DuoShine on SteamOS hands games to Steam and can't close them | it says what will happen (`RunningGame`) | `PCTests`, DuoShine's source |

`pcs.json` has a new form, and lists from 1.0.0 are not read. From here on only add fields that may be missing. Certificates from an authority are still refused, now with a reason.

The App run 51849904664 is green, and the question was looked at on the simulated Duo's outer screen and the iPad (`-stage close`, `-stage closesteam`). The buttons were not pressed in the app, by hand or controller: step 8 of [TRY-IT.md](TRY-IT.md) is for that.

## Tried and dropped

- Asking iOS to lay the game down when a Duo is opened flat from the laptop's position (`requestGeometryUpdate`): ignored on the simulator's inner screen. It turns with the device.
- PyroWave on Windows: possible through a shared D3D11 texture and a shader for HDR, but it could only have been compiled, never run. An Nvidia 50 card does 4:4:4 in HEVC already.
- Running the real `gamescope` package in the container: it wants a graphics card. `docs/duoshine.md` in DuoShine says how it runs without one.
- Frame pacing by always showing the newest frame: uneven in 48% of steps in a simulation. What is there now holds a steady lag and was even in all of them.
- Buffers of the engine's size at every bitrate: 29 ms at 800 Mbps. Now 60 ms at any.
- SwiftUI's own window: once a game had asked it for landscape, it never turned upright again, so the laptop's position was out of reach. The window and its controller are now made by hand (`DuoLightApp.swift`).
- `decoder-test/`: its clips and its clip maker live on in the app's speed checks.
