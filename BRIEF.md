# Brief: DuoLight and DuoShine

Build the best way to play PC games on an iPhone Duo and an iPad Pro. **DuoLight** is the app. **DuoShine** is its partner on the PC, made from Sunshine. This brief says what the owner needs and why. The design is yours.

## Who it is for

One person with a very good setup who wants all of it used. They play with a controller, at home, and they enjoy tuning.

- **Screens:** an iPhone Duo and an M5 iPad Pro. In their words: "The screens on these two devices are amazing and I want to take full advantage of it." The iPad also drives a 4K 120 Hz HDR display over USB-C, which they have tested.
- **PCs:** mostly a SteamOS 3.10 preview machine with a Radeon 9070 XT, used in Gaming Mode. Also a Windows PC with an Nvidia 50 series card.
- **Network:** the PC is wired and the client is on Wi-Fi. Desktop Moonlight already works well that way.

They want "the most modern Liquid Glass iPhone Duo supported UI" with "a great amount of customisation". They dislike the look of Moonlight's Qt interface.

## What they need to be able to do

1. **Be playing in moments.** Find the PC, pair once, see the games, play, and pick up again later. All of it works with the controller alone, and by touch.
2. **See the best picture each screen can show.** Its full resolution at 120 Hz, HDR, 4:4:4 colour, HEVC and AV1, bitrates of 500 Mbps and beyond, and smooth, even motion with as little delay as possible. Everything desktop Moonlight and Sunshine offer for quality belongs here.
3. **Hear it properly.** Stereo, 5.1 and 7.1.
4. **Use everything their controller has.** Rumble, triggers, motion, touchpad, lights.
5. **Enjoy the Duo as a Duo.** Outer screen, inner screen and half folded, and folding in the middle of a game without losing it.
6. **Play on the big display** from the iPad at 4K 120 Hz HDR, with the iPad still useful in their hands.
7. **Tune while playing.** Open the controls from the controller, over the live game, change something and see the difference, with honest figures beside it. Ideally nothing needs a reconnect. Where one can't be avoided, it is quick and returns to the same moment.
8. **Keep what they like.** Setups for each screen and each game, chosen automatically.
9. **Try PyroWave,** a codec that swaps much higher bitrate for much less delay, beside HEVC and AV1. It may also be the only way to get 4:4:4 from the 9070 XT.
10. **Have the PC suit the device.** DuoShine gives each device a screen of exactly its shape, size and speed, with HDR, in Gaming Mode and on Windows. In Gaming Mode a Decky panel covers pairing, status and quick settings.

## Promises to the owner

- **The app tells the truth.** It shows what is really arriving and really being displayed: codec, colour, HDR, resolution, frame rate, bitrate, delay. If something was turned down or can't work, it says so and why.
- DuoLight also works with ordinary Sunshine. DuoShine only adds.
- **DuoShine can't harm their PC.** On SteamOS it lives in the home folder, goes in and out with one command, and the PC always still starts in Gaming Mode. Anything needing more than that is optional, separate and explained first. If Decky breaks, streaming still works.
- Pairing and encryption are never weakened. Keys live in the Keychain.
- No accounts, no analytics, nothing sent anywhere. When something goes wrong, one button makes a report they can read before sharing, with no names, addresses or keys in it.

## What the owner has decided

- **The code is our own.** VoidLink is for inspiration only. That goes for other apps and other versions of Sunshine too. Learn from what they do and what people say about them. Don't open their source, and don't copy their wording, artwork or layouts.
- **What we do build on,** keeping licences and credits: Moonlight's engine (`moonlight-common-c`) and iOS app, Sunshine, and PyroWave. DuoShine keeps Sunshine's full history, so its updates can be merged.
- A native interface designed for the Duo and the iPad Pro. No Qt, no web views.
- SteamOS comes before Windows.

