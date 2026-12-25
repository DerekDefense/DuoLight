# Try it: 15 minutes

Before you install anything: [Can I trust it?](TRUST.md) says what was checked and what wasn't.

What only your machines can answer. Do the parts in order: each is useful even if you stop there. If something fails, note the number, tap **ⓘ, Read the report** in the app, and carry on with the next.

Have ready: the iPhone Duo, the iPad, a controller, the SteamOS PC with a game that has HDR, and the USB-C display.

## Get it on your devices (once, about 5 minutes)

1. Connect the Duo and the iPad to your Mac, and open [DuoLoader](https://github.com/DerekDefense/DuoLoader).
2. Paste `https://github.com/DerekDefense/DuoLight`, choose both devices, press **Install**.
3. The first time with a free Apple account, allow it on each device under *Settings, General, VPN & Device Management*.

Without DuoLoader, the README has the way with Xcode alone.

## A. Without a PC (4 minutes)

![The home screen](docs/duo-home.jpg)

1. **Does it decode fast enough?** Duo: **ⓘ**, then **Check decoding speed**. Wait 20 seconds. *This is the first of the two big questions.* PyroWave can be used at 120 Hz if its three lines show under 8.3 ms. Do it on the iPad too.
2. **Is the picture right?** **Try the picture**, on the inner screen. The lamps should be clearly brighter than white, and nothing should stutter.
3. **Can you see the difference?** Tap **Colour**, then **See the difference**. It glides to the place where 4:4:4 shows most, here the thin lines and small print of the game's map: *as if 4:2:0* on the left, *as sent* on the right. Drag the line. **Next** does the same for HDR.

   ![Comparing](docs/duo-compare.jpg)
4. **Folding.** With the rotation lock off, fold it halfway and stand it up like a laptop: the picture goes to the upper half, the dials to the lower. **Lens** beside them shows a part of the picture large. Close it: it goes on outside. Open it again. It should never start over.

   <img src="docs/duo-table.jpg" width="360" alt="Half folded">

## B. Your PC as it is (3 minutes)

With the Sunshine you have, before installing anything.

5. **Pair.** The PC should appear by itself. Press **A** or tap it, and type the four digits on the PC. Your games should be there.

   <img src="docs/duo-pair.jpg" width="280" alt="Pairing">
6. **Play** something for a minute with the controller. Try rumble, and all buttons.
7. **Tune.** Press **both middle buttons** (Menu and Options) together. Move with the stick, turn **Detail** up. The strip at the top says what really arrives: anything orange isn't as you asked, and its dial says why. Both middle buttons again to go back.

   ![Tuning over a game](docs/duo-tune.jpg)
8. **Does it ask before it closes a game?** Play one game, then **Leave**. Choose another and play it. It must say which game is still running and wait. **Keep it** brings you home, with the first game still there. Then the same again with the other button. Try it by touch and with the controller (A and B; A counts after a second).

## C. With DuoShine on SteamOS (6 minutes)

9. **Install.** Turn your present Sunshine off ([how](https://github.com/DerekDefense/DuoShine#steamos); it can stay installed). In Desktop Mode, in Konsole:
   ```bash
   curl -fsSL https://raw.githubusercontent.com/DerekDefense/DuoShine/v1.0.0/steamos/install.sh | bash
   ```
   DuoLight then shows a new PC beside the old one, because DuoShine has an identity of its own. Pair it: choose it, and type its four digits as `duoshine pair 1234` in the same Konsole. The old one stays silent; the menu at the top left can forget it. Return to Gaming Mode.
10. **Does the game take the Duo's shape?** Play. There should be no black bars, on the inner and on the outer screen. Fold while playing. (If Gaming Mode restarts when you fold, that is a known fault of SteamOS's Gamescope. DuoShine works around it and hasn't touched it in 360 folds; please tell the next agent.)
11. **Change without a gap.** Turn **Detail** and **Sharpness** while something moves. The picture should not stop.
12. **PyroWave.** Detail, then the finer knobs, then **Codec: PyroWave**, with **Full colour** on. **Detail** then jumps to 500 Mbps, which it needs, and remembers that apart from the other codecs. Does it stay smooth? What do the ms at the top say, next to HEVC?
13. **HDR.** *This is the second big question.* Switch to Desktop Mode, and in Konsole: `duoshine screen on`. It says *Ready*. Then **Return to Gaming Mode**. From here on the TV stays dark. After about 20 seconds open the PC in DuoLight and play. Turn on HDR in Steam's display settings and in the game. The strip should say **HDR**. (With Decky, the switch *A screen for your device* does the same from inside Gaming Mode.)

    If the TV shows Gaming Mode after all, it didn't work and went back by itself: `duoshine screen` in Desktop Mode says why.
14. **Back.** Restart the PC from Steam's menu on the device. The TV must have Gaming Mode as before. If nothing is left to press, hold the PC's power button: a restart always brings the TV back.
15. In Desktop Mode, in Konsole: `duoshine check`. Keep what it prints; the second half is from Gaming Mode.

## D. The big display (2 minutes)

16. Connect it to the iPad and play. The game goes to the display, the dials stay on the iPad. The strip should say 3840×2160, 120 fps, HDR.

    <img src="docs/ipad-display.jpg" width="360" alt="The iPad while a big display has the game: the lens above, the dials below">

## Tell the next agent

Paste into a new session: which numbers failed, the text of **ⓘ, Read the report** from the Duo and the iPad (read it first; it has no names, addresses or keys in it), and what `duoshine check` printed.

If you have a minute for Windows: [DuoShine's README](https://github.com/DerekDefense/DuoShine#windows) says how. Nothing of that part has been tried or checked, so don't use it on a PC that matters to you.
