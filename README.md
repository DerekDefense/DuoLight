# DuoLight

Plays the games on your PC on an iPhone Duo and an iPad Pro, in the best picture each screen can show, and lets you tune that picture while the game runs.

![Tuning over a running game](docs/duo-tune.jpg)

It works with ordinary [Sunshine](https://github.com/LizardByte/Sunshine). With its partner on the PC, [DuoShine](https://github.com/DerekDefense/DuoShine), games take the exact shape of the screen you are on, settings change without a gap, and PyroWave is there to try.

> **How far it is.** The streaming part has played from real Sunshine and DuoShine in a Linux container. The app has paired with a real Sunshine and played its desktop on Apple's simulators, but never on a real Duo or iPad, and never with a real game. All pictures here are from there: the Duo's inner screen, unfolded, and an iPad Pro, both with the built-in scene. [TRY-IT.md](TRY-IT.md) is the 15 minutes that settle the rest, and [below](#candidly) is what I'm least sure of.

**[Can I trust it?](TRUST.md)** What it is made from, whom it talks to, and what can't be known.

## From nothing to playing

**You need** an iPhone Duo or iPad Pro with iOS 27.1 or later, a Mac with Xcode to put DuoLight on it, and a PC with Sunshine or DuoShine on the same network.

1. **With [DuoLoader](https://github.com/DerekDefense/DuoLoader):** connect the device to the Mac, paste `https://github.com/DerekDefense/DuoLight` into DuoLoader, choose the device, press **Install**. New versions then show up in its menu.
   **Or from the source,** with Xcode 27.1: `git clone https://github.com/DerekDefense/DuoLight`, open `DuoLight.xcodeproj`, choose your team under *DuoLight, Signing & Capabilities*, choose the device at the top, press ▶.
2. The first time with a free Apple account, allow it on the device under *Settings, General, VPN & Device Management*.
3. Open DuoLight and let it use the local network. Your PC appears by itself. If it doesn't, **Add a PC** takes its address.
4. Choose it and press **Pair**. Type the four digits on the PC: in DuoShine's panel, or at https://localhost:47990 under *PIN*.
5. Choose a game.

No PC near? **Try the picture** opens a built-in HDR scene with all the controls.

## Playing

![Your games](docs/duo-home.jpg)

Everything works with the controller alone, and by touch. The hints on the screen show your own controller's buttons.

| | Controller | Touch |
| --- | --- | --- |
| Tune | both middle buttons together | tap the game, then **Tune** |
| Choose, turn | left stick or D-pad | slide on a dial |
| Finer settings of a dial | A | tap the dial |
| See the difference | X | the button of that name |
| Move the line, zoom | right stick or D-pad, triggers | drag, two fingers |
| Back to the game | both middle buttons, or B | **Done** |
| Leave, and the game waits on the PC | from Tune, **Leave** | tap the game, then **Leave** |
| Close a game on the PC | Y on the home screen, asks first | **Close it**. DuoShine on SteamOS can't close a game in Steam: there it says **Stop it here**, and the game stays open |

### Six dials

A hundred settings are hard to find and hard to judge. Here there are six dials, named after what you see, hear and feel: **Detail, Sharpness, Motion, Colour, Sound, Controller**. Turning a dial moves the one setting that matters most. Opening it shows the few finer ones behind it, such as the codec behind Detail or 4:4:4 behind Colour. The game keeps running behind them, and each one says what to look at.

What you change belongs to the game and the screen you are on, and comes back by itself next time. **Use for every game** makes it the standard for that screen.

### See the difference

![4:2:0 beside 4:4:4](docs/duo-compare.jpg)

A line across the live game: the picture as it was on one side, as it is on the other. For 4:4:4 and HDR it shows what they add by imitating the lesser version of the same frame, so both sides are the same moment. And it doesn't leave you searching: it measures where in the present picture the difference is greatest, and glides there. Drag the line, go closer with the triggers or two fingers, and turn the dial up and down meanwhile.

### The strip that tells the truth

The line at the top is read from the video itself and from what the screen really showed, not from what was asked for. Orange means it isn't what you asked, and the setting says why: "This PC's graphics can't make 4:4:4 HEVC. PyroWave can."

### The Duo

<img src="docs/duo-table.jpg" width="400" alt="Half folded: the game above, the dials below"> <img src="docs/duo-lens.jpg" width="400" alt="Half folded: the game above, the lens on its map below">

All its screens have nearly the same shape, folded or not, so a game drawn for one fits them all. Fold or unfold in the middle of a game: it moves along, and with DuoShine it is redrawn at that screen's size.

**Half folded,** the upper half is the game and the lower half is yours: the dials, a touchpad for the PC's pointer, or the **lens**, which shows a part of the game large and live, such as the map, your health or small text. It remembers its place in each game.

### The iPad and a big display

<img src="docs/ipad-tune.jpg" width="400" alt="On the iPad"> <img src="docs/ipad-display.jpg" width="400" alt="The iPad while a big display has the game">

Connect a display and the game moves to it, at its own size, speed and HDR. The iPad becomes what the Duo's lower half is, with a part of the game large and live, and a chart of where each millisecond goes.

## Choices you may wonder about

- **Frames are shown one steady step late** rather than as soon as possible, because that is what makes motion even. *Motion, Timing* has *Soonest*, if you prefer that.
- **Bitrate starts low for what the dial can do:** 100 Mbps outside, 150 inside, 200 on the iPad and a big display. Reports from iPads mention stutter above that. The dial goes to 1,200, and the figures tell you when your Wi-Fi has had enough. PyroWave needs several times as much, so it has a Detail of its own, 500 at first.
- **HDR, codec, 4:4:4 and speakers reconnect** for about a second, even with DuoShine, because both ends have to start over for them. The last picture stays up meanwhile.
- **Encryption of the picture is on.** It can be turned off; what you press on the controller is always encrypted.
- **No on-screen game buttons,** no playing away from home, no microphone. Not now.

## When something goes wrong

**ⓘ** on the home screen measures how fast this device decodes, and writes a report you can read before you share it. It contains no names, addresses or keys, and nothing leaves the device by itself.

## Candidly

- **PyroWave's speed** on these devices is unknown. The first step of [TRY-IT.md](TRY-IT.md) measures it. If it is too slow, HEVC and AV1 are not affected.
- **HDR from Gaming Mode** works in the container, through DuoShine's own copy of Gamescope. Whether SteamOS 3.10 takes it is step 13.
- **"One pixel for each pixel".** The simulator draws the Duo's inner screen at 2853 × 2007 and the real one has 2670 × 1878. DuoLight asks the screen itself, but whether the last step is exact can only be seen on the device.
- **Folding** works on the simulated Duo: one game went from outside to inside, half folded, like a book and like a laptop, and back without starting over. Opened flat from the laptop's position, it stays upright until you turn the device: iOS wouldn't be asked there.
- **Controllers with everything they can do, surround sound and the big display** are written to Apple's documentation and have not met the real thing.
- **Windows** with DuoShine is the least tested part of all.

## Licence

GPL version 3, with permission for app stores: [LICENSE](LICENSE). What it is built on: [CREDITS.md](CREDITS.md). How it is made, and what comes next: [PROGRESS.md](PROGRESS.md).