Not now: on-screen game controls, playing away from home, other devices, microphone, USB passthrough, or releasing on the App Store. Don't make them impossible.

## Yours to decide

Everything else: the screens, the names, how it looks and moves, how settings are organised, the structure of the code, and how the two programs talk. If something here stands in the way of a clearly better answer, take the better answer, keep the promises and explain it in the README.

Three questions deserve your best thinking. Consider a few different answers to each before you choose.

- **How does someone who loves tuning get great depth without a wall of settings?** VoidLink has about a hundred. Every choice should be easy to find, easy to understand and quick to judge by eye, with a controller in hand and a game running.
- **What can a folding screen do for a game that no other phone can?**
- **What makes quality visible?** They should be able to see that 4:4:4, HDR or another 200 Mbps was worth it.

A smaller number of ideas that work beautifully together is better than a long list.

## How to work

One run, without waiting for approval. **Credits may run out at any moment, and another agent, possibly Codex, will carry on from what is pushed.** Push at least every time something works, and keep `PROGRESS.md` true: what works, what was tried and dropped, what comes next, and how each claim was checked.

Go in this order, so that whatever exists is always worth having:

1. **DuoLight plays a game** from ordinary Sunshine, on either PC: pairing, picture, sound, controller, HDR and 4:4:4. Then make it lovely.
2. **DuoShine on SteamOS:** a screen made for the device, HDR, PyroWave, changing settings mid-game, Decky.
3. **DuoShine on Windows.**

Two things could sink the plan, and only the owner's machines can settle them: **whether PyroWave is fast enough on the Duo and iPad**, and **whether HDR can be captured in Gaming Mode**. Put quick tests of both in the first thing you hand over, and don't build so that everything depends on the answer.

**What you can't test, the owner must, and their time is scarce.** Try everything you can first: a real Sunshine streaming in the container, bad networks, simulators on GitHub's Macs, pictures you look at closely. Then hand over one session of about 15 minutes, as a numbered checklist with pictures in `TRY-IT.md`. Never wait for a GitHub Mac. Carry on with something else.

Judge it as the owner would. Sit in front of each screenshot and ask: is this beautiful? Is the game the most important thing here? Would I know what to press? Do I believe the numbers? Would I choose this over VoidLink?

Test tools, documents and automated checks are only a means. Write checks where a fault would be costly or hard to see, and stop there.

## Things already learned

Checked on 24 December 2026. Facts to save you time, not instructions.

**In the container**
- `tools/setup.sh` and `tools/pc` give you ordinary Sunshine with moving pictures and a desktop Moonlight that plays it. Pairing and streaming work.
- Moonlight's engine builds on Linux and has received a live stream when called from Swift. Anything that isn't Apple-only can be compiled and tested here (`tools/setup.sh --swift`).
- Controllers can't reach the host in Claude's container, which has no `/dev/uinput`.
- PyroWave builds here but doesn't run. Its encoder needs a subgroup size of 16 or more and the software Vulkan driver (Mesa 25.2.8) offers 8. `LP_NATIVE_VECTOR_WIDTH=512` gets past that, then the driver crashes. A newer Mesa is untried. So is the Metal version, which has an encoder and a decoder, on a GitHub Mac.

**On GitHub's Macs**
- Both repositories are public, so runners are free. `xcode-27` has Xcode 27.1 and simulators for "iPhone Duo" and "iPad Pro 13-inch (M5)". Waits of 5 minutes or more are common. A device build took half a minute, a simulator run 17 minutes.
- Artifacts can't be downloaded from Claude's container, but job logs can be read. `decoder-test/tools/check_on_mac.sh` and `tools/pictures_from_log.py` pass pictures through the log.
- The simulated Duo starts folded, with the app on its outer screen and the inner one black. Each screen needs its own `simctl io screenshot --display=ID`. How to unfold it from the command line isn't known yet.
- For Apple's newest interfaces, print the SDK's own definitions in a job and read them in the log. Folding support is new in iOS 27.1: look for `ArrangementView`, `reservedRegions` and `UIHingeInteraction`.

