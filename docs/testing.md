# Testing on devices

Automated tests run on simulators and test PCs. The open points below need real hardware. If you try some of them, please report the results in an [issue](https://github.com/DerekDefense/DuoLight/issues), with the report from **ⓘ, Read the report**.

## Verified so far

| What | How |
| --- | --- |
| Pairing, game list, starting and leaving games, H.264 and HEVC, 2 to 8 audio channels | against Sunshine on a Linux test PC |
| Bitrates up to 935 Mbps received, and recovery from packet loss | on a Linux test PC, with generated frames |
| Changing size, frame rate, bitrate and error correction during a stream | against DuoShine on a Linux test PC |
| PyroWave with 10-bit 4:4:4, and HDR from Gamescope | against DuoShine on a Linux test PC with a software renderer |
| Going over from Wi-Fi to a cable and back during a stream, with and without another codec, a cable that leads nowhere, and two seconds without any network | against DuoShine on a Linux test PC, with two network interfaces. No frames lost when the new way was there before the old one ended |
| Interface, pairing, playing, folding | on the simulated iPhone Duo and iPad Pro |
| PyroWave at 120 fps and 800 Mbps over a cable | iPad Pro with M5, DuoShine on SteamOS with an AMD graphics card |
| Changing the codec and the bitrate during a game | the same |
| The menu by touch and with a controller, the Steam menu and Quick Access from both | the same |

## Open: device only

| | Expected |
| --- | --- |
| **ⓘ, Check decoding speed** on each device | PyroWave under 8.3 ms per frame allows 120 fps. *PyroWave with compressed memory* says that the picture is the same in every test, and which way the device uses from now on |
| **Try the picture** on the inner screen | highlights clearly brighter than white, no stutter |
| **Try the picture** with **Accurate brightness** on, from a dark and from a bright start | the screen moves smoothly to one place and rests there, the same one each time. The setting says that it is right |
| The same, then **Leave**, Control Centre, the slider, another app, folding | your own brightness is back, and a slider moved by hand is left alone |
| **Colour, See the difference** | the line moves to fine print, and the 4:4:4 side is sharper |
| Fold and unfold with the rotation lock off | the picture follows and never restarts |
| Resolution *Automatic* on the inner screen | one video pixel for each screen pixel |

## Open: with a PC

| | Expected |
| --- | --- |
| Pair with a PC running Sunshine and play | the PC appears by itself, its games are listed |
| Rumble, adaptive triggers, motion, touchpad, lights | as the game supports them |
| Keep both small middle buttons down, with the menu closed and with it open | after a second, the home screen. The game keeps running on the PC |
| **Figures** in all three styles, beside a demanding game and far from the router | gold on the right part, and none when the game itself is slow |
| The figures in all three styles and sizes, on both screens of the Duo, the iPad and a display, with the menu open | sharp, and never past the edge of the screen |
| The figures on and off at 120 fps, in every style | *Shown* in the report is the same |
| PyroWave at 120 fps over Wi-Fi for a quarter of an hour, then the report | *Shown* says how many frames were skipped and why, *Delay* what the decoder needs at worst, and *Heat* how warm the device is |
| Leave a game, then start another | DuoLight names the running game and asks. **Keep it** changes nothing |
| 5.1 and 7.1 sound, headphones | the channels are in their places |
| A display or receiver with 5.1 or 7.1, on the cable | every speaker plays its own channel, *Volume* works, and 7.1 on six speakers keeps the back. If iOS says stereo: the same with *Force surround*. The log says how many channels iOS gives |
| The same with AirPods, and Spatial Audio on, off and head tracked | on: iOS no longer calls it stereo, the sound has no gaps and isn't noticeably later. Off: DuoLight's own surround. The log says which, and how often iOS had to wait |
| **Wake it** with a sleeping PC on a network cable, with Wake on LAN in its BIOS | the PC wakes and its games appear within a minute. Otherwise DuoLight says that it stayed asleep |

## Open: with DuoShine on SteamOS

| | Expected |
| --- | --- |
| Play in Gaming Mode on a Duo, then fold, half fold and open it | the picture goes on without a pause. Open, no black bars; folded, thin ones at the sides |
| Change **Resolution** while something moves, and go quickly through all codecs with a controller | no interruption |
| **Codec: PyroWave** with **4:4:4** | smooth at 120 fps |
| **Let DuoLight change the screen** in DuoShine's panel, then start a game | the game has this device's shape, the TV goes dark, the status strip shows HDR |
| **Leave**, then the same with the connection lost | the TV has the game at once, and after a minute |
| **The PC's screen** to *Same as the TV* and back during a game | the game goes on |
| A game's own HDR calibration, with **HDR brightness** on *Automatic* | the pattern disappears near the figure that DuoLight shows |
| *Corrected* on a 4K display, at each **Correction strength**, with small text and *Fine lines*, in HDR too | Sharper than *Standard*, without pale or dark outlines at 3. The report says that no or few pictures were done too late at 120 fps |
| DuoShine's test picture *Fine lines* on a 4K display, with each **Way to the display** | *Video*: even lines, as by HDMI from the PC. The report says that its pictures weren't put together with anything else |
| DuoShine's test picture *Brightest* on a display with **Force HDR**, with **HDR brightness** on *Automatic*, and the same picture mode for both of the display's inputs | it ends at the same figure as by HDMI from the PC |
| The same with **HDR brightness** on a lower figure | it ends at that one |
| Restart the PC afterwards | the TV shows Gaming Mode as before |

[DuoShine](https://github.com/DerekDefense/DuoShine)'s own documentation covers the PC side.

## Open: cable, display and dock

| | Expected |
| --- | --- |
| Play on Wi-Fi, plug in a network adapter, pull it again | a note says *Now by cable*, then *Now by Wi-Fi*, each with codec and bitrate. The picture goes on, and at most halts for a moment when the cable is pulled |
| The same with a dock that has network and a display | first the display has the game, then the note about the cable. Unplugged, the game is back on the iPad and on Wi-Fi |
| An iPad that gives the display a desktop of its own | the log says whether the display was given to DuoLight: *Big display*, with its size. If not, DuoLight's window moved there says *The window is on a big display* |
| Connect a 4K 120 Hz HDR display and play | the figures show 3840×2160, 120 fps, HDR on the display, and the iPad shows the dark page with the touchpad |
| On that page: move, click, two fingers, rest and drag; then *Keyboard* | the pointer and the wheel follow on the PC; what is typed arrives, also in a game, and Ctrl holds for one key |

## Open: Test your setup and a slow Wi-Fi

| | Expected |
| --- | --- |
| **Find the best settings** by cable and by Wi-Fi | a card within a minute or two. Its bitrate plays without loss in a game |
| The network test twice in a row on the same connection | about the same figure both times |
| Both link speeds under the result | those of the adapter and of the PC |
| Decoder, every codec, then *1 minute, for heat* with PyroWave at a high bitrate | a result in words. Warm devices say how much slower they got |
| Leave the page, or the app, in the middle of a test | it stops, and the next one starts as usual |
| The whole page with a controller | everything can be reached and changed, and B stops a test before it goes back |
| The shortcut as the page says, then open DuoLight | *Wi-Fi's speed* shows the rate, and the step names match what Shortcuts shows |
| Play on Wi-Fi, then make it worse (farther away, or a narrower channel on the router) | after some seconds one note with a bitrate. A tap takes it, the picture goes on, and the menu has the way back |
| The same with a controller, half folded, and with a display | the row begins with the tile; the dials and the display say it, with the button where it can be reached |
| Play on a good Wi-Fi for a long time | no note |