**Screens and Apple**
- Duo: inner 2670 × 1878, outer 2034 × 1398, both 120 Hz. The simulator's inner picture is 2853 × 2007, the same shape but larger, so the system may draw big and shrink it. Check before promising one video pixel for each real one.
- 120 Hz on iPhone needs `CADisableMinimumFrameDurationOnPhone`. Finding the PC needs the local network permission and `_nvstream._tcp`.
- An iPad is reported to have played HEVC 4:4:4 10-bit HDR at 2732 × 2048, 120 Hz and 150 Mbps, with stutter somewhere above 150 to 200. Nothing similar was found for the Duo.
- AirDrop and similar features interrupt Wi-Fi regularly, which shows as stutter.

**Moonlight and Sunshine**
- Moonlight's iOS app stops at 150 Mbps and always asks for stereo on iPhone and iPad. Desktop Moonlight unlocks 500.
- The engine holds at most 2,048 incoming packets: about 150 ms at 150 Mbps, 29 ms at 800. If decoding happens on the receiving thread, slow frames become lost packets.
- Sunshine drops its error correction for any frame needing more than four blocks, roughly 570 Mbps at 60 fps or 1,130 at 120.
- By Sunshine's code, turning on the PC's HDR (`hdrMode`) and asking for 10-bit video (`dynamicRangeMode`) are separate. So 10-bit video without HDR should be possible.
- Ordinary Sunshine has no message for changing settings during a stream.
- For AMD on Linux, Sunshine has no 4:4:4 path, and a 9070 XT owner's list of encoders shows none. There is an open bug where AV1-only drivers are rejected (Sunshine issue 6346).

**PyroWave**
- MIT licence, with an official Metal version in its repository. The engine reserves numbers for it but doesn't support it yet.
- Every frame stands alone, so losses heal at once. One project budgets 1.6 bits per pixel, about 1,100 Mbps for the iPad's full screen at 120 Hz, and caps it at 500. At what Wi-Fi can carry, HEVC may look better.
- The only Apple timing found was 20 to 27 ms for 4K on an A12. 120 Hz allows 8.

**SteamOS**
- Another Sunshine version reports that stock Gaming Mode offers apps only 8-bit SDR capture, and that it had to patch Valve's compositor for HDR. Whether 3.10 changes this isn't known. One says it runs games in a separate, invisible Gamescope at the client's exact size, with HDR.
- `/dev/uhid`, needed to imitate a DualSense, is reported closed to ordinary users. `/dev/uinput` is open.
- Decky Loader's newest versions are 4.0.0 and the 4.0.1-pre1 preview.

**A spare part.** `decoder-test/` measures how much HEVC a device can decode. It compiles for real devices, has never been run on one, and nobody asked for it. Use it, take it apart or delete it.

## Fixed

- DuoLight: Swift, iOS and iPadOS 27.1 or later, in this repository, with an Xcode project the owner can open and run. Bundle identifier `com.derekdefense.duolight`. They choose their own signing team, so don't commit one.
- DuoShine: in `DerekDefense/DuoShine`, which is empty. Start it from Sunshine's newest stable release. Remove or switch off the workflows you don't need before they start running.
- Both are open source under Sunshine's and Moonlight's licence, GPL version 3. For DuoLight, keep the App Store permission found in Moonlight's iOS licence.
- **Both repositories are public.** No personal details, keys or certificates.

## Finished means

- All ten needs are met, the promises hold, and anything only the owner can check is in `TRY-IT.md`, ready to go.
- `README.md` in each repository takes the owner from nothing to playing, with real screenshots. It explains the main design choices and is candid about what is weak or untested.
- "Works" means you saw it work. Say where: container, simulator, or not yet.

If something can't be reached, finish the rest and say plainly what is missing.
